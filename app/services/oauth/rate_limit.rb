# frozen_string_literal: true

module Oauth
  # Fixed-window request counts per client IP in the shared cache (cf. Mcp::RateLimiter).
  # OAUTH_RATE_LIMIT_TOKEN and OAUTH_RATE_LIMIT_REGISTER override the defaults; 0 turns a limit off.
  module RateLimit
    LIMITS = {
      token: { env: 'OAUTH_RATE_LIMIT_TOKEN', default: 300, period: 60 },
      register: { env: 'OAUTH_RATE_LIMIT_REGISTER', default: 30, period: 3600 },
    }.freeze

    module_function

    # @return [Integer, nil] seconds until the window resets when +ip+ is over the limit, else nil
    def exceeded(bucket, ip)
      config = LIMITS.fetch(bucket)
      limit = Integer(ENV.fetch(config[:env], ''), exception: false) || config[:default]
      return if limit <= 0

      now = Time.current.to_i
      window = now / config[:period]
      count = increment("oauth:rate:#{bucket}:#{ip}:#{window}", config[:period] * 2)
      config[:period] - (now % config[:period]) if count > limit
    end

    def increment(key, expires_in)
      store = Mcp::RateLimiter.store
      options = { expires_in: expires_in }
      store.increment(key, 1, options) ||
        (store.write(key, 1, options.merge(raw: true, unless_exist: true)) && 1) ||
        store.increment(key, 1, options) || 1
    end
  end
end
