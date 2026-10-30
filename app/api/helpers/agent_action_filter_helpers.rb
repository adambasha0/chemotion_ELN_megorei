# frozen_string_literal: true

# Filters of the current user's AI agent action log, shared by its list and its export (cf. Mcp::ActionSearch).
module AgentActionFilterHelpers
  extend Grape::API::Helpers

  UUID_FORMAT = /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/.freeze
  FILTERS = %i[q write_only tool_name status review_state agent_session_id api_token_id from to element_type
               element_id].freeze

  params :agent_action_filters do
    optional :q, type: String, desc: 'Words that must all occur in the tool, arguments, write result or error'
    optional :write_only, type: Boolean, default: false
    optional :tool_name, type: String
    optional :review_state, type: String, values: AgentAction::REVIEW_STATES
    optional :status, type: String, values: AgentAction::STATUSES
    optional :agent_session_id, type: String, regexp: UUID_FORMAT
    optional :api_token_id, type: Integer
    optional :from, type: String, desc: 'ISO 8601 date or time, inclusive'
    optional :to, type: String, desc: 'ISO 8601 date or time, inclusive; a date covers the whole day'
    optional :element_type, type: String, values: Mcp::ActionSearch::ELEMENT_TYPES,
                            desc: 'With element_id: the actions that changed the element, its analyses or files'
    optional :element_id, type: Integer
    all_or_none_of :element_type, :element_id
  end

  # @return [Mcp::ActionSearch] the search of the current user's actions by the request's filters
  def action_search
    @action_search ||= Mcp::ActionSearch.new(AgentAction.for_user(current_user), search_filters)
  rescue Mcp::ActionSearch::InvalidFilter => e
    error!(e.message, 400)
  end

  # A token stands for its whole agent, so a token card also lists the calls of the tokens it replaced.
  def search_filters
    filters = params.slice(*FILTERS)
    head = filters[:api_token_id] && ApiToken.agent_heads(current_user.api_tokens.to_a)[filters[:api_token_id]]
    head ? filters.merge(api_token_id: head.agent_lineage.pluck(:id)) : filters
  end

  # @return [ActiveRecord::Relation<AgentAction>] the current user's actions that match the filters, unordered
  def filtered_actions
    action_search.relation
  end
end
