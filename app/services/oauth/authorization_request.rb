# frozen_string_literal: true

module Oauth
  # Validates the parameters of an authorization request (GET and the consent POST alike). An error about the client
  # or redirect URI is shown to the user (+fatal+); any later one goes back to the client (+error+).
  class AuthorizationRequest
    PARAMS = %w[response_type client_id redirect_uri state scope code_challenge code_challenge_method resource].freeze
    CHALLENGE = /\A[A-Za-z0-9\-._~]{43,128}\z/.freeze
    MAX_STATE_LENGTH = 2000

    attr_reader :client, :redirect_uri, :fatal, :error

    def initialize(params)
      @params = PARAMS.index_with { |key| params[key].is_a?(String) ? params[key] : nil }
      validate
    end

    def valid?
      fatal.nil? && error.nil?
    end

    def [](key)
      @params[key.to_s]
    end

    # The request parameters for the consent form, with the redirect URI that will be used.
    def form_params
      @params.merge('redirect_uri' => redirect_uri).compact
    end

    def resource
      self['resource'].presence || Oauth::Metadata.resource_url
    end

    # Client redirect with +params+ plus state and iss (RFC 9207).
    def redirect_url(params)
      Oauth::RedirectUri.with_params(redirect_uri, params.merge(state: self['state'].presence, iss: Oauth::Metadata.issuer))
    end

    def error_redirect_url
      redirect_url(error: error[:code], error_description: error[:description])
    end

    private

    def validate
      @client = Oauth::Clients.resolve(self['client_id'])
      @redirect_uri = choose_redirect_uri
      return @fatal = 'The redirect_uri is not registered for this client.' unless @redirect_uri

      @error = request_error
    rescue Oauth::Error => e
      @fatal = e.description || e.code
    end

    # Without redirect_uri, a client with exactly one https redirect URI uses that one.
    def choose_redirect_uri
      requested = self['redirect_uri']
      if requested.blank?
        uris = client.redirect_uris
        return uris.first if uris.one? && Oauth::RedirectUri.kind(uris.first) == :https

        return
      end
      requested if client.redirect_uri_allowed?(requested)
    end

    def request_error
      unless self['response_type'] == 'code'
        return failure('unsupported_response_type', 'Only response_type=code is supported.')
      end
      unless self['code_challenge_method'] == 'S256' && CHALLENGE.match?(self['code_challenge'].to_s)
        return failure('invalid_request', 'PKCE with code_challenge_method=S256 is required.')
      end
      return failure('invalid_request', 'state is too long.') if self['state'].to_s.length > MAX_STATE_LENGTH
      return if self['resource'].blank? || Oauth::Metadata.resource?(self['resource'])

      failure('invalid_target', "resource must be #{Oauth::Metadata.resource_url}.")
    end

    def failure(code, description)
      { code: code, description: description }
    end
  end
end
