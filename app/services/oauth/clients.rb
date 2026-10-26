# frozen_string_literal: true

module Oauth
  # Finds OAuth clients: a Client ID Metadata Document URL is fetched (and cached), any other client_id must come
  # from Dynamic Client Registration. Stores only what the consent page and redirect checks need.
  module Clients
    DOCUMENT_TTL = 1.hour
    MAX_REDIRECT_URIS = 10
    NAME_LENGTH = 100
    APPLICATION_TYPES = %w[web native].freeze

    module_function

    # For the authorization endpoint; may fetch a metadata document.
    # @raise [Oauth::Error] invalid_client with a description for the user
    def resolve(client_id)
      raise Oauth::Error.new('invalid_client', 'client_id is missing.') if client_id.blank?

      Oauth::ClientMetadataFetcher.document_url?(client_id) ? document_client(client_id) : registered(client_id)
    end

    # The cached client of a metadata document URL, refetched after DOCUMENT_TTL.
    def document_client(client_id)
      client = OauthClient.find_by(client_id: client_id)
      return client if client&.metadata_fetched_at&.after?(DOCUMENT_TTL.ago)

      store_document(client || OauthClient.new(client_id: client_id, registration_type: 'cimd'),
                     Oauth::ClientMetadataFetcher.new.call(client_id))
    rescue Oauth::ClientMetadataFetcher::Error => e
      raise Oauth::Error.new('invalid_client', e.message)
    end

    def registered(client_id)
      OauthClient.find_by(client_id: client_id, registration_type: 'dcr') ||
        raise(Oauth::Error.new('invalid_client', 'This client is not registered with this ELN.'))
    end

    # RFC 7591 registration of a public client; the request's auth method is replaced by none.
    def register(metadata)
      raise Oauth::Error.new('invalid_client_metadata', 'The body must be a JSON object.') unless metadata.is_a?(Hash)

      attributes = client_attributes(metadata)
      OauthClient.create!(attributes.merge(client_id: "dcr_#{SecureRandom.hex(16)}", registration_type: 'dcr'))
    end

    def store_document(client, document)
      unless document['client_id'] == client.client_id
        raise Oauth::Error.new('invalid_client', 'The client metadata document names a different client_id.')
      end

      unless public_client?(document)
        raise Oauth::Error.new('invalid_client', 'Only public clients (token_endpoint_auth_method none) are supported.')
      end

      client.assign_attributes(client_attributes(document, document: true))
      client.metadata_fetched_at = Time.current
      client.save!
      client
    end

    # A document may prefer another method but list none among token_endpoint_auth_methods_supported (ChatGPT does).
    def public_client?(document)
      return false if document.key?('client_secret')

      method = document['token_endpoint_auth_method']
      supported = document['token_endpoint_auth_methods_supported']
      method.blank? || method == 'none' || (supported.is_a?(Array) && supported.include?('none'))
    end

    # @param document [Boolean] whether +metadata+ is a fetched metadata document rather than a registration
    # @return [Hash] client_name, client_uri, application_type and redirect_uris, validated
    def client_attributes(metadata, document: false)
      uris = redirect_uris(metadata['redirect_uris'], document)
      type = metadata['application_type'] || Oauth::RedirectUri.infer_application_type(uris)
      unless APPLICATION_TYPES.include?(type)
        raise metadata_error(document, 'invalid_client_metadata', 'application_type must be web or native.')
      end

      invalid = uris.reject { |uri| Oauth::RedirectUri.valid_for?(uri, type) }
      if invalid.any?
        raise metadata_error(document, 'invalid_redirect_uri',
                             "Redirect URI not allowed for a #{type} client: #{invalid.first.truncate(200)}")
      end

      { client_name: text(metadata['client_name']), client_uri: https_uri(metadata['client_uri']),
        application_type: type, redirect_uris: uris.uniq }
    end

    def redirect_uris(uris, document)
      return uris if uris.is_a?(Array) && uris.any? && uris.size <= MAX_REDIRECT_URIS && uris.all?(String)

      raise metadata_error(document, 'invalid_redirect_uri', "redirect_uris must list 1 to #{MAX_REDIRECT_URIS} URIs.")
    end

    # A bad metadata document makes the client invalid; a bad registration gets the RFC 7591 error code.
    def metadata_error(document, code, description)
      Oauth::Error.new(document ? 'invalid_client' : code, description)
    end

    def text(value)
      value.is_a?(String) ? value.squish.truncate(NAME_LENGTH).presence : nil
    end

    def https_uri(value)
      value if Oauth::RedirectUri.kind(value) == :https
    end
  end
end
