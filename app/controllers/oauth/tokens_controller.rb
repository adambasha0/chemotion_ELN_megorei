# frozen_string_literal: true

module Oauth
  # Token (RFC 6749 section 3.2) and revocation (RFC 7009) endpoints for public clients; form-encoded or JSON bodies.
  class TokensController < ActionController::API
    include Oauth::EndpointHelpers

    PARAMS = %i[grant_type code redirect_uri code_verifier client_id refresh_token resource token
                token_type_hint].freeze

    def create
      return if rate_limited?(:token)

      render json: grant
    end

    def revoke
      return if rate_limited?(:token)

      Oauth::Grants.revoke(oauth_params)
      head :ok
    end

    private

    def grant
      case oauth_params[:grant_type]
      when 'authorization_code' then Oauth::Grants.exchange_code(oauth_params)
      when 'refresh_token' then Oauth::Grants.refresh(oauth_params)
      else raise Oauth::Error.new('unsupported_grant_type', 'grant_type must be authorization_code or refresh_token.')
      end
    end

    # A public client may name itself in HTTP Basic with an empty secret instead of client_id.
    def oauth_params
      @oauth_params ||= PARAMS.index_with { |key| params[key].is_a?(String) ? params[key] : nil }.tap do |values|
        values[:client_id] ||= basic_client_id
      end
    end

    def basic_client_id
      basic = ActionController::HttpAuthentication::Basic
      CGI.unescape(basic.user_name_and_password(request).first.to_s) if basic.has_basic_credentials?(request)
    end
  end
end
