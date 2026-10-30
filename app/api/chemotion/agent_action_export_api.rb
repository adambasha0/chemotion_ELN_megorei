# frozen_string_literal: true

module Chemotion
  # Download of the current user's AI agent action log. Like AgentActionAPI it refuses chemtoken_ API tokens.
  # Mounted before AgentActionAPI, whose /agent_actions/:id route would otherwise take /agent_actions/export.
  class AgentActionExportAPI < Grape::API
    # Lets ?format=csv pass Grape's content negotiation; the body is written below.
    content_type :csv, 'text/csv'

    helpers AgentActionFilterHelpers

    helpers do
      def attachment(extension)
        header 'Content-Disposition',
               "attachment; filename=\"agent-actions-#{Time.current.utc.strftime('%Y%m%dT%H%M%SZ')}.#{extension}\""
      end
    end

    before do
      error!('403 Forbidden', 403) if current_token&.start_with?('chemtoken_')
      AgentAction.for_user(current_user).expire_stale!
    end

    namespace :agent_actions do
      desc 'Download the AI agent actions of the current user as CSV or JSON, newest first, at most 10000; ' \
           'the filters are those of the list'
      params do
        optional :format, type: String, values: %w[csv json], default: 'csv'
        use :agent_action_filters
      end
      get :export do
        export = Mcp::ActionLogExport.new(filtered_actions)
        truncated = export.truncated?
        header 'X-Export-Truncated', truncated.to_s
        attachment(params[:format])
        if params[:format] == 'json'
          { exported_at: Time.current.iso8601, truncated: truncated, agent_actions: export.entries }
        else
          content_type 'text/csv'
          env['api.format'] = :binary
          export.to_csv
        end
      end
    end
  end
end
