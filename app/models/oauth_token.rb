# frozen_string_literal: true

# An OAuth access or refresh token of a grant, which is an agent ApiToken. Only its SHA-256 digest is stored.
# A refresh token is used once (used_at); presenting it again revokes the grant (cf. Oauth::Grants).
class OauthToken < ApplicationRecord
  ACCESS = 'access'
  REFRESH = 'refresh'
  PREFIXES = { ACCESS => 'chemoauth_at_', REFRESH => 'chemoauth_rt_' }.freeze
  ACCESS_LIFETIME = 1.hour

  belongs_to :api_token

  validates :token_type, inclusion: { in: PREFIXES.keys }

  attr_reader :plain_token

  scope :usable, -> { where(revoked_at: nil, used_at: nil).where('oauth_tokens.expires_at > ?', Time.current) }

  # @return [OauthToken] with plain_token set
  def self.issue!(api_token:, token_type:, resource:, expires_at:)
    plain = "#{PREFIXES.fetch(token_type)}#{SecureRandom.urlsafe_base64(32)}"
    token = create!(api_token: api_token, token_type: token_type, resource: resource, expires_at: expires_at,
                    token_digest: ApiToken.digest_for(plain))
    token.instance_variable_set(:@plain_token, plain)
    token
  end

  def self.lookup(raw, token_type: nil)
    return unless raw.is_a?(String) && raw.present?

    scope = token_type ? where(token_type: token_type) : all
    scope.find_by(token_digest: ApiToken.digest_for(raw))
  end

  def self.access_token?(raw)
    raw.to_s.start_with?(PREFIXES[ACCESS])
  end

  # The grant an access token acts as, if the token is usable and issued for +resource+.
  # @return [ApiToken, nil]
  def self.authenticate_access(raw, resource:)
    token = usable.lookup(raw, token_type: ACCESS)
    return unless token && Oauth::Metadata.normalize(token.resource) == Oauth::Metadata.normalize(resource)

    api_token = ApiToken.active.find_by(id: token.api_token_id)
    api_token&.touch_last_used!
    api_token
  end
end
