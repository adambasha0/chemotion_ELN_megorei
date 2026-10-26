# frozen_string_literal: true

module Mcp
  module Tools
    module Files
      # Base of the Rack endpoints behind the signed upload and download URLs (routed in config/routes.rb ahead of
      # the Grape API). The URL is the credential, so no Authorization header is needed; on every use the user, the
      # agent token, the admin opt-in and the token's tool permissions are checked again and the rate limit counts.
      # Plain Rack keeps request bodies away from Rails' parameter parsing and logging.
      class TransferEndpoint
        Refused = Class.new(StandardError) do
          attr_reader :status

          def initialize(status, message)
            @status = status
            super(message)
          end
        end

        def self.call(env)
          new(env).respond
        end

        def initialize(env)
          @env = env
          @request = Rack::Request.new(env)
        end

        def respond
          handle
        rescue Refused => e
          json(e.status, error: e.message)
        rescue StandardError => e
          Rails.logger.error("[MCP] #{self.class.name} failed: #{e.class}: #{e.message}")
          json(500, error: 'The file transfer failed on the server')
        end

        private

        attr_reader :user, :api_token, :permissions, :payload

        # @param tool [Class<Mcp::Tool>] the tool whose permission the URL stands for
        def authorize!(purpose, tool, write:)
          @payload = SignedUrl.verify(purpose, token)
          raise Refused.new(403, "This URL is invalid or has expired. #{renew_hint}") unless @payload

          load_credentials!

          @permissions = Permissions.for_token(@api_token)
          raise Refused.new(403, "The agent token no longer allows #{tool.tool_name}") unless allowed?(tool)

          refusal = RateLimiter.new(user: @user, api_token: @api_token).hit(write: write)
          raise Refused.new(429, refusal) if refusal
        end

        def load_credentials!
          @user = User.find_by(id: @payload['user_id'])
          @api_token = @payload['api_token_id'] && ApiToken.active.find_by(id: @payload['api_token_id'], user: @user)
          raise Refused.new(403, 'The user or agent token of this URL is no longer active') if credentials_gone?
          raise Refused.new(403, AgentAccess::DENIED_MESSAGE) unless AgentAccess.enabled?(@user)
        end

        def credentials_gone?
          @user.nil? || (@payload['api_token_id'] && @api_token.nil?)
        end

        def allowed?(tool)
          @permissions.tool_allowed?(tool) && (tool.annotations[:readOnlyHint] || @permissions.write_allowed?)
        end

        def token
          @env.dig('action_dispatch.request.path_parameters', :token).to_s
        end

        def json(status, body)
          [status, { 'Content-Type' => 'application/json', 'Cache-Control' => 'no-store' }, [JSON.generate(body)]]
        end
      end
    end
  end
end
