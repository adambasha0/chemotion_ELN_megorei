# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Permissions do
  let(:user) { create(:person) }
  let(:owner) { create(:person) }
  let(:project) { create(:collection, user: user, label: 'Project') }
  let(:subproject) { create(:collection, user: user, label: 'Subproject', parent: project) }
  let(:other) { create(:collection, user: user, label: 'Other') }
  let(:shared) { create(:collection, user: owner, label: 'Shared') }
  let(:config) { { 'access' => 'write', 'collections' => { 'mode' => 'all' } } }
  let(:token) { user.api_tokens.create!(name: 'agent', agent_permissions: config) }
  let(:permissions) { described_class.for_token(token) }

  before do
    create(:collection_share, collection: shared, shared_with: user)
  end

  def selected(items, **options)
    { 'access' => 'write', 'collections' => { 'mode' => 'selected', 'items' => items } }.merge(options)
  end

  def tool_class(read_only:)
    Class.new(Mcp::Tool) { tool 'probe', description: 'probe', input_schema: {}, read_only: read_only }
  end

  def all_collection
    Collection.get_all_collection_for_user(user.id)
  end

  def sample_in(collection)
    create(:sample, creator: collection.user, collections: [collection])
  end

  describe 'a classic token' do
    let(:token) { user.api_tokens.create!(name: 'classic') }

    it 'is unrestricted' do
      expect(permissions).not_to be_restricted
      expect(permissions.tool_allowed?(tool_class(read_only: false))).to be true
      expect(permissions.collection_writable?(other)).to be true
    end

    it 'passes every collection id through' do
      expect(permissions.readable_collection_ids([1, 2])).to eq [1, 2]
    end
  end

  describe 'without a token' do
    it 'is unrestricted' do
      expect(described_class.for_token(nil)).not_to be_restricted
    end
  end

  describe 'read access' do
    let(:config) { { 'access' => 'read', 'collections' => { 'mode' => 'all' }, 'can_create_collections' => true } }

    it 'offers only read-only tools' do
      expect(permissions.tool_allowed?(tool_class(read_only: true))).to be true
      expect(permissions.tool_allowed?(tool_class(read_only: false))).to be false
    end

    it 'allows no writes and no new collections' do
      expect(permissions.write_allowed?).to be false
      expect(permissions.create_collections_allowed?).to be false
      expect(permissions.collection_writable?(project)).to be false
    end

    it 'reads elements but does not write them' do
      sample = sample_in(project)
      expect(permissions.element_readable?(sample)).to be true
      expect(permissions.element_writable?(sample)).to be false
    end

    it 'caps a selected write item at read' do
      config.replace(selected([{ 'id' => project.id, 'access' => 'write' }], 'access' => 'read'))
      expect(permissions.collection_readable?(project)).to be true
      expect(permissions.collection_writable?(project)).to be false
    end
  end

  describe '#approval_for' do
    let(:create_samples) { Mcp::Tools::Write::CreateSamples }
    let(:config) do
      { 'access' => 'write', 'collections' => { 'mode' => 'all' }, 'write_mode' => 'propose',
        'approval' => { 'tools' => { 'create_samples' => 'auto', 'update_sample' => 'off' } } }
    end

    it 'follows the per-tool choice' do
      expect(permissions.approval_for(create_samples)).to eq :auto
      expect(permissions.approval_for(Mcp::Tools::Write::UpdateSample)).to eq :off
    end

    it 'falls back to write_mode for a write tool without a choice' do
      expect(permissions.approval_for(Mcp::Tools::Write::CreateReaction)).to eq :ask
      direct = described_class.new(config.merge('write_mode' => 'direct'))
      expect(direct.approval_for(Mcp::Tools::Write::CreateReaction)).to eq :auto
    end

    it 'proposes only the tools set to ask' do
      config['approval']['tools']['create_samples'] = 'ask'
      expect(permissions.proposes?(create_samples)).to be true
      expect(permissions.proposes?(tool_class(read_only: false))).to be true
      expect(permissions.proposes?(Mcp::Tools::Write::UpdateSample)).to be false
    end

    it 'neither offers nor allows a tool set to off' do
      expect(permissions.tool_allowed?(Mcp::Tools::Write::UpdateSample)).to be false
      expect(permissions.tool_allowed?(create_samples)).to be true
    end

    it 'runs read tools directly whatever the map says' do
      expect(permissions.approval_for(tool_class(read_only: true))).to eq :auto
    end

    it 'keeps every write tool off for a read-only token' do
      expect(described_class.new(config.merge('access' => 'read')).approval_for(create_samples)).to eq :off
    end

    it 'runs everything directly for a classic token' do
      expect(described_class.unrestricted.approval_for(Mcp::Tools::Write::UpdateSample)).to eq :auto
    end
  end

  describe 'mode all' do
    it 'reads and writes own and shared collections, including All' do
      expect(permissions.collection_writable?(project)).to be true
      expect(permissions.collection_writable?(shared)).to be true
      expect(permissions.collection_readable?(all_collection)).to be true
    end

    it 'filters ids to the reachable collections' do
      foreign = create(:collection, user: owner)
      expect(permissions.readable_collection_ids([project.id, shared.id, foreign.id]))
        .to contain_exactly(project.id, shared.id)
    end

    context 'without shared collections' do
      let(:config) { { 'access' => 'write', 'collections' => { 'mode' => 'all' }, 'include_shared' => false } }

      it 'keeps to the collections the user owns' do
        expect(permissions.collection_readable?(project)).to be true
        expect(permissions.collection_readable?(shared)).to be false
        expect(permissions.element_readable?(sample_in(shared))).to be false
      end
    end
  end

  describe 'mode selected' do
    let(:config) { selected([{ 'id' => project.id, 'access' => 'write' }, { 'id' => other.id, 'access' => 'read' }]) }

    it 'grants the listed collections at their own access' do
      expect(permissions.collection_writable?(project)).to be true
      expect(permissions.collection_readable?(other)).to be true
      expect(permissions.collection_writable?(other)).to be false
    end

    it 'hides unlisted collections' do
      expect(permissions.collection_readable?(shared)).to be false
      expect(permissions.collection_readable?(all_collection)).to be false
      expect(permissions.readable_collection_ids([project.id, shared.id, all_collection.id])).to eq [project.id]
    end

    it 'includes subcollections with the parent access' do
      expect(permissions.collection_writable?(subproject)).to be true
    end

    it 'lets a listed subcollection narrow its parent access' do
      config['collections']['items'] << { 'id' => subproject.id, 'access' => 'read' }
      expect(permissions.collection_readable?(subproject)).to be true
      expect(permissions.collection_writable?(subproject)).to be false
    end

    context 'without subcollections' do
      let(:config) { selected([{ 'id' => project.id, 'access' => 'write' }], 'include_subcollections' => false) }

      it 'grants only the listed collection' do
        expect(permissions.collection_readable?(project)).to be true
        expect(permissions.collection_readable?(subproject)).to be false
      end
    end

    context 'with a shared collection' do
      let(:config) { selected([{ 'id' => shared.id, 'access' => 'write' }]) }

      it 'grants it while shared collections are included' do
        expect(permissions.collection_writable?(shared)).to be true
      end

      it 'refuses it once shared collections are excluded' do
        config['include_shared'] = false
        expect(permissions.collection_readable?(shared)).to be false
      end
    end

    it 'reads an element in a listed collection and writes it only in a writable one' do
      in_other = sample_in(other)
      in_subproject = sample_in(subproject)
      expect(permissions.element_readable?(in_other)).to be true
      expect(permissions.element_writable?(in_other)).to be false
      expect(permissions.element_writable?(in_subproject)).to be true
    end

    it 'refuses an element outside the listed collections' do
      outside = sample_in(create(:collection, user: user))
      expect(permissions.element_readable?(outside)).to be false
      expect(permissions.element_writable?(outside)).to be false
    end

    it 'writes an element that is in at least one writable collection' do
      both = create(:sample, creator: user, collections: [other, project])
      expect(permissions.element_writable?(both)).to be true
    end

    it 'resolves the allowed collections once per instance' do
      sample = sample_in(project)
      permissions.collection_readable?(project)
      allow(Collection).to receive(:accessible_for).and_call_original
      permissions.collection_readable?(other)
      permissions.element_readable?(sample)
      expect(Collection).not_to have_received(:accessible_for)
    end
  end

  describe '#collection_created!' do
    let(:config) { selected([{ 'id' => project.id, 'access' => 'read' }], 'can_create_collections' => true) }
    let(:created) { create(:collection, user: user, label: 'Made by agent') }

    it 'adds the collection to the token items with write access' do
      permissions.collection_created!(created)
      expect(token.reload.agent_permissions.dig('collections', 'items'))
        .to include('id' => created.id, 'access' => 'write')
    end

    it 'makes the collection writable at once' do
      permissions.collection_readable?(project)
      permissions.collection_created!(created)
      expect(permissions.collection_writable?(created)).to be true
    end

    it 'keeps an edit made to the token meanwhile' do
      ApiToken.find(token.id).update!(agent_permissions: config.merge('include_shared' => false))
      permissions.collection_created!(created)
      expect(token.reload.agent_permissions).to include('include_shared' => false)
    end

    it 'does nothing when the agent may not create collections' do
      config['can_create_collections'] = false
      permissions.collection_created!(created)
      expect(ApiToken.agent_collection_ids(token.reload.agent_permissions)).to eq [project.id]
    end

    context 'with mode all' do
      let(:config) { { 'access' => 'write', 'collections' => { 'mode' => 'all' }, 'can_create_collections' => true } }

      it 'leaves the token config alone' do
        permissions.collection_readable?(project)
        expect { permissions.collection_created!(created) }.not_to(change { token.reload.agent_permissions })
        expect(permissions.collection_writable?(created)).to be true
      end
    end
  end

  describe '#readable_actions' do
    let!(:own) { AgentAction.create!(user: user, api_token: token, tool_name: 'get_sample') }

    before do
      other_token = user.api_tokens.create!(name: 'other agent', agent_permissions: config)
      AgentAction.create!(user: user, api_token: other_token, tool_name: 'get_sample')
      AgentAction.create!(user: user, tool_name: 'get_sample')
      AgentAction.create!(user: owner, tool_name: 'get_sample')
    end

    it 'gives an agent token only its own calls' do
      expect(permissions.readable_actions(user)).to contain_exactly(own)
    end

    it 'gives unrestricted access all calls of the user' do
      expect(described_class.unrestricted.readable_actions(user).count).to eq 3
    end

    it 'continues the calls of the tokens a token replaced' do
      replacement = token.replace!
      expect(described_class.for_token(replacement).readable_actions(user)).to contain_exactly(own)
    end

    context 'with a connected app' do
      let(:token) { grant(user, app('App')) }

      def app(name)
        OauthClient.find_or_create_by!(client_id: "dcr_#{name.parameterize}") do |client|
          client.assign_attributes(registration_type: 'dcr', client_name: name, application_type: 'web',
                                   redirect_uris: ['https://app.example/callback'])
        end
      end

      def grant(grantee, client)
        grantee.api_tokens.create!(name: client.client_name, oauth_client: client, agent_permissions: config)
      end

      it 'counts every grant of the app as one agent, revoked grants included' do
        earlier = grant(user, app('App'))
        earlier_call = AgentAction.create!(user: user, api_token: earlier, tool_name: 'get_sample')
        earlier.revoke!
        AgentAction.create!(user: owner, api_token: grant(owner, app('App')), tool_name: 'get_sample')
        AgentAction.create!(user: user, api_token: grant(user, app('Other')), tool_name: 'get_sample')

        expect(permissions.readable_actions(user)).to contain_exactly(own, earlier_call)
      end
    end
  end
end
