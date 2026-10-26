# frozen_string_literal: true

module Oauth
  # Token endpoint and revocation logic. One grant is one agent ApiToken (oauth_client set): the token settings,
  # action log, approval policy and rate limits treat it like any agent token, and revoking it ends the grant.
  module Grants
    module_function

    # grant_type=authorization_code
    def exchange_code(params)
      client = client!(params)
      code = OauthAuthorizationCode.lookup(params[:code]) || raise(invalid_grant('The authorization code is invalid.'))
      outcome = OauthAuthorizationCode.transaction { redeem(code.lock!, client, params) }
      outcome.is_a?(Oauth::Error) ? raise(outcome) : outcome
    rescue ActiveRecord::RecordInvalid => e
      raise invalid_grant("The granted permissions are no longer valid: #{e.record.errors.full_messages.join('; ')}")
    end

    # @return [Hash, Oauth::Error] the token response, or the error once the transaction can commit
    def redeem(code, client, params)
      return redeem_reused_code(code) if code.used_at

      problem = code_problem(code, client, params)
      return problem if problem

      code.update!(used_at: Time.current)
      api_token = create_grant(code)
      code.update!(api_token: api_token)
      issue_pair(api_token, code.resource)
    end

    # grant_type=refresh_token; the refresh token rotates, and a reused one revokes the grant.
    def refresh(params)
      client = client!(params)
      token = OauthToken.lookup(params[:refresh_token], token_type: OauthToken::REFRESH) ||
              raise(invalid_grant('The refresh token is invalid.'))
      outcome = OauthToken.transaction do
        token.lock!
        next revoke_reused_refresh(token) if token.used_at || token.revoked_at

        problem = refresh_problem(token, client, params)
        next problem if problem

        token.update!(used_at: Time.current)
        issue_pair(token.api_token, token.resource)
      end
      outcome.is_a?(Oauth::Error) ? raise(outcome) : outcome
    end

    # RFC 7009: a refresh token ends the whole grant, an access token only itself. Unknown tokens are ignored.
    def revoke(params)
      token = OauthToken.lookup(params[:token])
      return unless token
      return if params[:client_id].present? && token.api_token.oauth_client&.client_id != params[:client_id]

      if token.token_type == OauthToken::REFRESH
        token.api_token.revoke! unless token.api_token.revoked_at
      else
        token.update!(revoked_at: Time.current)
      end
    end

    def client!(params)
      OauthClient.find_by(client_id: params[:client_id].to_s) ||
        raise(Oauth::Error.new('invalid_client', 'Unknown client_id.', status: 401))
    end

    def code_problem(code, client, params)
      failure = {
        'The authorization code has expired.' => code.expired?,
        'The authorization code was issued to another client.' => code.oauth_client_id != client.id,
        'redirect_uri does not match the authorization request.' => params[:redirect_uri] != code.redirect_uri,
        'code_verifier does not match the code_challenge.' => !code.verifier_matches?(params[:code_verifier]),
      }.key(true)
      return invalid_grant(failure) if failure

      resource_problem(code.resource, params) || access_problem(code.user)
    end

    def refresh_problem(token, client, params)
      api_token = token.api_token
      unless token.expires_at.future? && api_token.revoked_at.nil?
        return invalid_grant('The refresh token has expired or was revoked.')
      end
      return invalid_grant('The refresh token was issued to another client.') if api_token.oauth_client_id != client.id

      resource_problem(token.resource, params) || access_problem(api_token.user)
    end

    def resource_problem(granted, params)
      requested = params[:resource]
      return if requested.blank? || Oauth::Metadata.normalize(requested) == Oauth::Metadata.normalize(granted)

      Oauth::Error.new('invalid_target', "resource must be #{granted}.")
    end

    def access_problem(user)
      invalid_grant(Mcp::AgentAccess::DENIED_MESSAGE) unless Mcp::AgentAccess.enabled?(user)
    end

    # A second redemption means the code leaked: the grant issued for it is revoked (RFC 6749 section 4.1.2).
    def redeem_reused_code(code)
      code.api_token&.revoke! unless code.api_token&.revoked_at
      invalid_grant('The authorization code was already used.')
    end

    def revoke_reused_refresh(token)
      token.api_token.revoke! unless token.api_token.revoked_at
      invalid_grant('The refresh token was already used or revoked; the grant is revoked.')
    end

    def create_grant(code)
      ApiToken.create!(user: code.user, oauth_client: code.oauth_client, name: code.oauth_client.display_name,
                       agent_permissions: code.agent_permissions, expires_at: code.grant_expires_at)
    end

    # Drops the grant's expired tokens; used refresh tokens stay until they expire, for reuse detection.
    def issue_pair(api_token, resource)
      api_token.oauth_tokens.where(expires_at: ...Time.current).delete_all
      access = OauthToken.issue!(api_token: api_token, token_type: OauthToken::ACCESS, resource: resource,
                                 expires_at: [OauthToken::ACCESS_LIFETIME.from_now, api_token.expires_at].min)
      refresh = OauthToken.issue!(api_token: api_token, token_type: OauthToken::REFRESH, resource: resource,
                                  expires_at: api_token.expires_at)
      { access_token: access.plain_token, token_type: 'Bearer', expires_in: (access.expires_at - Time.current).round,
        refresh_token: refresh.plain_token, scope: Oauth::Metadata::SCOPE }
    end

    def invalid_grant(description)
      Oauth::Error.new('invalid_grant', description)
    end
  end
end
