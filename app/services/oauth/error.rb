# frozen_string_literal: true

module Oauth
  # An OAuth error response (RFC 6749 section 5.2): +code+ is the error value, +status+ the HTTP status.
  class Error < StandardError
    attr_reader :code, :status

    def initialize(code, description = nil, status: 400)
      super(description || code)
      @code = code
      @status = status
    end

    def description
      message == code ? nil : message
    end

    def body
      { error: code, error_description: description }.compact
    end
  end
end
