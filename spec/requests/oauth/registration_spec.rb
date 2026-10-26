# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'OAuth dynamic client registration' do
  def register(body)
    post '/oauth/register', params: body.to_json, headers: { 'Content-Type' => 'application/json' }
  end

  it 'registers a public web client' do
    register(client_name: 'Claude', redirect_uris: ['https://claude.ai/api/mcp/auth_callback'],
             application_type: 'web', token_endpoint_auth_method: 'client_secret_post')
    expect([response.status, json]).to match [
      201, hash_including('client_id' => start_with('dcr_'), 'token_endpoint_auth_method' => 'none',
                          'redirect_uris' => ['https://claude.ai/api/mcp/auth_callback'])
    ]
  end

  it 'stores no client secret' do
    register(client_name: 'Claude', redirect_uris: ['https://claude.ai/api/mcp/auth_callback'])
    expect(json).not_to have_key('client_secret')
  end

  it 'treats a client with only loopback redirect URIs as native' do
    register(client_name: 'Claude Code', redirect_uris: ['http://localhost:4567/callback'])
    expect(OauthClient.find_by(client_id: json['client_id']).application_type).to eq 'native'
  end

  it 'refuses an http redirect URI for a web client' do
    register(redirect_uris: ['http://app.example/callback'], application_type: 'web')
    expect([response.status, json['error']]).to eq [400, 'invalid_redirect_uri']
  end

  it 'refuses a javascript redirect URI' do
    register(redirect_uris: ['javascript:alert(1)'], application_type: 'native')
    expect(json['error']).to eq 'invalid_redirect_uri'
  end

  it 'refuses an unknown application_type' do
    register(redirect_uris: ['https://app.example/cb'], application_type: 'browser')
    expect(json['error']).to eq 'invalid_client_metadata'
  end

  it 'refuses a body that is not JSON' do
    post '/oauth/register', params: 'nope', headers: { 'Content-Type' => 'application/json' }
    expect(json['error']).to eq 'invalid_client_metadata'
  end

  it 'limits registrations per address' do
    stub_const('ENV', ENV.to_h.merge('OAUTH_RATE_LIMIT_REGISTER' => '2'))
    allow(Mcp::RateLimiter).to receive(:store).and_return(ActiveSupport::Cache::MemoryStore.new)
    3.times { register(redirect_uris: ['https://app.example/cb']) }
    expect([response.status, response.headers['Retry-After']]).to match [429, be_present]
  end
end
