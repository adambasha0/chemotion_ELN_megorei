# frozen_string_literal: true

module Oauth
  # Redirect URI rules: exact match, except that an http loopback URI matches on any port (RFC 8252 section 7.3).
  # Web clients use https; native clients may also use http loopback or a private-use scheme such as com.example.app.
  module RedirectUri
    LOOPBACK_HOSTS = %w[127.0.0.1 localhost [::1] ::1].freeze
    FORBIDDEN_SCHEMES = %w[javascript data file vbscript about blob ftp ws wss].freeze
    PRIVATE_SCHEME = /\A[a-z][a-z0-9+-]*(\.[a-z0-9+-]+)+\z/.freeze
    NATIVE_KINDS = %i[loopback private_scheme].freeze
    MAX_LENGTH = 2000

    module_function

    # @return [Symbol, nil] :https, :loopback or :private_scheme; nil when unusable as a redirect URI
    def kind(value)
      uri = parse(value)
      return unless uri

      case uri.scheme.downcase
      when 'https' then :https if uri.host.present?
      when 'http' then :loopback if loopback_host?(uri.host)
      else :private_scheme if private_scheme?(uri.scheme.downcase)
      end
    end

    def private_scheme?(scheme)
      PRIVATE_SCHEME.match?(scheme) && FORBIDDEN_SCHEMES.exclude?(scheme)
    end

    def valid_for?(value, application_type)
      kind = kind(value)
      application_type == 'native' ? kind.present? : kind == :https
    end

    # native when every URI is loopback or private-use, as a client that leaves out application_type means
    def infer_application_type(values)
      values.all? { |value| NATIVE_KINDS.include?(kind(value)) } ? 'native' : 'web'
    end

    def match?(registered, requested)
      return false if requested.blank?

      registered.any? do |candidate|
        ActiveSupport::SecurityUtils.secure_compare(candidate, requested) || loopback_match?(candidate, requested)
      end
    end

    def loopback_match?(candidate, requested)
      a = parse(candidate)
      b = parse(requested)
      return false unless a && b && kind(candidate) == :loopback && kind(requested) == :loopback

      a.host == b.host && a.path == b.path && a.query == b.query
    end

    def parse(value)
      return unless value.is_a?(String) && value.length <= MAX_LENGTH

      uri = URI.parse(value)
      uri if uri.scheme.present? && uri.fragment.nil? && uri.userinfo.nil?
    rescue URI::InvalidURIError
      nil
    end

    def loopback_host?(host)
      LOOPBACK_HOSTS.include?(host.to_s.downcase)
    end

    # +redirect_uri+ with +params+ added to its query.
    def with_params(redirect_uri, params)
      uri = URI.parse(redirect_uri)
      query = [uri.query.presence, URI.encode_www_form(params.compact)].compact.join('&')
      uri.query = query
      uri.to_s
    end
  end
end
