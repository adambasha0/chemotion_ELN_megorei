# frozen_string_literal: true

require 'rails_helper'

describe Chemotion::McpAPI do
  let(:user) { create(:person) }
  let(:token) { user.api_tokens.create!(name: 'mcp').plain_token }
  let(:headers) { { 'Authorization' => "Bearer #{token}", 'Content-Type' => 'application/json' } }

  include_context 'with MCP agent access'

  def post_mcp(body, request_headers = headers)
    post '/api/v1/mcp', params: body.is_a?(String) ? body : body.to_json, headers: request_headers
  end

  it 'answers initialize for a bearer token' do
    post_mcp(jsonrpc: '2.0', id: 1, method: 'initialize', params: { protocolVersion: '2025-06-18' })
    expect(JSON.parse(response.body).dig('result', 'serverInfo', 'name')).to eq 'chemotion-eln'
  end

  it 'accepts a notification with 202' do
    post_mcp(jsonrpc: '2.0', method: 'notifications/initialized')
    expect(response).to have_http_status(:accepted)
  end

  it 'rejects a request without credentials' do
    post_mcp({ jsonrpc: '2.0', id: 1, method: 'ping' }, 'Content-Type' => 'application/json')
    expect(response).to have_http_status(:unauthorized)
  end

  it 'rejects a revoked token' do
    user.api_tokens.find_by(token_digest: ApiToken.digest_for(token)).revoke!
    post_mcp(jsonrpc: '2.0', id: 1, method: 'ping')
    expect(response).to have_http_status(:unauthorized)
  end

  it 'answers malformed JSON with a JSON-RPC parse error' do
    post_mcp('{not json')
    expect(JSON.parse(response.body).dig('error', 'code')).to eq Mcp::Server::PARSE_ERROR
  end

  it 'refuses GET streams' do
    get '/api/v1/mcp', headers: headers
    expect(response).to have_http_status(:method_not_allowed)
  end

  describe 'sessions' do
    let(:initialize_message) do
      { jsonrpc: '2.0', id: 1, method: 'initialize',
        params: { protocolVersion: '2025-06-18', clientInfo: { name: 'Claude Code', version: '2.1' } } }
    end
    let(:session_id) do
      post_mcp(initialize_message)
      response.headers['Mcp-Session-Id']
    end

    def call_echo(session_header)
      post_mcp({ jsonrpc: '2.0', id: 2, method: 'tools/call', params: { name: 'echo', arguments: {} } },
               headers.merge('Mcp-Session-Id' => session_header))
      AgentAction.order(:id).last
    end

    before do
      echo = Class.new(Mcp::Tool) do
        tool 'echo', description: 'Echo', input_schema: {}

        def call(_arguments)
          {}
        end
      end
      allow(Mcp::Tools).to receive(:find).with('echo').and_return(echo)
    end

    it 'returns the new session id on initialize' do
      expect(AgentSession.find(session_id)).to have_attributes(
        user: user, client_name: 'Claude Code', client_version: '2.1', protocol_version: '2025-06-18',
        api_token: ApiToken.authenticate(token)
      )
    end

    it 'records later calls in the session named by the header' do
      expect(call_echo(session_id).agent_session_id).to eq session_id
    end

    it 'touches the session' do
      session = AgentSession.find(session_id)
      session.update!(last_seen_at: 1.day.ago)
      call_echo(session_id)
      expect(session.reload.last_seen_at).to be > 1.minute.ago
    end

    it "ignores another user's session" do
      foreign = AgentSession.create!(user: create(:person))
      expect(call_echo(foreign.id)).to have_attributes(user: user, agent_session_id: nil)
    end

    context "when a browser session carries another user's token" do
      let(:foreign_token) { create(:person).api_tokens.create!(name: 'other').plain_token }
      let(:session_headers) { { 'Authorization' => "Bearer #{foreign_token}", 'Content-Type' => 'application/json' } }

      before do
        allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(user) # rubocop:disable RSpec/AnyInstance
      end

      it 'does not attach the token to the session' do
        post_mcp(initialize_message, session_headers)
        expect(AgentSession.find(response.headers['Mcp-Session-Id'])).to have_attributes(user: user, api_token: nil)
      end

      it 'does not attach the token to the action' do
        post_mcp({ jsonrpc: '2.0', id: 2, method: 'tools/call', params: { name: 'echo', arguments: {} } },
                 session_headers)
        expect(AgentAction.order(:id).last).to have_attributes(user: user, api_token: nil)
      end
    end

    it 'ignores a malformed session id' do
      expect(call_echo('not-a-uuid').agent_session_id).to be_nil
    end

    it 'sends no session header on other requests' do
      post_mcp({ jsonrpc: '2.0', id: 1, method: 'ping' })
      expect(response.headers).not_to have_key('Mcp-Session-Id')
    end
  end

  describe 'a read-only agent token' do
    let(:agent_token) do
      user.api_tokens.create!(name: 'agent', agent_permissions: { access: 'read', collections: { mode: 'all' } })
    end
    let(:token) { agent_token.plain_token }

    before do
      write_tool = Class.new(Mcp::Tool) do
        tool 'write_it', description: 'Write', read_only: false, input_schema: {}

        def call(_arguments)
          {}
        end
      end
      allow(Mcp::Tools).to receive(:find).with('write_it').and_return(write_tool)
    end

    it 'records a refused write call as a failed action of the token' do
      post_mcp(jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name: 'write_it', arguments: {} })
      expect(AgentAction.order(:id).last).to have_attributes(
        status: 'failed', api_token: agent_token, error: include('does not allow'),
      )
    end
  end

  describe 'change history' do
    let(:sample) { create(:sample, creator: user) }
    let(:rename_tool) do
      Class.new(Mcp::Tool) do
        tool 'rename', description: 'Rename', read_only: false,
                       input_schema: { properties: { id: { type: 'integer' } } }

        def call(arguments)
          Sample.find(arguments['id']).update!(name: 'renamed by agent')
          {}
        end
      end
    end

    before { allow(Mcp::Tools).to receive(:find).with('rename').and_return(rename_tool) }

    it 'records the user as responsible and mcp as the source' do
      post_mcp(jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name: 'rename', arguments: { id: sample.id } })
      meta = Sample.with_log_data.find(sample.id).log_data.current_version.data['m']
      expect(meta).to include('_r' => user.id, 'source' => 'mcp', 'agent_action_id' => AgentAction.last.id)
    end

    it 'shows the agent and its action in the versions API' do
      session = AgentSession.create!(user: user, client_name: 'Claude Code')
      message = { jsonrpc: '2.0', id: 1, method: 'tools/call',
                  params: { name: 'rename', arguments: { id: sample.id } } }
      post_mcp(message, headers.merge('Mcp-Session-Id' => session.id))
      get "/api/v1/versions/samples/#{sample.id}", headers: headers
      expect(JSON.parse(response.body)['versions'].first).to include(
        'source' => 'mcp', 'agent_action_id' => AgentAction.last.id, 'client' => 'Claude Code',
      )
    end
  end
end
