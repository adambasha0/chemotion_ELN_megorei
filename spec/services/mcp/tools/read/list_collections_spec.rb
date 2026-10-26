# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Read::ListCollections do
  include_context 'with mcp read tools'

  let(:data) { tool_data('list_collections') }

  describe 'own collections' do
    let!(:parent) { create(:collection, user: user, label: 'Parent') }
    let!(:child) { create(:collection, user: user, label: 'Child', parent: parent) }

    before { foreign_collection }

    def own(label)
      data[:own].find { |collection| collection[:label] == label }
    end

    it 'nests children under their parent' do
      expect(data[:own].pluck(:label)).to contain_exactly('All', 'chemotion-repository.net', 'Parent')
      expect(own('Parent')[:children]).to contain_exactly(include(id: child.id, label: 'Child'))
    end

    it 'marks the locked All collection' do
      expect(own('All')).to include(all_elements: true, locked: true)
      expect(own('chemotion-repository.net')).not_to have_key(:all_elements)
    end

    it 'does not list collections of other users that were not shared' do
      expect(data.to_json).not_to include('Foreign project')
    end
  end

  describe 'shared collections' do
    before do
      share(foreign_collection, sample: 5, reaction: 10, research_plan: 0, permission: 2)
    end

    it 'lists them with owner, permission and detail levels' do
      expect(data[:shared_with_me]).to contain_exactly(
        include(
          id: foreign_collection.id, label: 'Foreign project',
          owner: "#{other_user.first_name} #{other_user.last_name}",
          permission: 'add_elements', permission_level: 2, full_detail: false,
          detail_level: { sample: 5, reaction: 10, research_plan: 0 }
        ),
      )
    end

    it 'reports the highest level of a direct and a group share' do
      group = create(:group, users: [user])
      share(foreign_collection, with: group, sample: 10, reaction: 0, research_plan: 0, permission: 1)

      expect(data[:shared_with_me].first).to include(
        permission_level: 2, detail_level: { sample: 10, reaction: 10, research_plan: 0 },
      )
    end
  end

  describe 'with a restricted agent token' do
    let!(:allowed) { create(:collection, user: user, label: 'Allowed') }
    let(:shared_hidden) { create(:collection, user: other_user, label: 'Shared hidden') }

    before do
      create(:collection, user: user, label: 'Hidden')
      share(shared_hidden)
    end

    it 'returns only the permitted collections' do
      result = described_class.new(user: user, permissions: restricted_to(allowed.id)).call({})

      expect(result[:own].pluck(:label)).to eq ['Allowed']
      expect(result[:shared_with_me]).to be_empty
    end
  end
end
