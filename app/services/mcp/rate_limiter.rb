# frozen_string_literal: true

module Mcp
  # Fixed one-minute windows of tools/call per API token (per user for browser sessions and JWTs), counted in the
  # cache so that all app processes sharing it share the count. A write call counts against both limits.
  class RateLimiter
    WINDOW = 60
    DEFAULT_CALLS = 120
    DEFAULT_WRITES = 30

    # Rails.cache, unless caching is off (NullStore), when a process-local store keeps the limit working.
    def self.store
      return Rails.cache unless Rails.cache.is_a?(ActiveSupport::Cache::NullStore)

      @store ||= ActiveSupport::Cache::MemoryStore.new
    end

    # MCP_RATE_LIMIT_CALLS and MCP_RATE_LIMIT_WRITES override the defaults; 0 turns a limit off.
    def self.limits
      { calls: env_limit('MCP_RATE_LIMIT_CALLS', DEFAULT_CALLS),
        writes: env_limit('MCP_RATE_LIMIT_WRITES', DEFAULT_WRITES) }
    end

    def self.env_limit(name, default)
      value = Integer(ENV.fetch(name, ''), exception: false)
      value.nil? || value.negative? ? default : value
    end
    private_class_method :env_limit

    # @param api_token [ApiToken, nil] nil for a browser session or JWT
    def initialize(user:, api_token: nil, store: self.class.store)
      @subject = api_token ? "token:#{api_token.id}" : "user:#{user.id}"
      @holder = api_token ? 'this API token' : 'your account'
      @store = store
    end

    # Counts one tools/call.
    # @return [String, nil] the refusal for the agent when a limit is exceeded, nil when the call may run
    def hit(write:)
      now = Time.current.to_i
      window = now / WINDOW
      limits = self.class.limits
      kind = over_limit(:calls, limits[:calls], window)
      kind ||= over_limit(:writes, limits[:writes], window) if write
      kind && refusal(kind, limits[kind], WINDOW - (now % WINDOW))
    end

    private

    # @return [Symbol, nil] +kind+ when this call exceeds its limit
    def over_limit(kind, limit, window)
      return if limit.zero?

      count = increment("mcp:rate:#{@subject}:#{kind}:#{window}")
      return if count <= limit

      Rails.logger.warn("[MCP] rate limit: #{@subject} exceeded #{limit} #{kind}/min") if count == limit + 1
      kind
    end

    # Memory, file and memcache stores increment only an existing key, so the first hit writes it.
    def increment(key)
      options = { expires_in: WINDOW * 2 }
      @store.increment(key, 1, options) ||
        (@store.write(key, 1, options.merge(raw: true, unless_exist: true)) && 1) ||
        @store.increment(key, 1, options) || 1
    end

    def refusal(kind, limit, retry_after)
      noun = kind == :writes ? 'write tool calls' : 'tool calls'
      "Rate limit reached: #{@holder} may make at most #{limit} #{noun} per minute. Nothing was run. " \
        "Retry in #{retry_after} seconds."
    end
  end
end
