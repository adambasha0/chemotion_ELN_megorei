# frozen_string_literal: true

# A single-use authorization code with the user's consent (agent_permissions, grant expiry), bound to client,
# redirect URI, PKCE challenge and resource. Only its SHA-256 digest is stored.
class OauthAuthorizationCode < ApplicationRecord
  LIFETIME = 60.seconds
  RETENTION = 1.day

  belongs_to :user
  belongs_to :oauth_client
  belongs_to :api_token, optional: true

  attr_reader :plain_code

  # @return [OauthAuthorizationCode] with plain_code set
  def self.issue!(attributes)
    where(expires_at: ...RETENTION.ago).delete_all
    plain = "chemoauth_code_#{SecureRandom.urlsafe_base64(32)}"
    code = create!(attributes.merge(code_digest: ApiToken.digest_for(plain), expires_at: LIFETIME.from_now))
    code.instance_variable_set(:@plain_code, plain)
    code
  end

  def self.lookup(raw)
    raw.is_a?(String) && raw.present? ? find_by(code_digest: ApiToken.digest_for(raw)) : nil
  end

  def expired?
    expires_at <= Time.current
  end

  # PKCE S256 (RFC 7636 section 4.6).
  def verifier_matches?(verifier)
    return false unless verifier.is_a?(String) && verifier.match?(/\A[A-Za-z0-9\-._~]{43,128}\z/)

    challenge = Base64.urlsafe_encode64(Digest::SHA256.digest(verifier), padding: false)
    ActiveSupport::SecurityUtils.secure_compare(challenge, code_challenge)
  end
end
