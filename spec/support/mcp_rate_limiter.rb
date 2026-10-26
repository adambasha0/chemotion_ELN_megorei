# frozen_string_literal: true

# Each example counts MCP rate limits in a store of its own: the test cache is shared across runs that reuse ids.
RSpec.configure do |config|
  config.before do
    allow(Mcp::RateLimiter).to receive(:store).and_return(ActiveSupport::Cache::MemoryStore.new)
  end
end
