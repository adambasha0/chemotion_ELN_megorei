# frozen_string_literal: true

module Mcp
  module Tools
    module Read
      # Lets the agent follow up on one of its earlier actions, typically a proposal the user approved or rejected.
      class GetActionStatus < ReadTool
        include LogVisibility

        tool 'get_action_status',
             description: <<~TEXT.squish,
               Get the status of an earlier action (tool call) by its action_id, e.g. a write that returned
               status pending_approval. status is pending (waiting for the user), succeeded, failed, rejected
               (with rejection_reason) or expired. A succeeded write includes its result and changes: the
               records it created or updated, with their real ids. A read returns no result: repeat it to see the
               current data. An agent token sees only its own actions, and only while it may read the records
               they name.
             TEXT
             input_schema: {
               properties: { action_id: { type: 'integer', description: 'The action_id a tool call returned' } },
               required: %w[action_id],
             },
             read_only: true

        def call(arguments)
          id = id_arg!(arguments, 'action_id')
          actions = permissions.readable_actions(user)
          actions.where(id: id).expire_stale!
          action = actions.find_by(id: id)
          hidden = action.nil? || LOG_TOOLS.include?(action.tool_name) || visible_actions([action]).empty?
          raise ToolError, "Action #{id} not found" if hidden

          prune(status_of(action))
        end

        private

        # A read's stored result may name records outside the token's current scope; visibility checks only
        # what a call names (cf. ActionReferences).
        def status_of(action)
          succeeded = action.write && action.status == 'succeeded'
          {
            action_id: action.id, tool_name: action.tool_name, status: action.status,
            review_state: action.review_state, rejection_reason: action.rejection_reason,
            error: action.error, created_at: action.created_at&.iso8601, expires_at: action.expires_at&.iso8601,
            approved_at: action.approved_at&.iso8601,
            result: (action.result_summary if succeeded), changes: (action.record_changes if succeeded)
          }
        end
      end
    end
  end
end
