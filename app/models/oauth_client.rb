# frozen_string_literal: true

# An OAuth client of the MCP endpoint, from a Client ID Metadata Document (cimd) or Dynamic Client
# Registration (dcr). Cf. Oauth::Clients.
class OauthClient < ApplicationRecord
  REGISTRATION_TYPES = %w[cimd dcr].freeze

  has_many :api_tokens, dependent: :nullify
  has_many :oauth_authorization_codes, dependent: :delete_all

  validates :client_id, presence: true, uniqueness: true
  validates :registration_type, inclusion: { in: REGISTRATION_TYPES }
  validates :application_type, inclusion: { in: Oauth::Clients::APPLICATION_TYPES }
  validates :redirect_uris, presence: true

  def cimd?
    registration_type == 'cimd'
  end

  # The client's self-chosen name, else the host serving its metadata document.
  def display_name
    client_name.presence || (cimd? && URI.parse(client_id).host) || 'Unnamed app'
  end

  def redirect_uri_allowed?(uri)
    Oauth::RedirectUri.match?(redirect_uris, uri)
  end
end
