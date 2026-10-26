# frozen_string_literal: true

require 'ipaddr'
require 'resolv'

module Oauth
  # Fetches a Client ID Metadata Document: https only, public addresses only (checked after DNS resolution and
  # pinned for the connection), no redirects, at most MAX_BYTES within TIMEOUT seconds.
  class ClientMetadataFetcher
    class Error < StandardError; end

    TIMEOUT = 3
    MAX_BYTES = 5 * 1024
    BLOCKED_RANGES = %w[
      0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.0.0.0/24 192.0.2.0/24
      192.88.99.0/24 192.168.0.0/16 198.18.0.0/15 198.51.100.0/24 203.0.113.0/24 224.0.0.0/4 240.0.0.0/4
      ::/128 ::1/128 64:ff9b::/96 100::/64 2001::/23 2001:db8::/32 2002::/16 fc00::/7 fe80::/10 ff00::/8
    ].map { |range| IPAddr.new(range) }.freeze

    # A client_id that names a metadata document: an https URL with a path.
    def self.document_url?(client_id)
      uri = URI.parse(client_id.to_s)
      uri.is_a?(URI::HTTPS) && uri.host.present? && uri.path.present? && uri.path != '/' &&
        uri.userinfo.nil? && uri.fragment.nil?
    rescue URI::InvalidURIError
      false
    end

    # @return [Array<String>] the addresses of +host+; an IP literal resolves to itself
    def self.resolve(host)
      literal = host.to_s.delete_prefix('[').delete_suffix(']')
      return [literal] if literal.match?(Resolv::IPv4::Regex) || literal.match?(Resolv::IPv6::Regex)

      Resolv::DNS.open do |dns|
        dns.timeouts = 1.5
        dns.getaddresses(host).map(&:to_s)
      end
    end

    def self.blocked?(address)
      ip = IPAddr.new(address)
      ip = ip.native if ip.ipv6? && ip.ipv4_mapped?
      BLOCKED_RANGES.any? { |range| range.family == ip.family && range.include?(ip) }
    rescue IPAddr::InvalidAddressError
      true
    end

    # @return [Hash] the parsed document
    # @raise [Error] with a message that can be shown to the user
    def call(url)
      raise Error, 'The client ID is not an https URL with a path.' unless self.class.document_url?(url)

      uri = URI.parse(url)
      body = Timeout.timeout(TIMEOUT) { download(uri, public_address(uri.host)) }
      document = JSON.parse(body)
      raise Error, 'The client metadata document is not a JSON object.' unless document.is_a?(Hash)

      document
    rescue JSON::ParserError
      raise Error, 'The client metadata document is not valid JSON.'
    rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, Net::HTTPBadResponse,
           Resolv::ResolvError, IOError
      raise Error, 'The client metadata document could not be fetched.'
    end

    private

    def public_address(host)
      addresses = self.class.resolve(host)
      raise Error, 'The client ID host does not resolve.' if addresses.empty?
      raise Error, 'The client ID host is not a public address.' if addresses.any? { |a| self.class.blocked?(a) }

      addresses.find { |address| address.include?('.') } || addresses.first
    end

    def download(uri, address)
      http = Net::HTTP.new(uri.host, uri.port)
      http.ipaddr = address
      http.use_ssl = true
      http.verify_mode = OpenSSL::SSL::VERIFY_PEER
      http.open_timeout = http.read_timeout = http.ssl_timeout = TIMEOUT
      request = Net::HTTP::Get.new(uri.request_uri, 'Accept' => 'application/json')
      http.start { |connection| connection.request(request) { |response| return read_body(response) } }
    end

    def read_body(response)
      raise Error, "The client metadata document answered HTTP #{response.code}." unless response.code == '200'

      body = +''
      response.read_body do |chunk|
        body << chunk
        raise Error, 'The client metadata document is too large.' if body.bytesize > MAX_BYTES
      end
      body
    end
  end
end
