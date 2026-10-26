# frozen_string_literal: true

# PKCE pairs, clients and codes for the OAuth request specs.
module OauthHelpers
  REDIRECT_URI = 'https://app.example/callback'

  def pkce_verifier
    @pkce_verifier ||= SecureRandom.urlsafe_base64(48)
  end

  def pkce_challenge(verifier = pkce_verifier)
    Base64.urlsafe_encode64(Digest::SHA256.digest(verifier), padding: false)
  end

  def create_oauth_client(**attributes)
    OauthClient.create!({ client_id: "dcr_#{SecureRandom.hex(8)}", registration_type: 'dcr', client_name: 'Test App',
                          application_type: 'web', redirect_uris: [REDIRECT_URI] }.merge(attributes))
  end

  def read_permissions
    { 'access' => 'read', 'collections' => { 'mode' => 'all', 'items' => [] } }
  end

  def issue_code(user:, client:, **attributes)
    OauthAuthorizationCode.issue!({
      user: user, oauth_client: client, redirect_uri: REDIRECT_URI, code_challenge: pkce_challenge,
      resource: Oauth::Metadata.resource_url, scope: 'mcp', agent_permissions: read_permissions,
      grant_expires_at: 30.days.from_now
    }.merge(attributes)).plain_code
  end

  def redirect_params
    Rack::Utils.parse_query(URI.parse(response.location).query)
  end

  def json
    JSON.parse(response.body)
  end
end

RSpec.configure do |config|
  config.include OauthHelpers, file_path: %r{spec/(requests|services)/oauth}
end
