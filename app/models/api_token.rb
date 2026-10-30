# frozen_string_literal: true

# == Schema Information
#
# Table name: api_tokens
#
#  id                :bigint           not null, primary key
#  agent_permissions :jsonb
#  expires_at        :datetime
#  last_used_at      :datetime
#  name              :string
#  revoked_at        :datetime
#  token_digest      :string           not null
#  created_at        :datetime         not null
#  updated_at        :datetime         not null
#  oauth_client_id   :bigint
#  replaces_token_id :bigint
#  user_id           :bigint           not null
#
# Indexes
#
#  index_api_tokens_on_oauth_client_id    (oauth_client_id)
#  index_api_tokens_on_replaces_token_id  (replaces_token_id)
#  index_api_tokens_on_token_digest       (token_digest) UNIQUE
#  index_api_tokens_on_user_id            (user_id)
#
# Foreign Keys
#
#  fk_rails_...  (oauth_client_id => oauth_clients.id) ON DELETE => nullify
#  fk_rails_...  (replaces_token_id => api_tokens.id) ON DELETE => nullify
#  fk_rails_...  (user_id => users.id)
#
require 'digest'

class ApiToken < ApplicationRecord
  AGENT_ACCESS_LEVELS = %w[read write].freeze
  AGENT_COLLECTION_MODES = %w[all selected].freeze
  # propose: a write tool call only stores a proposal that the user approves or rejects.
  AGENT_WRITE_MODES = %w[direct propose].freeze
  AGENT_PERMISSION_DEFAULTS = {
    'include_subcollections' => true,
    'include_shared' => true,
    'can_create_collections' => false,
  }.freeze
  AGENT_PERMISSION_KEYS = (%w[access collections write_mode approval] + AGENT_PERMISSION_DEFAULTS.keys).freeze

  LAST_USED_PRECISION = 5.minutes
  # This token and the ones it replaced, one after the other; UNION stops at a token met twice.
  REPLACED_CHAIN = <<~SQL.squish
    WITH RECURSIVE chain(id, replaces_token_id) AS (
      SELECT id, replaces_token_id FROM api_tokens WHERE id = :id
      UNION
      SELECT api_tokens.id, api_tokens.replaces_token_id FROM api_tokens
      JOIN chain ON api_tokens.id = chain.replaces_token_id WHERE api_tokens.user_id = :user_id
    )
    SELECT id FROM chain
  SQL

  belongs_to :user
  # Set on the agent token of an OAuth grant (a connected app); its credentials are oauth_tokens.
  belongs_to :oauth_client, optional: true
  # The manual token this one replaced (#replace!); its agent action history continues here.
  belongs_to :replaces_token, class_name: 'ApiToken', optional: true
  has_many :oauth_tokens, dependent: :delete_all

  attr_reader :plain_token

  before_create :generate_token!

  validate :validate_agent_permissions, if: -> { agent_token? && will_save_change_to_agent_permissions? }
  validate :connected_app_is_agent_token, if: -> { oauth_client_id.present? && !agent_token? }

  scope :active, lambda {
    where(revoked_at: nil)
      .where('expires_at IS NULL OR expires_at > ?', Time.current)
  }

  scope :not_expired, lambda {
    where('expires_at IS NULL OR expires_at > ?', Time.current)
      .order(revoked_at: :desc, expires_at: :desc)
  }

  # Resolves the active token matching a plaintext secret.
  #
  # The plaintext is never stored; only its SHA-256 digest is, in a unique
  # indexed column. Lookup is therefore a single indexed query rather than a
  # hash comparison against every row. A +chemtoken_+ carries 256 bits of
  # entropy, so a fast digest is a sufficient at-rest representation.
  #
  # @param raw_token [String, nil] plaintext token from the Authorization header
  # @return [ApiToken] the matching active token
  # @return [nil] when blank, unknown, revoked, or expired
  def self.authenticate(raw_token)
    return nil if raw_token.blank?

    active.find_by(token_digest: digest_for(raw_token))
  end

  # @param raw_token [String] plaintext token
  # @return [String] hex SHA-256 digest used as the lookup key
  def self.digest_for(raw_token)
    Digest::SHA256.hexdigest(raw_token)
  end

  def revoke!
    transaction do
      update!(revoked_at: Time.current)
      oauth_tokens.where(revoked_at: nil).update_all(revoked_at: revoked_at) # rubocop:disable Rails/SkipsModelValidations
    end
  end

  def connected_app?
    oauth_client_id.present?
  end

  # The tokens whose calls count as this agent's own. A connected app is one agent across all its grants, so a
  # reconnect, or a grant revoked for a reused refresh token, keeps the calls made before. A manual token continues
  # the tokens it replaced.
  # @return [ActiveRecord::Relation<ApiToken>]
  def agent_lineage
    return ApiToken.where(user_id: user_id, oauth_client_id: oauth_client_id) if connected_app?

    ApiToken.where("api_tokens.id IN (#{REPLACED_CHAIN})", id: id, user_id: user_id)
  end

  # @param tokens [Array<ApiToken>] all tokens of one user
  # @return [Hash{Integer => ApiToken}] each token's id and the newest token of its agent (cf. #agent_lineage)
  def self.agent_heads(tokens)
    successors = tokens.select(&:replaces_token_id).index_by(&:replaces_token_id)
    grants = newest_grants(tokens)
    tokens.to_h do |token|
      head = grants.fetch(token.oauth_client_id, token)
      head = successors[head.id] while successors.key?(head.id)
      [token.id, head]
    end
  end

  # @return [Hash{Integer => ApiToken}] the newest grant of each connected app, by its OAuth client id
  def self.newest_grants(tokens)
    tokens.select(&:connected_app?).group_by(&:oauth_client_id).transform_values { |list| list.max_by(&:id) }
  end
  private_class_method :newest_grants

  # A new secret for this token: a token with the same name, expiry and agent permissions that continues its agent
  # history. This one is revoked at once.
  # @return [ApiToken] the replacement, with its plain_token
  def replace!
    transaction do
      lock!
      replacement = user.api_tokens.create!(name: name, expires_at: expires_at, agent_permissions: agent_permissions,
                                            replaces_token: self)
      revoke!
      replacement
    end
  end

  # Records use at most once per LAST_USED_PRECISION.
  def touch_last_used!
    return if last_used_at&.after?(LAST_USED_PRECISION.ago)

    update_column(:last_used_at, Time.current) # rubocop:disable Rails/SkipsModelValidations
  end

  # An agent token is accepted on /api/v1/mcp only, where Mcp::Permissions enforces its config.
  def agent_token?
    !agent_permissions.nil?
  end

  # Fills the optional switches with their defaults; malformed input is kept for the validation to report.
  def agent_permissions=(value)
    super(self.class.normalize_agent_permissions(value))
  end

  # @param config [Hash, nil] an agent_permissions value
  # @return [Array<Integer>] the ids of its selected collections
  def self.agent_collection_ids(config)
    items = config.is_a?(Hash) ? config.dig('collections', 'items') : nil
    items.is_a?(Array) ? items.filter_map { |item| item['id'] if item.is_a?(Hash) } : []
  end

  def self.normalize_agent_permissions(value)
    return value unless value.respond_to?(:to_hash)

    config = AGENT_PERMISSION_DEFAULTS.merge('write_mode' => 'direct').merge(value.to_hash.deep_stringify_keys)
    collections = config['collections']
    return config unless collections.is_a?(Hash)

    items = collections['mode'] == 'all' ? [] : collections.fetch('items', [])
    items = items.map { |item| normalize_agent_item(item) } if items.is_a?(Array)
    config.merge('collections' => collections.merge('items' => items))
  end

  def self.normalize_agent_item(item)
    return item unless item.is_a?(Hash) && item['id'].is_a?(String) && item['id'].match?(/\A\d+\z/)

    item.merge('id' => item['id'].to_i)
  end

  private

  def validate_agent_permissions
    config = agent_permissions
    return agent_permissions_error('must be an object') unless config.is_a?(Hash)

    unknown = config.keys - AGENT_PERMISSION_KEYS
    agent_permissions_error("has unknown keys: #{unknown.join(', ')}") if unknown.any?
    agent_permissions_error('access must be read or write') unless AGENT_ACCESS_LEVELS.include?(config['access'])
    unless AGENT_WRITE_MODES.include?(config['write_mode'])
      agent_permissions_error('write_mode must be direct or propose')
    end
    AGENT_PERMISSION_DEFAULTS.each_key do |key|
      agent_permissions_error("#{key} must be true or false") unless [true, false].include?(config[key])
    end
    validate_agent_collections(config['collections'])
    validate_agent_approval(config)
  end

  # approval: { tools: { <write tool name> => auto | ask | off } }, cf. Mcp::ApprovalPolicy. It is optional.
  def validate_agent_approval(config)
    return unless config.key?('approval')

    approval = config['approval']
    return agent_permissions_error('approval must be an object') unless approval.is_a?(Hash)

    unknown = approval.keys - %w[tools]
    agent_permissions_error("approval has unknown keys: #{unknown.join(', ')}") if unknown.any?
    tools = approval['tools']
    return agent_permissions_error('approval.tools must be an object') unless tools.is_a?(Hash)

    tools.reject { |_name, choice| Mcp::ApprovalPolicy::CHOICES.include?(choice) }.each_key do |name|
      agent_permissions_error("approval.tools.#{name} must be auto, ask or off")
    end
    validate_agent_approval_tools(tools.keys)
  end

  # Only newly added names are checked, so a write tool removed since does not block other edits.
  def validate_agent_approval_tools(names)
    stored = agent_permissions_in_database
    stored_tools = stored.is_a?(Hash) && stored['approval'].is_a?(Hash) ? stored['approval']['tools'] : nil
    stored_names = stored_tools.is_a?(Hash) ? stored_tools.keys : []
    invalid = names - stored_names - Mcp::ApprovalPolicy.write_tool_names
    return if invalid.empty?

    agent_permissions_error("approval.tools lists #{invalid.join(', ')}, which #{invalid.one? ? 'is' : 'are'} " \
                            'not a write tool')
  end

  def validate_agent_collections(collections)
    return agent_permissions_error('collections must be an object') unless collections.is_a?(Hash)

    unknown = collections.keys - %w[mode items]
    agent_permissions_error("collections has unknown keys: #{unknown.join(', ')}") if unknown.any?
    unless AGENT_COLLECTION_MODES.include?(collections['mode'])
      agent_permissions_error('collections.mode must be all or selected')
    end
    items = collections['items']
    return agent_permissions_error('collections.items must be a list') unless items.is_a?(Array)

    validate_agent_items(items)
  end

  def validate_agent_items(items)
    items.reject { |item| valid_agent_item?(item) }.each do |item|
      agent_permissions_error("collections.items has an invalid entry: #{item.to_json}")
    end
    ids = self.class.agent_collection_ids(agent_permissions)
    duplicates = ids.select { |id| ids.count(id) > 1 }.uniq
    agent_permissions_error("collections.items lists #{duplicates.join(', ')} twice") if duplicates.any?
    validate_agent_collection_ids(ids)
  end

  def valid_agent_item?(item)
    item.is_a?(Hash) && (item.keys - %w[id access]).empty? && item['id'].is_a?(Integer) &&
      AGENT_ACCESS_LEVELS.include?(item['access'])
  end

  # Only newly added ids are checked, so a collection deleted since does not block other edits.
  def validate_agent_collection_ids(ids)
    new_ids = ids.grep(Integer) - self.class.agent_collection_ids(agent_permissions_in_database)
    return if new_ids.empty? || user.nil?

    selectable = Collection.accessible_for(user).unlocked.where(id: new_ids).reorder(nil).pluck(:id)
    invalid = new_ids - selectable
    return if invalid.empty?

    agent_permissions_error("collections #{invalid.join(', ')} are not accessible or not selectable")
  end

  def connected_app_is_agent_token
    errors.add(:agent_permissions, 'of a connected app cannot be removed')
  end

  def agent_permissions_error(message)
    errors.add(:agent_permissions, message)
  end

  def generate_token!
    @plain_token = "chemtoken_#{SecureRandom.hex(32)}"
    self.token_digest = self.class.digest_for(@plain_token)
  end
end
