# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'OAuth token endpoint' do
  include McpAgentAccessHelpers

  let(:user) { create(:person) }
  let(:client) { create_oauth_client }
  let(:code) { issue_code(user: user, client: client) }
  let(:exchange) do
    { grant_type: 'authorization_code', code: code, redirect_uri: OauthHelpers::REDIRECT_URI,
      client_id: client.client_id, code_verifier: pkce_verifier }
  end

  def token_request(params)
    post '/oauth/token', params: params
  end

  def mcp(access_token, method: 'tools/list', params: {})
    post '/api/v1/mcp', params: { jsonrpc: '2.0', id: 1, method: method, params: params }.to_json,
                        headers: { 'Content-Type' => 'application/json', 'Authorization' => "Bearer #{access_token}" }
  end

  def tokens
    token_request(exchange)
    json
  end

  def grant
    ApiToken.find_by(oauth_client: client)
  end

  context 'with agent access' do
    include_context 'with MCP agent access'

    it 'exchanges a code for an access and a refresh token' do
      token_request(exchange)
      expect(json).to include('access_token' => start_with('chemoauth_at_'), 'token_type' => 'Bearer',
                              'expires_in' => 3600, 'refresh_token' => start_with('chemoauth_rt_'), 'scope' => 'mcp')
    end

    it 'answers with Cache-Control no-store' do
      token_request(exchange)
      expect(response.headers['Cache-Control']).to eq 'no-store'
    end

    it 'accepts a JSON body' do
      post '/oauth/token', params: exchange.to_json, headers: { 'Content-Type' => 'application/json' }
      expect(json).to have_key('access_token')
    end

    it 'accepts the client_id in HTTP Basic' do
      post '/oauth/token', params: exchange.except(:client_id),
                           headers: { 'Authorization' => "Basic #{Base64.strict_encode64("#{client.client_id}:")}" }
      expect(json).to have_key('access_token')
    end

    it 'turns the grant into an agent token of the connected app' do
      token_request(exchange)
      expect(grant).to have_attributes(user: user, name: 'Test App', agent_permissions: include('access' => 'read'),
                                       expires_at: be_within(1.minute).of(30.days.from_now))
    end

    it 'stores only digests' do
      access = tokens['access_token']
      expect(OauthToken.pluck(:token_digest) - [access]).to include(ApiToken.digest_for(access))
    end

    it 'refuses a wrong code_verifier' do
      token_request(exchange.merge(code_verifier: SecureRandom.urlsafe_base64(48)))
      expect([response.status, json['error']]).to eq [400, 'invalid_grant']
    end

    it 'refuses a missing code_verifier' do
      token_request(exchange.except(:code_verifier))
      expect(json['error']).to eq 'invalid_grant'
    end

    it 'refuses another redirect_uri' do
      token_request(exchange.merge(redirect_uri: 'https://app.example/other'))
      expect(json['error']).to eq 'invalid_grant'
    end

    it 'refuses another resource' do
      token_request(exchange.merge(resource: 'https://elsewhere.example/mcp'))
      expect(json['error']).to eq 'invalid_target'
    end

    it 'refuses another client' do
      token_request(exchange.merge(client_id: create_oauth_client.client_id))
      expect(json['error']).to eq 'invalid_grant'
    end

    it 'refuses an unknown client with 401' do
      token_request(exchange.merge(client_id: 'dcr_nobody'))
      expect([response.status, json['error']]).to eq [401, 'invalid_client']
    end

    it 'refuses an expired code' do
      code
      travel(61.seconds) { token_request(exchange) }
      expect(json['error']).to eq 'invalid_grant'
    end

    it 'refuses an unknown grant_type' do
      token_request(grant_type: 'client_credentials', client_id: client.client_id)
      expect(json['error']).to eq 'unsupported_grant_type'
    end

    it 'revokes the grant when a code is used twice' do
      access = tokens['access_token']
      token_request(exchange)
      mcp(access)
      expect([json, response.status, grant.revoked_at]).to match [anything, 401, be_present]
    end

    describe 'the access token' do
      let(:access) { tokens['access_token'] }

      it 'works on the MCP endpoint' do
        mcp(access)
        expect(json.dig('result', 'tools')).to be_present
      end

      it 'is logged as the grant in the action log' do
        mcp(access, method: 'tools/call', params: { name: 'list_collections', arguments: {} })
        expect(AgentAction.order(:id).last).to have_attributes(user: user, api_token: grant)
      end

      it 'offers no write tools to a read-only grant' do
        mcp(access)
        names = json.dig('result', 'tools').pluck('name')
        expect([names.include?('list_collections'), names.include?('create_samples')]).to eq [true, false]
      end

      it 'records the last use' do
        mcp(access)
        expect(grant.reload.last_used_at).to be_within(1.minute).of(Time.current)
      end

      it 'is refused on other API routes' do
        get '/api/v1/users/current', headers: { 'Authorization' => "Bearer #{access}" }
        expect(response).to have_http_status(:unauthorized)
      end

      it 'expires after an hour' do
        access
        travel(61.minutes) { mcp(access) }
        expect(response.headers['WWW-Authenticate']).to include('error="invalid_token"')
      end

      it 'stops working when the token is revoked in the settings' do
        access
        grant.revoke!
        mcp(access)
        expect(response).to have_http_status(:unauthorized)
      end
    end

    describe 'refresh' do
      let(:issued) { tokens }
      let(:refresh) do
        { grant_type: 'refresh_token', refresh_token: issued['refresh_token'], client_id: client.client_id }
      end

      it 'issues a new pair with a rotated refresh token' do
        token_request(refresh)
        expect(json['refresh_token']).to start_with('chemoauth_rt_')
        expect(json['refresh_token']).not_to eq issued['refresh_token']
      end

      it 'keeps the same grant' do
        issued
        expect { token_request(refresh) }.not_to change(ApiToken, :count)
      end

      it 'revokes the grant when a refresh token is reused' do
        token_request(refresh)
        rotated = json
        token_request(refresh)
        error = json['error']
        mcp(rotated['access_token'])
        expect([error, response.status, grant.revoked_at]).to match ['invalid_grant', 401, be_present]
      end

      it 'refuses another client' do
        token_request(refresh.merge(client_id: create_oauth_client.client_id))
        expect([json['error'], grant.revoked_at]).to eq ['invalid_grant', nil]
      end

      it 'refuses a revoked grant' do
        issued
        grant.revoke!
        token_request(refresh)
        expect(json['error']).to eq 'invalid_grant'
      end
    end

    describe 'revocation' do
      let(:issued) { tokens }

      it 'ends the grant for a refresh token' do
        post '/oauth/revoke', params: { token: issued['refresh_token'], client_id: client.client_id }
        mcp(issued['access_token'])
        expect([response.status, grant.revoked_at]).to match [401, be_present]
      end

      it 'ends only the access token itself' do
        post '/oauth/revoke', params: { token: issued['access_token'] }
        token_request(grant_type: 'refresh_token', refresh_token: issued['refresh_token'], client_id: client.client_id)
        expect(json).to have_key('access_token')
      end

      it 'answers 200 for an unknown token' do
        post '/oauth/revoke', params: { token: 'chemoauth_rt_unknown' }
        expect(response).to have_http_status(:ok)
      end

      it 'ignores a token of another client' do
        post '/oauth/revoke', params: { token: issued['refresh_token'], client_id: 'dcr_other' }
        expect(grant.revoked_at).to be_nil
      end
    end

    describe 'the grant in the token settings' do
      before { tokens }

      it 'cannot become a classic token' do
        expect(grant.update(agent_permissions: nil)).to be false
      end

      it 'is listed as a connected app' do
        entity = Entities::ApiTokenEntity.represent(grant).as_json
        expect(entity).to include(connected_app: { name: 'Test App', client_uri: nil }, is_agent_token: true)
      end
    end
  end

  context 'without agent access' do
    it 'refuses the code exchange' do
      token_request(exchange)
      expect(json['error']).to eq 'invalid_grant'
    end

    it 'refuses MCP calls with an access token issued before' do
      matrice = create_agent_access_matrice
      user.reload
      access = tokens['access_token']
      matrice.destroy!
      mcp(access)
      expect(response).to have_http_status(:forbidden)
    end
  end
end
