# frozen_string_literal: true

require 'rails_helper'

describe Chemotion::McpAPI do
  include McpAgentAccessHelpers

  let(:user) { create(:person) }
  let(:classic_token) { user.api_tokens.create!(name: 'classic') }
  let(:agent_token) do
    user.api_tokens.create!(name: 'agent', agent_permissions: { access: 'read', collections: { mode: 'all' } })
  end
  let(:list_collections) do
    { jsonrpc: '2.0', id: 7, method: 'tools/call', params: { name: 'list_collections', arguments: {} } }
  end
  let(:json) { JSON.parse(response.body) }

  def post_mcp(token, body = list_collections)
    headers = { 'Content-Type' => 'application/json' }
    headers['Authorization'] = "Bearer #{token.plain_token}" if token
    post '/api/v1/mcp', params: body.to_json, headers: headers
  end

  context 'when agent access is disabled' do
    before { create_agent_access_matrice(enabled: false) }

    it 'refuses a classic token with a JSON-RPC error and HTTP 403' do
      post_mcp(classic_token)
      expect(response).to have_http_status(:forbidden)
      expect(json).to include(
        'jsonrpc' => '2.0', 'id' => nil,
        'error' => { 'code' => Mcp::AgentAccess::ERROR_CODE, 'message' => Mcp::AgentAccess::DENIED_MESSAGE }
      )
    end

    it 'refuses an agent token' do
      post_mcp(agent_token)
      expect(response).to have_http_status(:forbidden)
    end

    it 'refuses initialize, so no session starts' do
      expect { post_mcp(classic_token, jsonrpc: '2.0', id: 1, method: 'initialize', params: {}) }
        .not_to change(AgentSession, :count)
      expect(response.headers).not_to have_key('Mcp-Session-Id')
    end

    it 'runs no tool and records no action' do
      expect { post_mcp(classic_token) }.not_to change(AgentAction, :count)
    end

    context 'with a browser session' do
      include_context 'api request authorization context'

      it 'refuses the MCP endpoint' do
        post_mcp(nil)
        expect(response).to have_http_status(:forbidden)
      end

      it 'keeps the action log and its export available' do
        get '/api/v1/agent_actions'
        expect(response).to have_http_status(:ok)
        get '/api/v1/agent_actions/export'
        expect(response).to have_http_status(:ok)
      end
    end
  end

  it 'refuses when the matrice does not exist' do
    post_mcp(classic_token)
    expect(response).to have_http_status(:forbidden)
  end

  it 'answers a user the administrator included' do
    create_agent_access_matrice(enabled: false, include_ids: [user.id])
    post_mcp(classic_token)
    expect(json.dig('result', 'isError')).to be false
  end

  it 'answers a member of an included group' do
    group = create(:group, users: [user])
    create_agent_access_matrice(enabled: false, include_ids: [group.id])
    post_mcp(classic_token)
    expect(response).to have_http_status(:ok)
  end

  it 'refuses a user excluded from the enabled feature' do
    create_agent_access_matrice(exclude_ids: [user.id])
    post_mcp(agent_token)
    expect(response).to have_http_status(:forbidden)
  end
end
