# frozen_string_literal: true

require 'rails_helper'

describe Chemotion::UserAPI do
  include_context 'api request authorization context'

  describe 'GET /api/v1/users/name' do
    let(:query_param) { "name=#{name_param}&type=Group,Person" }

    before do
      create(:person, first_name: 'Jane', last_name: 'Doe')
      create(:person, first_name: 'Jill', last_name: 'Notfound')
      create(:group, first_name: 'Doe', last_name: 'Group Test')

      get "/api/v1/users/name.json?#{query_param}"
    end

    context 'when name is given' do
      let(:name_param) { 'Doe' }

      it 'returns 3 matched user and group names' do
        expect(JSON.parse(response.body)['users'].length).to eq(3)
      end

      it 'returns data from 2 people and 1 group' do
        expect(
          JSON.parse(response.body)['users'].pluck('type'),
        ).to contain_exactly('Person', 'Person', 'Group')
      end
    end

    context 'when name is missing' do
      let(:query_param) { '' }

      it 'returns an empty array' do
        expect(JSON.parse(response.body)['error']).to eq('name is missing')
      end
    end

    context 'when name is empty' do
      let(:name_param) { '' }

      it 'returns an empty array' do
        expect(JSON.parse(response.body)['users'].length).to eq(0)
      end
    end
  end

  describe 'GET /api/v1/users/current' do
    context 'when authorization runs via session' do
      let(:expected_response) do
        Entities::UserEntity.represent(user, root: :user, with_tokens: true).to_json
      end

      before do
        get '/api/v1/users/current'
      end

      it 'returns current user' do
        expect(response.body).to eq(expected_response)
      end
    end

    context 'when authorization runs via jwt' do
      include_context 'api request jwt context'

      let(:expected_response) do
        Entities::UserEntity.represent(jwt_user.reload, root: :user, with_tokens: true).to_json
      end

      before do
        get '/api/v1/users/current', headers: jwt_request_header
      end

      it 'returns current user' do
        expect(response.body).to eq(expected_response)
      end

      context 'when token is invalid' do
        let(:jwt_token) { 42 }

        it 'returns 401 unauthorized status code' do
          expect(response).to have_http_status :unauthorized
        end
      end
    end
  end

  describe 'GET /api/v1/users/list_editors' do
    before do
      create(:matrice, name: 'ketcherEditor', enabled: true)
      create(:matrice, name: 'marvinjsEditor', enabled: false)
      user.reload
      get '/api/v1/users/list_editors'
    end

    it 'returns only the editors enabled for the current user' do
      expect(parsed_json_response['matrices'].pluck('name')).to eq(['ketcherEditor'])
    end
  end

  describe 'GET /api/v1/users/omniauth_providers' do
    before do
      get '/api/v1/users/omniauth_providers'
    end

    it 'returns the omniauth providers configured for the app' do
      expect(parsed_json_response['providers']).to eq(Devise.omniauth_configs.keys.map(&:to_s))
    end

    # Regression: this used to serialize the whole current_user object, leaking
    # encrypted_otp_secret/otp_secret/otp_backup_codes to any authenticated user.
    it "returns only the current user's linked providers" do
      expect(parsed_json_response['current_user']).to eq('providers' => nil)
    end

    context 'when the user has linked providers' do
      let(:user) { create(:person, providers: { 'github' => { 'uid' => '123' } }) }

      it "returns the user's linked providers" do
        expect(parsed_json_response['current_user']['providers']).to eq('github' => { 'uid' => '123' })
      end
    end
  end

  describe 'PUT /api/v1/users/update_counter' do
    before do
      put '/api/v1/users/update_counter', params: { type: 'samples', counter: 5 }, as: :json
    end

    it 'updates the given counter and preserves the others' do
      expect(parsed_json_response['counters']).to eq('samples' => '5', 'reactions' => '0', 'wellplates' => '0')
    end
  end

  describe 'GET /api/v1/users/scifinder' do
    context 'when no credential exists for the current user' do
      before { get '/api/v1/users/scifinder' }

      it 'returns an empty credential' do
        expect(parsed_json_response).to eq(
          'id' => nil, 'access_token' => nil, 'refresh_token' => nil, 'expires_at' => nil, 'updated_at' => nil,
        )
      end
    end

    context 'when a credential exists for the current user' do
      let!(:credential) do
        ScifinderNCredential.create!(
          created_by: user.id, access_token: 'tok', refresh_token: 'ref', expires_at: 1.day.from_now,
        )
      end

      before { get '/api/v1/users/scifinder' }

      it "returns the current user's credential" do
        expect(parsed_json_response['id']).to eq(credential.id)
        expect(parsed_json_response['access_token']).to eq('tok')
      end
    end
  end

  describe 'DELETE /api/v1/users/sign_out' do
    it 'returns 204' do
      delete '/api/v1/users/sign_out'
      expect(response).to have_http_status(:no_content)
    end
  end

  describe 'AI agent tokens' do
    let(:collection) { create(:collection, user: user, label: 'Agent project') }
    let(:agent_permissions) do
      { access: 'read', collections: { mode: 'selected', items: [{ id: collection.id, access: 'read' }] } }
    end
    let(:json) { { 'Content-Type' => 'application/json' } }

    describe 'POST /api/v1/users/auth_token' do
      before do
        allow(user).to receive_messages(otp_required_for_login: true, validate_and_consume_otp!: true)
      end

      it 'still creates a classic token without agent_permissions' do
        post '/api/v1/users/auth_token', params: { name: 'script', otp_attempt: '123456' }.to_json, headers: json
        expect(response).to have_http_status(:created)
        expect(ApiToken.find_by(user: user)).not_to be_agent_token
        expect(JSON.parse(response.body)['token']).to start_with('chemtoken_')
      end

      it 'creates an agent token' do
        post '/api/v1/users/auth_token',
             params: { name: 'Claude', otp_attempt: '123456', agent_permissions: agent_permissions }.to_json,
             headers: json
        expect(response).to have_http_status(:created)
        expect(ApiToken.find_by(user: user).agent_permissions).to include('access' => 'read')
      end

      it 'refuses invalid agent_permissions before consuming the one-time password' do
        post '/api/v1/users/auth_token',
             params: { otp_attempt: '123456', agent_permissions: { access: 'all' } }.to_json, headers: json
        expect(response).to have_http_status(:bad_request)
        expect(user).not_to have_received(:validate_and_consume_otp!)
        expect(ApiToken.where(user: user)).to be_empty
      end
    end

    describe 'PUT /api/v1/users/auth_token/:id/agent_permissions' do
      let(:token) { user.api_tokens.create!(name: 'Claude') }

      def put_permissions(value, id: token.id)
        put "/api/v1/users/auth_token/#{id}/agent_permissions",
            params: { agent_permissions: value }.to_json, headers: json
      end

      it 'turns a token into an agent token and returns it with the collection labels' do
        put_permissions(agent_permissions)
        body = JSON.parse(response.body)['token']
        expect(body).to include('id' => token.id, 'is_agent_token' => true)
        expect(body['agent_collections'])
          .to eq [{ 'id' => collection.id, 'label' => 'Agent project', 'access' => 'read' }]
        expect(token.reload.agent_permissions.dig('collections', 'mode')).to eq 'selected'
      end

      it 'turns an agent token back into a classic token with null' do
        token.update!(agent_permissions: agent_permissions)
        put_permissions(nil)
        expect(response).to have_http_status(:ok)
        expect(token.reload).not_to be_agent_token
      end

      it 'refuses invalid permissions' do
        put_permissions(access: 'read', collections: { mode: 'selected', items: [{ id: create(:collection).id }] })
        expect(response).to have_http_status(:bad_request)
        expect(token.reload).not_to be_agent_token
      end

      it "does not find another user's token" do
        put_permissions(agent_permissions, id: create(:person).api_tokens.create!(name: 'x').id)
        expect(response).to have_http_status(:not_found)
      end

      it 'refuses a revoked token' do
        token.revoke!
        put_permissions(agent_permissions)
        expect(response).to have_http_status(:conflict)
      end
    end

    describe 'POST /api/v1/users/auth_token/:id/replace' do
      let(:token) do
        user.api_tokens.create!(name: 'Claude', expires_at: 9.days.from_now, agent_permissions: agent_permissions)
      end

      before do
        allow(user).to receive_messages(otp_required_for_login: true, validate_and_consume_otp!: true)
      end

      def replace(id = token.id)
        post "/api/v1/users/auth_token/#{id}/replace", params: { otp_attempt: '123456' }.to_json, headers: json
      end

      it 'answers a new secret once, for a token like the old one, and revokes the old one' do
        replace
        body = JSON.parse(response.body)
        replacement = ApiToken.find(body['id'])
        expect([response.status, body['token'], replacement.replaces_token, token.reload.revoked_at])
          .to match [201, start_with('chemtoken_'), token, be_present]
        expect(replacement.attributes.slice('name', 'expires_at', 'agent_permissions'))
          .to eq token.attributes.slice('name', 'expires_at', 'agent_permissions')
      end

      it 'asks for the one-time password' do
        allow(user).to receive(:validate_and_consume_otp!).and_return(false)
        replace
        expect([response.status, JSON.parse(response.body)['otp_required'], token.reload.revoked_at])
          .to eq [422, true, nil]
      end

      it 'refuses revoked, classic and connected-app tokens, and does not find those of others' do
        app = OauthClient.create!(client_id: 'dcr_replace', registration_type: 'dcr', client_name: 'App',
                                  application_type: 'web', redirect_uris: ['https://app.example/callback'])
        revoked = user.api_tokens.create!(name: 'old', agent_permissions: agent_permissions).tap(&:revoke!)
        classic = user.api_tokens.create!(name: 'script')
        grant = user.api_tokens.create!(name: 'App', oauth_client: app, agent_permissions: agent_permissions)
        everything = { access: 'read', collections: { mode: 'all' } }
        foreign = create(:person).api_tokens.create!(name: 'x', agent_permissions: everything)
        statuses = [revoked, classic, grant, foreign].map { |other| replace(other.id) && response.status }
        expect(statuses).to eq [409, 409, 409, 404]
        expect(user).not_to have_received(:validate_and_consume_otp!)
      end
    end

    describe 'GET /api/v1/users/auth_token/agent_tools' do
      it 'lists every write tool with its title, summary and recommended approval' do
        get '/api/v1/users/auth_token/agent_tools'
        tools = JSON.parse(response.body)['tools'].index_by { |tool| tool['name'] }
        expect(tools.keys).to match_array(Mcp::ApprovalPolicy.write_tool_names)
        expect(tools['create_samples']).to include('title' => 'Create samples', 'recommended' => 'auto',
                                                   'description' => start_with('Create 1 to'))
        expect(tools['update_sample']).to include('recommended' => 'ask')
      end

      it 'recommends ask for a write tool it does not know' do
        new_tool = Class.new(Mcp::Tool) do
          tool 'brand_new', description: 'New. More.', input_schema: {}, read_only: false
        end
        allow(Mcp::Tools).to receive(:all).and_return([new_tool])
        get '/api/v1/users/auth_token/agent_tools'
        expect(JSON.parse(response.body)['tools'])
          .to eq [{ 'name' => 'brand_new', 'title' => 'Brand new', 'description' => 'New.', 'recommended' => 'ask' }]
      end
    end

    describe 'GET /api/v1/users/current' do
      it 'lists each token with its agent permissions' do
        user.api_tokens.create!(name: 'classic')
        user.api_tokens.create!(name: 'agent', agent_permissions: agent_permissions)
        get '/api/v1/users/current'
        tokens = JSON.parse(response.body).dig('user', 'tokens').index_by { |t| t['name'] }
        expect(tokens['classic']).to include('is_agent_token' => false, 'agent_permissions' => nil)
        expect(tokens['agent']).to include('is_agent_token' => true)
        expect(tokens['agent']['agent_collections'].first).to include('label' => 'Agent project')
      end
    end
  end

  describe 'GET /api/v1/users/devices' do
    # named against creation order, so the sort is not satisfied by id order
    let(:own_device) { create(:device, :novnc_settings, name: 'Zeta NMR', novnc_password: 'vnc-password') }
    let(:group_device) { create(:device, :novnc_settings, name: 'Alpha IR') }
    let!(:unrelated_device) { create(:device).tap { |device| device.people << create(:person) } }
    let!(:group) { create(:group, admins: [user], users: [user]) }

    before do
      own_device.people << user
      group_device.groups << group
      get '/api/v1/users/devices'
    end

    it "returns the user's own devices and their groups' devices" do
      ids = parsed_json_response['currentDevices'].pluck('id')
      expect(ids).to include(own_device.id, group_device.id)
      expect(ids).not_to include(unrelated_device.id)
    end

    it 'lists each device with its id, name and abbreviation', :aggregate_failures do
      devices = parsed_json_response['currentDevices']
      expect(devices.size).to eq(2)
      expect(devices.map(&:keys)).to all(contain_exactly('id', 'name', 'name_abbreviation'))
    end

    context 'when a device is linked to the user directly and through a group' do
      before do
        group_device.people << user
        get '/api/v1/users/devices'
      end

      it 'lists it once, with the devices sorted by name' do
        names = parsed_json_response['currentDevices'].pluck('name')
        expect(names).to eq(['Alpha IR', 'Zeta NMR'])
      end
    end
  end

  describe 'GET /api/v1/devices/{device_id}/metadata' do
    let(:device) { create(:device) }
    let!(:device_metadata) { create(:device_metadata, device: device) }

    context 'when the device belongs to the current user' do
      before do
        device.people << user
        get "/api/v1/devices/#{device.id}/metadata"
      end

      it 'returns the device metadata' do
        expect(response).to have_http_status(:ok)
        expect(parsed_json_response['device_metadata']['id']).to eq(device_metadata.id)
      end
    end

    context 'when the device belongs to one of the current user\'s groups' do
      let!(:group) { create(:group, admins: [user], users: [user]) }

      before do
        device.groups << group
        get "/api/v1/devices/#{device.id}/metadata"
      end

      it 'returns the device metadata' do
        expect(response).to have_http_status(:ok)
      end
    end

    context 'when the current user has no relation to the device' do
      before { get "/api/v1/devices/#{device.id}/metadata" }

      it 'returns 404' do
        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe 'GET /api/v1/devices/novnc' do
    let(:novnc_device) { create(:device, :novnc_settings) }
    let(:unrelated_novnc_device) { create(:device, :novnc_settings) }
    let(:device_without_target) { create(:device) }

    before do
      novnc_device.people << user
      device_without_target.people << user
      unrelated_novnc_device
      get '/api/v1/devices/novnc'
    end

    it 'returns only accessible devices that have a novnc target' do
      ids = parsed_json_response['devices'].pluck('id')
      expect(ids).to contain_exactly(novnc_device.id)
    end
  end

  describe 'GET /api/v1/devices/current_connection' do
    let(:device) { create(:device) }
    let(:store) { ActiveSupport::Cache::MemoryStore.new }
    let(:other_user) { create(:person) }

    before do
      stub_const('NOVNC_CONNECTIONS', store)
      # The endpoint caches its device-access check; keep it from leaking across examples and runs.
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    end

    def poll(id: device.id, status: 'true')
      get '/api/v1/devices/current_connection', params: { id: id, status: status }
    end

    context 'when the device belongs to the current user' do
      before { device.people << user }

      it 'returns 200 and reports the user as watching' do
        poll
        expect(response).to have_http_status(:ok)
        expect(parsed_json_response['result']).to eq(["#{user.id},1"])
      end

      it 'reports the user as using when the display is focused' do
        poll(status: 'false')
        expect(parsed_json_response['result']).to eq(["#{user.id},0"])
      end

      it 'updates the entry of a user who polls again' do
        poll
        poll(status: 'false')
        expect(parsed_json_response['result']).to eq(["#{user.id},0"])
      end

      it 'lists the other viewers of the device' do
        store.write("device/#{device.id}", { other_user.id => [0, Time.current.to_i] })
        poll
        expect(parsed_json_response['result']).to contain_exactly("#{other_user.id},0", "#{user.id},1")
      end

      it 'drops viewers that stopped polling' do
        store.write("device/#{device.id}", { other_user.id => [0, Time.current.to_i] })
        travel(NOVNC_CONNECTION_TTL + 1.second) do
          poll
        end
        expect(parsed_json_response['result']).to eq(["#{user.id},1"])
      end

      it 'replaces a malformed entry with the current viewer' do
        store.write("device/#{device.id}", { other_user.id => [0, nil], 0 => 'x' })
        poll
        expect(response).to have_http_status(:ok)
        expect(parsed_json_response['result']).to eq(["#{user.id},1"])
      end

      it 'answers an empty result when the store cannot be written' do
        allow(store).to receive(:write).and_raise(Errno::ENOSPC)
        poll
        expect(response).to have_http_status(:ok)
        expect(parsed_json_response['result']).to eq([])
      end

      it 'returns 400 for an id with text after the number' do
        poll(id: "#{device.id}abc")
        expect(response).to have_http_status(:bad_request)
        expect(store.read("device/#{device.id}")).to be_nil
      end

      it 'returns 400 for a non-numeric id' do
        poll(id: 'abc')
        expect(response).to have_http_status(:bad_request)
      end
    end

    context 'when the current user has no relation to the device' do
      before do
        get '/api/v1/devices/current_connection', params: { id: device.id, status: 'true' }
      end

      it 'returns 404 and leaves the store untouched' do
        expect(response).to have_http_status(:not_found)
        expect(store.read("device/#{device.id}")).to be_nil
      end
    end
  end
end
