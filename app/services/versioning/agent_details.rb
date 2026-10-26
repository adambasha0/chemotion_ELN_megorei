# frozen_string_literal: true

module Versioning
  # Adds the details of the AI agent action behind History entries: tool, session, current review state and the
  # user who approved a proposal. Resolved per request rather than cached with the entries, as the state changes.
  class AgentDetails
    # @param entries [Array<Hash>] merged History entries (cf. Versioning::Merger)
    # @return [Array<Hash>] the same entries, agent ones extended in place
    def self.call(entries)
      ids = entries.filter_map { |entry| entry[:agent_action_id] }.uniq
      return entries if ids.empty?

      columns = [:id, :tool_name, :agent_session_id, :review_state, 'users.first_name', 'users.last_name']
      details = AgentAction.where(id: ids).left_joins(:approved_by).pluck(*columns).to_h { |id, *values| [id, values] }
      entries.each do |entry|
        tool, session_id, review_state, *approver = details[entry[:agent_action_id]]
        next if tool.nil?

        entry.merge!(agent_tool: tool, agent_session_id: session_id, agent_review_state: review_state,
                     approved_by: approver.compact.join(' ').presence)
      end
    end
  end
end
