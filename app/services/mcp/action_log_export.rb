# frozen_string_literal: true

require 'csv'

module Mcp
  # AI agent actions as a downloadable audit log (CSV or JSON), newest first and capped at MAX_ROWS.
  class ActionLogExport
    MAX_ROWS = 10_000
    COLUMNS = %i[id time session_id client token_name tool write status review_state changes arguments error
                 approved_by reverted_at].freeze
    # Leaves out the result and preview payloads, which the export does not show.
    LOADED = %i[id created_at agent_session_id api_token_id approved_by_id tool_name write status review_state
                record_changes arguments error reverted_at expires_at].freeze
    # Spreadsheet apps evaluate a cell that starts with one of these as a formula.
    FORMULA_START = /\A[=+\-@\t\r]/.freeze

    # @param actions [ActiveRecord::Relation<AgentAction>] the actions to export
    def initialize(actions)
      @actions = actions
    end

    def truncated?
      @actions.limit(MAX_ROWS + 1).count > MAX_ROWS
    end

    def to_csv
      CSV.generate do |csv|
        csv << COLUMNS
        loaded.each { |action| csv << csv_row(entry(action)) }
      end
    end

    # @return [Array<Hash>] one entry per action, with changes and arguments kept structured
    def entries
      loaded.map { |action| entry(action) }
    end

    private

    def loaded
      @actions.select(LOADED).includes(:agent_session, :api_token, :approved_by)
              .reorder(created_at: :desc, id: :desc).limit(MAX_ROWS)
    end

    def entry(action)
      session = action.agent_session
      {
        id: action.id, time: action.created_at.iso8601, session_id: action.agent_session_id,
        client: [session&.client_name, session&.client_version].compact.join(' ').presence,
        token_name: action.api_token&.name, tool: action.tool_name, write: action.write,
        status: action.expired? ? 'expired' : action.status, review_state: action.review_state,
        changes: action.record_changes, arguments: action.arguments, error: action.error,
        approved_by: action.approved_by&.name, reverted_at: action.reverted_at&.iso8601
      }
    end

    # changes as type:id:action;… and arguments as JSON text.
    def csv_row(entry)
      changes = entry[:changes].map { |change| change.values_at('type', 'id', 'action').join(':') }.join(';')
      values = entry.merge(changes: changes, arguments: JSON.generate(entry[:arguments]))
      COLUMNS.map { |column| cell(values[column]) }
    end

    def cell(value)
      value.is_a?(String) && value.match?(FORMULA_START) ? "'#{value}" : value
    end
  end
end
