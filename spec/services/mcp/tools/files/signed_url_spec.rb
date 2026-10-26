# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Files::SignedUrl do
  let(:claims) { { 'user_id' => 2, 'api_token_id' => 5, 'upload_id' => SecureRandom.uuid } }

  def token_of(url)
    url.split('/').last
  end

  it 'round-trips the claims in a URL-safe token under the upload path' do
    url, expires_at = described_class.generate(:upload, claims)

    expect(url).to match(%r{/api/v1/mcp/uploads/[A-Za-z0-9_-]+\z})
    expect(described_class.verify(:upload, token_of(url))).to eq claims
    expect(expires_at).to be_within(5.seconds).of(15.minutes.from_now)
  end

  it 'rejects a token for another purpose, a tampered one and an expired one', :aggregate_failures do
    url, = described_class.generate(:upload, claims)
    token = token_of(url)
    tampered = "#{token[0...-1]}#{token[-1] == '0' ? '1' : '0'}"

    expect(described_class.verify(:download, token)).to be_nil
    expect(described_class.verify(:upload, tampered)).to be_nil
    expect(described_class.verify(:upload, 'not a token')).to be_nil
    travel(16.minutes) { expect(described_class.verify(:upload, token)).to be_nil }
  end
end
