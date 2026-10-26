# frozen_string_literal: true

module Oauth
  # Shared by the JSON endpoints of the authorization server: no caching, rate limits, RFC 6749 error bodies.
  module EndpointHelpers
    extend ActiveSupport::Concern

    included do
      before_action { response.headers['Cache-Control'] = 'no-store' }
      before_action { response.headers['Pragma'] = 'no-cache' }
      rescue_from(Oauth::Error) { |error| render json: error.body, status: error.status }
    end

    private

    # @return [Boolean] whether the request was refused for exceeding the +bucket+ limit
    def rate_limited?(bucket)
      retry_after = Oauth::RateLimit.exceeded(bucket, request.remote_ip)
      return false unless retry_after

      response.headers['Retry-After'] = retry_after.to_s
      render json: { error: 'temporarily_unavailable', error_description: 'Too many requests, retry later.' },
             status: :too_many_requests
      true
    end
  end
end
