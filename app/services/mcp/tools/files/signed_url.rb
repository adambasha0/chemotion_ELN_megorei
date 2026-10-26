# frozen_string_literal: true

module Mcp
  module Tools
    module Files
      # Capability URLs that move file bytes outside JSON-RPC: whoever holds one may upload one file, or download one
      # attachment, as the user and agent token it was issued to, until it expires. The endpoints check the user,
      # the token and its permissions again on use. The token is the signed JSON payload in URL-safe base64 followed
      # by its 64 hex digit HMAC, so it needs no separator.
      module SignedUrl
        LIFETIME = 15.minutes
        PURPOSES = { upload: 'mcp_upload', download: 'mcp_download' }.freeze
        PATHS = { upload: '/api/v1/mcp/uploads/', download: '/api/v1/mcp/files/' }.freeze
        TOKEN_FORMAT = /\A([A-Za-z0-9_-]+)(\h{64})\z/.freeze

        class << self
          # @param payload [Hash{String => Object}] the claims, e.g. user_id, api_token_id and what the URL grants
          # @return [Array(String, ActiveSupport::TimeWithZone)] the URL and when it expires
          def generate(purpose, payload)
            expires_at = LIFETIME.from_now
            signed = verifier.generate(payload.merge('purpose' => PURPOSES.fetch(purpose), 'exp' => expires_at.to_i))
            data, digest = signed.split('--')
            token = Base64.urlsafe_encode64(Base64.strict_decode64(data), padding: false) + digest
            ["#{root}#{PATHS.fetch(purpose)}#{token}", expires_at]
          end

          # @return [Hash{String => Object}, nil] the claims; nil when forged, expired or issued for another purpose
          def verify(purpose, token)
            match = TOKEN_FORMAT.match(token.to_s)
            return unless match

            data = Base64.strict_encode64(Base64.urlsafe_decode64(match[1]))
            claims = verifier.verified("#{data}--#{match[2]}")
            return unless claims.is_a?(Hash) && claims['purpose'] == PURPOSES.fetch(purpose)
            return unless claims['exp'].is_a?(Integer) && claims['exp'] > Time.current.to_i

            claims.except('purpose', 'exp')
          rescue ArgumentError, JSON::ParserError, ActiveSupport::MessageVerifier::InvalidSignature
            nil
          end

          private

          def verifier
            @verifier ||= ActiveSupport::MessageVerifier.new(
              Rails.application.key_generator.generate_key('mcp file transfer urls', 32),
              digest: 'SHA256', serializer: JSON,
            )
          end

          def root
            Rails.application.config.root_url.to_s.chomp('/')
          end
        end
      end
    end
  end
end
