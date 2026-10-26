# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Oauth::ClientMetadataFetcher do
  let(:url) { 'https://client.example/oauth/client.json' }
  let(:fetcher) { described_class.new }

  before { allow(described_class).to receive(:resolve).and_return(['93.184.216.34']) }

  describe '.blocked?' do
    %w[
      127.0.0.1 10.1.2.3 172.16.0.1 192.168.1.1 169.254.169.254 100.64.0.1 0.0.0.0 224.0.0.1
      ::1 ::ffff:127.0.0.1 ::ffff:10.0.0.1 fd00::1 fe80::1 not-an-ip
    ].each do |address|
      it("blocks #{address}") { expect(described_class.blocked?(address)).to be true }
    end

    %w[93.184.216.34 2606:4700:4700::1111].each do |address|
      it("allows #{address}") { expect(described_class.blocked?(address)).to be false }
    end
  end

  describe '.document_url?' do
    it 'needs https and a path' do
      expect(%W[#{url} http://client.example/c.json https://client.example/ https://client.example]
        .map { |value| described_class.document_url?(value) }).to eq [true, false, false, false]
    end
  end

  it 'returns the parsed document' do
    stub_request(:get, url).to_return(body: { client_id: url }.to_json)
    expect(fetcher.call(url)).to eq('client_id' => url)
  end

  it 'refuses a host resolving to a private address before connecting' do
    allow(described_class).to receive(:resolve).and_return(['192.168.0.10'])
    expect { fetcher.call(url) }.to raise_error(described_class::Error, /not a public address/)
  end

  it 'refuses a private IP literal' do
    allow(described_class).to receive(:resolve).and_call_original
    expect { fetcher.call('https://127.0.0.1/client.json') }.to raise_error(described_class::Error, /public/)
  end

  it 'does not follow redirects' do
    stub_request(:get, url).to_return(status: 302, headers: { 'Location' => 'https://169.254.169.254/' })
    expect { fetcher.call(url) }.to raise_error(described_class::Error, /HTTP 302/)
  end

  it 'refuses a large document' do
    stub_request(:get, url).to_return(body: { client_id: url, pad: 'x' * 6000 }.to_json)
    expect { fetcher.call(url) }.to raise_error(described_class::Error, /too large/)
  end

  it 'gives up on a timeout' do
    stub_request(:get, url).to_timeout
    expect { fetcher.call(url) }.to raise_error(described_class::Error, /could not be fetched/)
  end

  it 'refuses a document that is not an object' do
    stub_request(:get, url).to_return(body: '[]')
    expect { fetcher.call(url) }.to raise_error(described_class::Error, /not a JSON object/)
  end
end
