# frozen_string_literal: true

module Chemotion
  # Model Context Protocol endpoint (Streamable HTTP). Authenticated like any API call, typically with a chemtoken_
  # bearer token from the user's account settings. initialize answers with an Mcp-Session-Id header.
  class McpAPI < Grape::API
    SESSION_HEADER = 'Mcp-Session-Id'

    rescue_from Grape::Exceptions::InvalidMessageBody do
      error!({ jsonrpc: '2.0', id: nil, error: { code: Mcp::Server::PARSE_ERROR, message: 'Parse error' } }, 400)
    end

    helpers do
      # The current user's session named by the Mcp-Session-Id header; an unknown or foreign id is ignored.
      def mcp_session
        id = headers[SESSION_HEADER]
        return if id.blank?

        session = AgentSession.for_user(current_user).find_by(id: id)
        session&.update!(last_seen_at: Time.current)
        session
      end
    end

    namespace :mcp do
      desc 'MCP JSON-RPC message or batch'
      post do
        error!(Mcp::AgentAccess.denied_response, 403) unless Mcp::AgentAccess.enabled?(current_user)

        payload = JSON.parse(request.body.tap(&:rewind).read)
        server = Mcp::Server.new(user: current_user, api_token: current_api_token, session: mcp_session)
        response = server.handle(payload)
        header SESSION_HEADER, server.session.id if server.session_started?
        if response.nil?
          status 202
          ''
        else
          status 200
          response
        end
      rescue JSON::ParserError
        error!({ jsonrpc: '2.0', id: nil, error: { code: Mcp::Server::PARSE_ERROR, message: 'Parse error' } }, 400)
      end

      desc 'Server-initiated streams are not offered'
      get do
        header 'Allow', 'POST'
        error!({ error: 'Use POST for MCP messages' }, 405)
      end
    end
  end
end
