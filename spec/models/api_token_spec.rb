# frozen_string_literal: true

# == Schema Information
#
# Table name: api_tokens
#
#  id                :bigint           not null, primary key
#  agent_permissions :jsonb
#  expires_at        :datetime
#  name              :string
#  revoked_at        :datetime
#  token_digest      :string           not null
#  created_at        :datetime         not null
#  updated_at        :datetime         not null
#  user_id           :bigint           not null
#
# Indexes
#
#  index_api_tokens_on_token_digest  (token_digest) UNIQUE
#  index_api_tokens_on_user_id       (user_id)
#
# Foreign Keys
#
#  fk_rails_...  (user_id => users.id)
#
require 'rails_helper'

RSpec.describe ApiToken, type: :model do
  let(:user) { create(:user) }

  describe 'token generation on create' do
    let(:api_token) { user.api_tokens.create!(name: 'CI') }

    it 'returns the one-time plaintext with the chemtoken_ prefix' do
      expect(api_token.plain_token).to match(/\Achemtoken_[0-9a-f]{64}\z/)
    end

    it 'persists only the SHA-256 digest of the plaintext' do
      expect(api_token.token_digest).to eq(Digest::SHA256.hexdigest(api_token.plain_token))
    end

    it 'never persists the plaintext (a fresh load has no plain_token)' do
      expect(described_class.find(api_token.id).plain_token).to be_nil
    end
  end

  describe '.authenticate' do
    let!(:api_token) { user.api_tokens.create!(name: 'CI') }
    let(:raw) { api_token.plain_token }

    it 'returns the token for a valid raw secret' do
      expect(described_class.authenticate(raw)).to eq(api_token)
    end

    it 'returns nil for an unknown token' do
      expect(described_class.authenticate('chemtoken_deadbeef')).to be_nil
    end

    it 'returns nil for a blank or nil token' do
      expect(described_class.authenticate('')).to be_nil
      expect(described_class.authenticate(nil)).to be_nil
    end

    it 'returns nil once the token is revoked' do
      api_token.revoke!
      expect(described_class.authenticate(raw)).to be_nil
    end

    it 'returns nil once the token is expired' do
      api_token.update!(expires_at: 1.minute.ago)
      expect(described_class.authenticate(raw)).to be_nil
    end

    it 'resolves the correct token when several exist' do
      other = user.api_tokens.create!(name: 'other')
      expect(described_class.authenticate(other.plain_token)).to eq(other)
      expect(described_class.authenticate(raw)).to eq(api_token)
    end
  end

  describe 'scopes' do
    let!(:active_token)  { user.api_tokens.create!(name: 'active', expires_at: 10.days.from_now) }
    let!(:revoked_token) { user.api_tokens.create!(name: 'revoked').tap(&:revoke!) }
    let!(:expired_token) { user.api_tokens.create!(name: 'expired', expires_at: 1.minute.ago) }
    let!(:never_expires) { user.api_tokens.create!(name: 'forever', expires_at: nil) }

    describe '.active' do
      it 'includes only non-revoked, non-expired tokens' do
        expect(described_class.active).to contain_exactly(active_token, never_expires)
        expect(described_class.active).not_to include(revoked_token, expired_token)
      end
    end

    describe '.not_expired' do
      it 'includes revoked-but-unexpired tokens (for the UI list) but excludes expired ones' do
        expect(described_class.not_expired).to contain_exactly(active_token, revoked_token, never_expires)
      end
    end
  end

  describe '#revoke!' do
    let(:api_token) { user.api_tokens.create!(name: 'CI') }

    it 'stamps revoked_at and drops the token from .active' do
      expect { api_token.revoke! }.to change(api_token, :revoked_at).from(nil)
      expect(described_class.active).not_to include(api_token)
    end
  end

  describe 'agent_permissions' do
    let(:collection) { create(:collection, user: user) }
    let(:config) do
      { access: 'read', collections: { mode: 'selected', items: [{ id: collection.id, access: 'write' }] } }
    end

    def token_with(permissions)
      user.api_tokens.new(name: 'agent', agent_permissions: permissions)
    end

    def errors_for(permissions)
      token_with(permissions).tap(&:validate).errors[:agent_permissions]
    end

    it 'leaves a token without them classic' do
      expect(user.api_tokens.create!(name: 'classic')).not_to be_agent_token
    end

    it 'stores a valid config with string keys and the default switches' do
      token = user.api_tokens.create!(name: 'agent', agent_permissions: config)
      expect(token.reload).to be_agent_token
      expect(token.agent_permissions).to eq(
        'access' => 'read', 'include_subcollections' => true, 'include_shared' => true,
        'can_create_collections' => false, 'write_mode' => 'direct',
        'collections' => { 'mode' => 'selected', 'items' => [{ 'id' => collection.id, 'access' => 'write' }] }
      )
    end

    it 'drops the items of mode all' do
      token = token_with(access: 'write', collections: { mode: 'all', items: [{ id: 0, access: 'read' }] })
      expect(token).to be_valid
      expect(token.agent_permissions.dig('collections', 'items')).to eq []
    end

    it 'coerces numeric string ids' do
      config[:collections][:items].first[:id] = collection.id.to_s
      expect(token_with(config).agent_permissions.dig('collections', 'items', 0, 'id')).to eq collection.id
    end

    it 'turns back into a classic token when set to nil' do
      token = user.api_tokens.create!(name: 'agent', agent_permissions: config)
      token.update!(agent_permissions: nil)
      expect(token.reload).not_to be_agent_token
    end

    it 'rejects unknown keys, at the top and in collections and items' do
      config[:extra] = 1
      config[:collections][:extra] = 1
      config[:collections][:items].first[:label] = 'x'
      expect(errors_for(config)).to include(
        'has unknown keys: extra', 'collections has unknown keys: extra', a_string_matching(/invalid entry/)
      )
    end

    it 'rejects invalid values' do
      expect(errors_for(config.merge(access: 'admin'))).to eq ['access must be read or write']
      expect(errors_for(config.merge(include_shared: 'yes'))).to eq ['include_shared must be true or false']
      expect(errors_for(config.merge(collections: { mode: 'some' }))).to eq ['collections.mode must be all or selected']
    end

    it 'accepts only the direct and propose write modes' do
      expect(errors_for(config.merge(write_mode: 'later'))).to eq ['write_mode must be direct or propose']
    end

    it 'stores the propose write mode' do
      expect(token_with(config.merge(write_mode: 'propose')).agent_permissions['write_mode']).to eq 'propose'
    end

    describe 'approval' do
      def with_approval(approval)
        config.merge(access: 'write', approval: approval)
      end

      it 'stores a choice per write tool' do
        approval = { tools: { create_samples: 'auto', update_sample: 'ask', create_reaction: 'off' } }
        expect(token_with(with_approval(approval)).tap(&:validate).errors).to be_empty
      end

      it 'rejects anything but auto, ask or off' do
        expect(errors_for(with_approval(tools: { create_samples: 'always' })))
          .to eq ['approval.tools.create_samples must be auto, ask or off']
      end

      it 'rejects read tools and unknown names' do
        expect(errors_for(with_approval(tools: { get_sample: 'auto', nope: 'off' })))
          .to eq ['approval.tools lists get_sample, nope, which are not a write tool']
      end

      it 'rejects a malformed approval' do
        expect(errors_for(with_approval('auto'))).to eq ['approval must be an object']
        expect(errors_for(with_approval(tools: [], extra: 1)))
          .to eq ['approval has unknown keys: extra', 'approval.tools must be an object']
      end

      it 'does not recheck tool names saved before' do
        allow(Mcp::ApprovalPolicy).to receive(:write_tool_names).and_return(['gone'])
        token = user.api_tokens.create!(name: 'agent', agent_permissions: with_approval(tools: { gone: 'off' }))
        allow(Mcp::ApprovalPolicy).to receive(:write_tool_names).and_call_original
        changed = token.reload.agent_permissions.merge('include_shared' => false)
        expect(token.update(agent_permissions: changed)).to be true
      end
    end

    it 'rejects a config that is not an object, or one without collections' do
      expect(errors_for('read')).to eq ['must be an object']
      expect(errors_for(access: 'read')).to eq ['collections must be an object']
    end

    it 'rejects duplicate items' do
      config[:collections][:items] << { id: collection.id, access: 'read' }
      expect(errors_for(config)).to eq ["collections.items lists #{collection.id} twice"]
    end

    it "rejects collections the user cannot access and the locked 'All' collection" do
      foreign = create(:collection)
      all_id = Collection.get_all_collection_for_user(user.id).id
      config[:collections][:items] = [{ id: foreign.id, access: 'read' }, { id: all_id, access: 'read' }]
      expect(errors_for(config)).to eq ["collections #{foreign.id}, #{all_id} are not accessible or not selectable"]
    end

    it 'accepts a collection shared with the user' do
      shared = create(:collection_share, shared_with: user).collection
      config[:collections][:items] = [{ id: shared.id, access: 'read' }]
      expect(errors_for(config)).to be_empty
    end

    it 'does not recheck collections saved before' do
      token = user.api_tokens.create!(name: 'agent', agent_permissions: config)
      collection.destroy
      expect(token.update(agent_permissions: token.agent_permissions.merge('access' => 'write'))).to be true
    end
  end

  describe '#replace!' do
    let(:config) { { 'access' => 'read', 'collections' => { 'mode' => 'all', 'items' => [] } } }
    let(:original) { user.api_tokens.create!(name: 'Claude', expires_at: 20.days.from_now, agent_permissions: config) }

    it 'makes a token with the same name, expiry and permissions and revokes the original' do
      replacement = original.replace!
      expect(replacement.attributes.slice('name', 'expires_at', 'agent_permissions'))
        .to eq original.reload.attributes.slice('name', 'expires_at', 'agent_permissions')
      expect([replacement.plain_token, replacement.replaces_token, original.revoked_at])
        .to match [start_with('chemtoken_'), original, be_present]
    end

    it 'continues the agent lineage of every token it replaced, and a new token starts its own' do
      second = original.replace!
      third = second.replace!
      expect([third.agent_lineage, second.agent_lineage, user.api_tokens.create!(name: 'New').agent_lineage])
        .to match [contain_exactly(original, second, third), contain_exactly(original, second),
                   contain_exactly(have_attributes(name: 'New'))]
    end
  end
end
