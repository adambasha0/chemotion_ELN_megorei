# frozen_string_literal: true

module Oauth
  # The ELN as OAuth 2.1 authorization server for its own MCP endpoint, which is the only protected resource.
  # Issuer and resource URLs derive from PUBLIC_URL (config.root_url).
  module Metadata
    SCOPE = 'mcp'
    MCP_PATH = '/api/v1/mcp'
    PROTECTED_RESOURCE_PATH = '/.well-known/oauth-protected-resource'

    def self.issuer
      Rails.application.config.root_url.to_s.chomp('/')
    end

    def self.resource_url
      "#{issuer}#{MCP_PATH}"
    end

    def self.protected_resource_metadata_url
      "#{issuer}#{PROTECTED_RESOURCE_PATH}#{MCP_PATH}"
    end

    # Whether +value+ names the MCP endpoint; scheme and host case and a trailing slash are ignored.
    def self.resource?(value)
      normalized = normalize(value)
      normalized.present? && ActiveSupport::SecurityUtils.secure_compare(normalized, normalize(resource_url))
    end

    def self.normalize(value)
      URI.parse(value.to_s).normalize.to_s.chomp('/')
    rescue URI::InvalidURIError
      nil
    end

    # RFC 9728
    def self.protected_resource
      {
        resource: resource_url,
        authorization_servers: [issuer],
        scopes_supported: [SCOPE],
        bearer_methods_supported: ['header'],
        resource_name: 'Chemotion ELN',
      }
    end

    # RFC 8414
    def self.authorization_server
      {
        issuer: issuer,
        authorization_endpoint: "#{issuer}/oauth/authorize",
        token_endpoint: "#{issuer}/oauth/token",
        registration_endpoint: "#{issuer}/oauth/register",
        revocation_endpoint: "#{issuer}/oauth/revoke",
        scopes_supported: [SCOPE],
        response_types_supported: ['code'],
        response_modes_supported: ['query'],
        grant_types_supported: %w[authorization_code refresh_token],
        code_challenge_methods_supported: ['S256'],
        token_endpoint_auth_methods_supported: ['none'],
        revocation_endpoint_auth_methods_supported: ['none'],
        client_id_metadata_document_supported: true,
        authorization_response_iss_parameter_supported: true,
      }
    end

    # WWW-Authenticate value for a 401 from the MCP endpoint.
    def self.challenge(invalid_token: false)
      value = %(Bearer resource_metadata="#{protected_resource_metadata_url}", scope="#{SCOPE}")
      invalid_token ? %(#{value}, error="invalid_token") : value
    end
  end
end
