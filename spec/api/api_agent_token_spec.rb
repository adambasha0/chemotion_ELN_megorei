# frozen_string_literal: true

require 'rails_helper'

describe API do
  let(:user) { create(:person) }
  let(:agent_token) do
    user.api_tokens.create!(name: 'agent', agent_permissions: { access: 'read', collections: { mode: 'all' } })
  end
  let(:ping) { { jsonrpc: '2.0', id: 1, method: 'ping' }.to_json }

  include_context 'with MCP agent access'

  def bearer(token)
    { 'Authorization' => "Bearer #{token.plain_token}", 'Content-Type' => 'application/json' }
  end

  context 'with an agent token' do
    it 'refuses a normal route' do
      get '/api/v1/collections', headers: bearer(agent_token)
      expect(response).to have_http_status(:forbidden)
    end

    it 'refuses the token management routes' do
      put "/api/v1/users/auth_token/#{agent_token.id}/agent_permissions",
          params: { agent_permissions: nil }.to_json, headers: bearer(agent_token)
      expect(response).to have_http_status(:forbidden)
      expect(agent_token.reload).to be_agent_token
    end

    it 'refuses a public route' do
      get '/api/v1/public/ping', headers: bearer(agent_token)
      expect(response).to have_http_status(:forbidden)
    end

    it 'answers on the MCP endpoint' do
      post '/api/v1/mcp', params: ping, headers: bearer(agent_token)
      expect(response).to have_http_status(:ok)
    end
  end

  context 'with a classic token' do
    let(:classic_token) { user.api_tokens.create!(name: 'classic') }

    it 'still reaches normal routes and the MCP endpoint' do
      get '/api/v1/collections', headers: bearer(classic_token)
      expect(response).to have_http_status(:ok)
      post '/api/v1/mcp', params: ping, headers: bearer(classic_token)
      expect(response).to have_http_status(:ok)
    end

    it 'may not change agent permissions, which needs a browser session' do
      put "/api/v1/users/auth_token/#{agent_token.id}/agent_permissions",
          params: { agent_permissions: nil }.to_json, headers: bearer(classic_token)
      expect(response).to have_http_status(:forbidden)
      expect(agent_token.reload).to be_agent_token
    end
  end

  context 'with a browser session that also sends an agent token' do
    include_context 'api request authorization context'

    it 'authenticates by the session, unrestricted' do
      get '/api/v1/collections', headers: bearer(agent_token)
      expect(response).to have_http_status(:ok)
    end
  end
end
