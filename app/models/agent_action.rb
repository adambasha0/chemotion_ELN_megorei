# frozen_string_literal: true

# == Schema Information
#
# Table name: agent_actions
#
#  id               :bigint           not null, primary key
#  approved_at      :datetime
#  arguments        :jsonb            not null
#  duration_ms      :integer
#  error            :text
#  expires_at       :datetime
#  proposal_preview :jsonb
#  record_changes   :jsonb            not null
#  rejection_reason :text
#  result_summary   :jsonb
#  revert_report    :jsonb
#  reverted_at      :datetime
#  review_state     :string           default("unreviewed"), not null
#  reviewed_at      :datetime
#  searchable_text  :text
#  status           :string           default("pending"), not null
#  tool_name        :string           not null
#  write            :boolean          default(FALSE), not null
#  created_at       :datetime         not null
#  updated_at       :datetime         not null
#  agent_session_id :uuid
#  api_token_id     :bigint
#  approved_by_id   :bigint
#  reverted_by_id   :bigint
#  reviewed_by_id   :bigint
#  user_id          :bigint           not null
#
# Indexes
#
#  index_agent_actions_on_agent_session_id        (agent_session_id)
#  index_agent_actions_on_api_token_id_and_id     (api_token_id,id)
#  index_agent_actions_on_record_changes          (record_changes) USING gin
#  index_agent_actions_on_searchable_text_trgm    (searchable_text) USING gin
#  index_agent_actions_on_user_id_and_created_at  (user_id,created_at)
#  index_agent_actions_on_user_id_and_id          (user_id,id)
#  index_agent_actions_on_user_id_pending         (user_id,expires_at) WHERE ((status)::text = 'pending'::text)
#  index_agent_actions_on_user_id_unreviewed      (user_id) WHERE ((review_state)::text = 'unreviewed'::text)
#
# Foreign Keys
#
#  fk_rails_...  (agent_session_id => agent_sessions.id) ON DELETE => nullify
#  fk_rails_...  (api_token_id => api_tokens.id) ON DELETE => nullify
#  fk_rails_...  (user_id => users.id)
#

# One MCP tools/call made by an AI agent for a user. record_changes lists the records the tool created or updated,
# as [{ "type", "id", "action" }]; their Logidze versions carry this action's id in their meta.
# A pending action is a proposal (propose mode): it ran only as a rolled-back preview and waits for approval.
class AgentAction < ApplicationRecord
  STATUSES = %w[running pending succeeded failed rejected expired].freeze
  REVIEW_STATES = %w[unreviewed accepted reverted partially_reverted].freeze
  PROPOSAL_LIFETIME = 7.days
  # Every column Mcp::ActionSearchText reads; nothing writes them with update_all or update_column.
  SEARCHED_COLUMNS = %w[tool_name write arguments result_summary proposal_preview error rejection_reason
                        agent_session_id].freeze

  belongs_to :user
  belongs_to :agent_session, optional: true
  belongs_to :api_token, optional: true
  belongs_to :reviewed_by, class_name: 'User', optional: true
  belongs_to :reverted_by, class_name: 'User', optional: true
  belongs_to :approved_by, class_name: 'User', optional: true

  validates :tool_name, presence: true
  validates :status, inclusion: { in: STATUSES }
  validates :review_state, inclusion: { in: REVIEW_STATES }

  before_save :refresh_searchable_text, if: :searchable_text_stale?

  scope :for_user, ->(user) { where(user_id: user.id) }
  scope :writes, -> { where(write: true) }
  scope :unreviewed, -> { where(review_state: 'unreviewed') }
  scope :pending, -> { where(status: 'pending') }

  # Proposals past their expires_at can no longer be approved.
  def self.expire_stale!
    pending.where(expires_at: ..Time.current).find_each do |action|
      action.update!(status: 'expired', review_state: 'accepted')
    end
  end

  def reverted?
    review_state == 'reverted'
  end

  def proposal?
    status == 'pending' && expires_at.present?
  end

  def expired?
    status == 'expired' || (proposal? && expires_at.past?)
  end

  private

  def searchable_text_stale?
    searchable_text.nil? || SEARCHED_COLUMNS.any? { |column| will_save_change_to_attribute?(column) }
  end

  def refresh_searchable_text
    self.searchable_text = Mcp::ActionSearchText.build(self, agent_session&.client_name)
  end
end
