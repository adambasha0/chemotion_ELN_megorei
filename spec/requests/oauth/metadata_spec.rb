# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'OAuth discovery' do
  let(:issuer) { Oauth::Metadata.issuer }

  it 'serves protected resource metadata for the MCP endpoint' do
    get '/.well-known/oauth-protected-resource/api/v1/mcp'
    expect(json).to include('resource' => "#{issuer}/api/v1/mcp", 'authorization_servers' => [issuer])
  end

  it 'serves the same metadata at the root well-known URL' do
    get '/.well-known/oauth-protected-resource'
    expect(json['resource']).to eq "#{issuer}/api/v1/mcp"
  end

  it 'knows no other protected resource' do
    get '/.well-known/oauth-protected-resource/api/v1/samples'
    expect(response).to have_http_status(:not_found)
  end

  it 'serves authorization server metadata' do
    get '/.well-known/oauth-authorization-server'
    expect(json).to include(
      'issuer' => issuer, 'token_endpoint' => "#{issuer}/oauth/token",
      'code_challenge_methods_supported' => ['S256'], 'token_endpoint_auth_methods_supported' => ['none'],
      'client_id_metadata_document_supported' => true, 'authorization_response_iss_parameter_supported' => true
    )
  end

  describe 'the MCP endpoint challenge' do
    let(:challenge) { %(Bearer resource_metadata="#{issuer}/.well-known/oauth-protected-resource/api/v1/mcp") }

    it 'points a request without credentials to the resource metadata' do
      post '/api/v1/mcp', params: '{}', headers: { 'Content-Type' => 'application/json' }
      expect(response.headers['WWW-Authenticate']).to eq %(#{challenge}, scope="mcp")
    end

    it 'flags an invalid token' do
      post '/api/v1/mcp', params: '{}', headers: { 'Content-Type' => 'application/json',
                                                   'Authorization' => 'Bearer chemoauth_at_unknown' }
      expect(response.headers['WWW-Authenticate']).to eq %(#{challenge}, scope="mcp", error="invalid_token")
    end

    it 'adds no challenge to other API routes' do
      get '/api/v1/users/current'
      expect(response.headers).not_to have_key('WWW-Authenticate')
    end
  end
end
