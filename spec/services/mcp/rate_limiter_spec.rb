# frozen_string_literal: true

require 'rails_helper'

describe Mcp::RateLimiter do
  let(:user) { create(:person) }
  let(:token) { user.api_tokens.create!(name: 'agent') }
  let(:store) { ActiveSupport::Cache::MemoryStore.new }
  let(:limiter) { described_class.new(user: user, api_token: token, store: store) }

  before do
    stub_const('ENV', ENV.to_h.merge('MCP_RATE_LIMIT_CALLS' => '3', 'MCP_RATE_LIMIT_WRITES' => '2'))
    travel_to Time.zone.local(2026, 10, 26, 12, 0, 15)
  end

  def hits(count, write: false, with: limiter)
    Array.new(count) { with.hit(write: write) }
  end

  it 'allows calls up to the limit and refuses the next one with the time to wait' do
    results = hits(4)
    expect(results.first(3)).to all(be_nil)
    expect(results.last).to eq 'Rate limit reached: this API token may make at most 3 tool calls per minute. ' \
                               'Nothing was run. Retry in 45 seconds.'
  end

  it 'limits write calls separately' do
    expect(hits(3, write: true).last).to include('at most 2 write tool calls')
  end

  it 'counts write calls against the call limit' do
    hits(2, write: true)
    expect(hits(2).last).to include('at most 3 tool calls')
  end

  it 'still allows read calls once the write limit is reached' do
    hits(2, write: true)
    expect(limiter.hit(write: false)).to be_nil
  end

  it 'starts over in the next minute' do
    hits(4)
    travel 45.seconds
    expect(limiter.hit(write: false)).to be_nil
  end

  it 'counts each token on its own' do
    hits(4)
    other = described_class.new(user: user, api_token: user.api_tokens.create!(name: 'other'), store: store)
    expect(other.hit(write: false)).to be_nil
  end

  it 'counts per user without a token' do
    browser = described_class.new(user: user, store: store)
    expect(hits(4, with: browser).last).to include('your account may make')
  end

  it 'turns a limit off with 0' do
    stub_const('ENV', ENV.to_h.merge('MCP_RATE_LIMIT_CALLS' => '0'))
    expect(hits(5)).to all(be_nil)
  end

  it 'uses the defaults for unset or invalid values' do
    stub_const('ENV', ENV.to_h.merge('MCP_RATE_LIMIT_CALLS' => 'many').except('MCP_RATE_LIMIT_WRITES'))
    expect(described_class.limits).to eq(calls: 120, writes: 30)
  end

  context 'with a file store, the default production cache' do
    let(:store) { ActiveSupport::Cache::FileStore.new(Dir.mktmpdir) }

    after { FileUtils.rm_rf(store.cache_path) }

    it 'counts across store instances on the same directory' do
      hits(2)
      shared = ActiveSupport::Cache::FileStore.new(store.cache_path)
      limiter_b = described_class.new(user: user, api_token: token, store: shared)
      expect([limiter_b.hit(write: false), limiter_b.hit(write: false)]).to match [nil, include('at most 3')]
    end
  end

  describe '.store' do
    before { allow(described_class).to receive(:store).and_call_original }

    it 'is Rails.cache when caching is on' do
      allow(Rails).to receive(:cache).and_return(store)
      expect(described_class.store).to be store
    end

    it 'falls back to one process-local memory store when caching is off' do
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::NullStore.new)
      expect(described_class.store).to be_a(ActiveSupport::Cache::MemoryStore).and be(described_class.store)
    end
  end
end
