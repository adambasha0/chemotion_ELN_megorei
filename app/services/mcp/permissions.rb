# frozen_string_literal: true

module Mcp
  # What an agent token may do on top of its user's own permissions. A nil config means unrestricted.
  # Cf. ApiToken#validate_agent_permissions for the config format.
  class Permissions
    def self.unrestricted
      new(nil)
    end

    def self.for_token(api_token)
      new(api_token&.agent_permissions, api_token: api_token)
    end

    attr_reader :config, :api_token

    def initialize(config, api_token: nil)
      @config = config
      @api_token = api_token
    end

    def restricted?
      !config.nil?
    end

    def write_allowed?
      !restricted? || config['access'] == 'write'
    end

    # The token-wide default for write tools without a per-tool choice; a classic token always writes directly.
    def propose_mode?
      restricted? && config['write_mode'] == 'propose'
    end

    # Read tools always run; a write tool follows its per-tool choice (cf. ApprovalPolicy), else write_mode.
    # A read-only agent gets :off for every write tool.
    # @return [Symbol] :auto, :ask or :off
    def approval_for(tool_class)
      return :auto if tool_class.annotations&.dig(:readOnlyHint) == true || !restricted?
      return :off unless write_allowed?

      tool_choice(tool_class.tool_name) || (propose_mode? ? :ask : :auto)
    end

    # Whether a call of +tool_class+ becomes a proposal the user approves.
    def proposes?(tool_class)
      approval_for(tool_class) == :ask
    end

    def create_collections_allowed?
      !restricted? || (write_allowed? && config['can_create_collections'] == true)
    end

    # A read-only agent is offered read tools only; a write tool set to off is neither offered nor run.
    def tool_allowed?(tool_class)
      approval_for(tool_class) != :off
    end

    def collection_readable?(collection)
      !restricted? || collection_grants.key?(collection.id)
    end

    def collection_writable?(collection)
      !restricted? || collection_grants[collection.id] == 'write'
    end

    def element_readable?(element)
      !restricted? || element_collection_ids(element).any? { |id| collection_grants.key?(id) }
    end

    def element_writable?(element)
      !restricted? || element_collection_ids(element).any? { |id| collection_grants[id] == 'write' }
    end

    # Called when this agent created +collection+, so it can keep working in it.
    def collection_created!(collection)
      return unless restricted? && create_collections_allowed?

      collection_grants[collection.id] = 'write'
      persist_created_collection(collection.id) if selected? && api_token
    end

    # @param collection_ids [Array<Integer>] collections the user can access
    # @return [Array<Integer>] the subset this agent may read
    def readable_collection_ids(collection_ids)
      return collection_ids unless restricted?

      collection_ids.select { |id| collection_grants.key?(id) }
    end

    # The user's agent action log as this agent may read it: a restricted token sees only the calls of its own
    # lineage (cf. ApiToken#agent_lineage).
    def readable_actions(user)
      actions = AgentAction.for_user(user)
      return actions unless restricted?

      api_token ? actions.where(api_token_id: api_token.agent_lineage.select(:id)) : actions.none
    end

    private

    def user
      api_token&.user
    end

    def selected?
      config.dig('collections', 'mode') == 'selected'
    end

    # @return [Symbol, nil] the per-tool choice for +tool_name+, if the token sets one
    def tool_choice(tool_name)
      choices = config['approval'].is_a?(Hash) ? config['approval']['tools'] : nil
      choice = choices[tool_name] if choices.is_a?(Hash)
      choice.to_sym if ApprovalPolicy::CHOICES.include?(choice)
    end

    # @return [Hash{Integer => String}] collection id => 'read' or 'write', resolved once per instance
    def collection_grants
      @collection_grants ||= begin
        reachable = reachable_collection_ids
        selected? ? selected_grants.slice(*reachable) : reachable.index_with { config['access'] }
      end
    end

    def reachable_collection_ids
      return [] unless user

      scope = config.fetch('include_shared', true) ? :accessible_for : :own_collections_for
      Collection.public_send(scope, user).reorder(nil).pluck(:id)
    end

    # Deeper items are applied last, so a subcollection can be narrowed below its parent's access.
    def selected_grants
      access_by_id = (config.dig('collections', 'items') || []).to_h { |item| [item['id'], capped(item['access'])] }
      subcollections = config.fetch('include_subcollections', true)
      Collection.unlocked.where(id: access_by_id.keys).to_a.sort_by(&:depth).each_with_object({}) do |root, grants|
        ids = subcollections ? [root.id, *root.descendant_ids] : [root.id]
        ids.each { |id| grants[id] = access_by_id[root.id] }
      end
    end

    def capped(access)
      write_allowed? && access == 'write' ? 'write' : 'read'
    end

    def element_collection_ids(element)
      element.respond_to?(:collections) ? element.collections.pluck(:id) : []
    end

    # Re-read under a row lock so a concurrent edit of the token's permissions is not lost.
    def persist_created_collection(collection_id)
      api_token.with_lock do
        current = api_token.agent_permissions
        next unless current&.dig('collections', 'mode') == 'selected'
        next if ApiToken.agent_collection_ids(current).include?(collection_id)

        updated = current.deep_dup
        updated['collections']['items'] << { 'id' => collection_id, 'access' => 'write' }
        api_token.update!(agent_permissions: updated)
      end
    end
  end
end
