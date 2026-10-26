# frozen_string_literal: true

module Oauth
  # Authorization endpoint and consent page. Needs an ELN login: Devise sends the user to sign in and back here.
  class AuthorizationsController < ApplicationController
    MAX_DAYS = 600
    DEFAULT_DAYS = 30
    TWO_FACTOR_MESSAGE = 'Connecting an AI app needs two-factor authentication on your account, as API tokens ' \
                         'do. Enable it under Account settings, then connect again.'

    # ApplicationController verifies CSRF for JSON requests only; the consent form needs it always.
    protect_from_forgery with: :exception
    content_security_policy { |policy| policy.frame_ancestors :none }

    before_action :protect_page
    before_action :load_authorization

    def new
      render_consent
    end

    def create
      return deny unless params[:decision] == 'allow'

      reason = blocked_reason
      return deny(reason) if reason

      days = Integer(params[:expires_in_days].to_s, exception: false)
      grant = ApiToken.new(user: current_user, oauth_client: @authorization.client,
                           agent_permissions: submitted_permissions)
      problem = consent_problem(grant, days)
      return render_consent(error: problem, permissions: grant.agent_permissions, days: days) if problem

      redirect_to_client(@authorization.redirect_url(code: issue_code(grant.agent_permissions, days)))
    end

    private

    def deny(description = nil)
      redirect_to_client(@authorization.redirect_url(error: 'access_denied', error_description: description))
    end

    def issue_code(agent_permissions, days)
      OauthAuthorizationCode.issue!(
        user: current_user, oauth_client: @authorization.client, redirect_uri: @authorization.redirect_uri,
        code_challenge: @authorization[:code_challenge], resource: Oauth::Metadata.resource_url, scope: Oauth::Metadata::SCOPE,
        agent_permissions: agent_permissions, grant_expires_at: days.days.from_now
      ).plain_code
    end

    def protect_page
      response.headers['X-Frame-Options'] = 'DENY'
      response.headers['Cache-Control'] = 'no-store'
      response.headers['Referrer-Policy'] = 'same-origin'
    end

    def load_authorization
      @authorization = Oauth::AuthorizationRequest.new(params)
      if @authorization.fatal
        @message = @authorization.fatal
        render :failure, status: :bad_request
      elsif @authorization.error
        redirect_to_client(@authorization.error_redirect_url)
      end
    end

    def blocked_reason
      return Mcp::AgentAccess::DENIED_MESSAGE unless Mcp::AgentAccess.enabled?(current_user)

      TWO_FACTOR_MESSAGE unless current_user.otp_required_for_login
    end

    def submitted_permissions
      permissions = JSON.parse(params[:agent_permissions].to_s)
      permissions.is_a?(Hash) ? permissions : nil
    rescue JSON::ParserError
      nil
    end

    def consent_problem(grant, days)
      return "Days valid must be between 1 and #{MAX_DAYS}." unless days&.between?(1, MAX_DAYS)

      grant.errors.full_messages.join('; ') unless grant.valid?
    end

    def render_consent(error: nil, permissions: nil, days: DEFAULT_DAYS)
      @props = consent_props.merge(error: error, permissions: permissions, days: days || DEFAULT_DAYS)
      render :new, status: error ? :unprocessable_entity : :ok
    end

    def consent_props
      client = @authorization.client
      redirect = URI.parse(@authorization.redirect_uri)
      {
        action: oauth_authorize_path,
        authenticityToken: form_authenticity_token,
        params: @authorization.form_params,
        client: { name: client.display_name, uri: client.client_uri, clientId: client.client_id,
                  registration: client.registration_type, redirectTo: redirect.host || "#{redirect.scheme}:" },
        userName: current_user.name,
        blocked: blocked_reason,
        maxDays: MAX_DAYS,
      }
    end

    # The redirect carries the authorization code, so the log shows it filtered.
    def redirect_to_client(url)
      request.set_header('action_dispatch.redirect_filter', [/./])
      redirect_to url, status: request.post? ? :see_other : :found
    end
  end
end
