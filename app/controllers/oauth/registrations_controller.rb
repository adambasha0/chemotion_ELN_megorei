# frozen_string_literal: true

module Oauth
  # Dynamic Client Registration (RFC 7591) for clients without a Client ID Metadata Document.
  class RegistrationsController < ActionController::API
    include Oauth::EndpointHelpers

    def create
      return if rate_limited?(:register)

      client = Oauth::Clients.register(JSON.parse(request.raw_post))
      render status: :created, json: {
        client_id: client.client_id,
        client_id_issued_at: client.created_at.to_i,
        client_name: client.client_name,
        client_uri: client.client_uri,
        redirect_uris: client.redirect_uris,
        application_type: client.application_type,
        grant_types: %w[authorization_code refresh_token],
        response_types: ['code'],
        token_endpoint_auth_method: 'none',
      }.compact
    rescue JSON::ParserError
      raise Oauth::Error.new('invalid_client_metadata', 'The body must be a JSON object.')
    end
  end
end
