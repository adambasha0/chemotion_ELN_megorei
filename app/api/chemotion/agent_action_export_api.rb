# frozen_string_literal: true

module Chemotion
  # Download of the current user's AI agent action log. Like AgentActionAPI it refuses chemtoken_ API tokens.
  # Mounted before AgentActionAPI, whose /agent_actions/:id route would otherwise take /agent_actions/export.
  class AgentActionExportAPI < Grape::API
    # Lets ?format=csv pass Grape's content negotiation; the body is written below.
    content_type :csv, 'text/csv'

    helpers do
      # With end_of_day, a date alone covers that whole day.
      # @return [ActiveSupport::TimeWithZone, nil]
      def time_param(name, end_of_day: false)
        value = params[name]
        return if value.blank?

        time = Time.zone.iso8601(value)
        end_of_day && value.match?(/\A\d{4}-\d{2}-\d{2}\z/) ? time.end_of_day : time
      rescue ArgumentError
        error!("#{name} must be an ISO 8601 date or time", 400)
      end

      def exported_actions
        actions = AgentAction.for_user(current_user)
        from = time_param(:from)
        to = time_param(:to, end_of_day: true)
        actions = actions.where(created_at: from..) if from
        actions = actions.where(created_at: ..to) if to
        actions = actions.where(agent_session_id: params[:agent_session_id]) if params[:agent_session_id]
        actions
      end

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
      desc 'Download the AI agent actions of the current user as CSV or JSON, newest first, at most 10000'
      params do
        optional :format, type: String, values: %w[csv json], default: 'csv'
        optional :from, type: String, desc: 'ISO 8601 date or time, inclusive'
        optional :to, type: String, desc: 'ISO 8601 date or time, inclusive; a date covers the whole day'
        optional :agent_session_id, type: String, regexp: AgentActionAPI::UUID_FORMAT
      end
      get :export do
        export = Mcp::ActionLogExport.new(exported_actions)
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
