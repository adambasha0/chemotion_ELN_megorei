# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Read::SearchElements do
  include_context 'with mcp read tools'

  let(:molecule) do
    create(:molecule, sum_formular: 'C9H8O4', cano_smiles: 'CC(=O)Oc1ccccc1C(=O)O',
                      iupac_name: 'acetylsalicylic acid', inchikey: 'BSYNRYMUTXBXSQ-UHFFFAOYSA-N')
  end
  let!(:aspirin) do
    create(:sample, name: 'Aspirin batch', external_label: 'EXT-77', creator: user, collections: [own_collection],
                    molecule: molecule, xref: { 'cas' => '50-78-2' })
  end

  before { create(:sample, name: 'Caffeine', creator: user, collections: [own_collection]) }

  def search(query, arguments = {})
    tool_data('search_elements', { 'query' => query }.merge(arguments))[:items].pluck(:id)
  end

  describe 'samples' do
    it 'matches name case-insensitively' do
      expect(search('aSPIRIN')).to eq [aspirin.id]
    end

    it 'matches short_label, external_label, CAS, formula, IUPAC name, SMILES and InChIKey' do
      queries = [aspirin.short_label, 'ext-77', '50-78-2', 'c9h8o4', 'salicylic', 'CC(=O)Oc1', 'bsynrymutxbxsq']

      expect(queries.map { |query| search(query) }).to all(eq([aspirin.id]))
    end

    it 'treats % and _ literally' do
      expect(search('%')).to be_empty
    end

    it 'finds samples in collections shared at full detail' do
      shared = create(:sample, name: 'Aspirin shared', creator: other_user, collections: [foreign_collection])
      share(foreign_collection)

      expect(search('aspirin')).to contain_exactly(aspirin.id, shared.id)
    end

    it 'does not search collections that are not shared' do
      create(:sample, name: 'Aspirin secret', creator: other_user, collections: [foreign_collection])

      expect(search('aspirin')).to eq [aspirin.id]
    end

    it 'skips collections with a restricted detail level and reports them' do
      create(:sample, name: 'Aspirin restricted', creator: other_user, collections: [foreign_collection])
      share(foreign_collection, sample: 5)

      data = tool_data('search_elements', 'query' => 'aspirin')

      expect(data[:items].pluck(:id)).to eq [aspirin.id]
      expect(data[:skipped_restricted_collections]).to eq [foreign_collection.id]
    end

    it 'limits the search to collection_id' do
      second = create(:collection, user: user)
      elsewhere = create(:sample, name: 'Aspirin elsewhere', creator: user, collections: [second])

      expect(search('aspirin', 'collection_id' => second.id)).to eq [elsewhere.id]
    end

    it 'refuses an explicit collection with a restricted detail level' do
      share(foreign_collection, sample: 1)

      expect(tool_error('search_elements', 'query' => 'x', 'collection_id' => foreign_collection.id))
        .to include('restricted sample detail level')
    end
  end

  describe 'sort' do
    let(:second) { create(:collection, user: user) }
    let!(:oldest) { labelled('Zulu', created: 3.days.ago, updated: 1.hour.ago) }
    let!(:middle) { labelled('alpha', created: 2.days.ago, updated: 3.days.ago) }
    let!(:newest) { labelled('Mike', created: 1.day.ago, updated: 2.days.ago) }

    def labelled(name, created:, updated:)
      create(:sample, name: name, external_label: 'sorttest', creator: user, collections: [second],
                      force_attributes: { created_at: created, updated_at: updated })
    end

    def sorted_ids(sort)
      arguments = { 'collection_id' => second.id }
      arguments['sort'] = sort if sort
      search('sorttest', arguments)
    end

    it 'returns the newest created first by default' do
      expect(sorted_ids(nil)).to eq [newest, middle, oldest].map(&:id)
    end

    it 'sorts by last modification or by name' do
      expect(sorted_ids('updated_desc')).to eq [oldest, newest, middle].map(&:id)
      expect(sorted_ids('name_asc')).to eq [middle, newest, oldest].map(&:id)
    end

    it 'reports the sort and the creation time of each entry' do
      data = tool_data('search_elements', 'query' => 'sorttest', 'sort' => 'name_asc')

      expect(data[:sort]).to eq 'name_asc'
      expect(data[:items].first[:created_at]).to eq middle.reload.created_at.iso8601
    end

    it 'rejects an unknown sort' do
      expect(tool_error('search_elements', 'query' => 'x', 'sort' => 'random'))
        .to include('sort must be one of: created_desc, updated_desc, name_asc')
    end
  end

  describe 'other element types' do
    it 'searches reactions by name and short_label' do
      reaction = create(:reaction, name: 'Grignard addition', creator: user, collections: [own_collection])

      expect(search('grignard', 'element_type' => 'reaction')).to eq [reaction.id]
      expect(search(reaction.short_label, 'element_type' => 'reaction')).to eq [reaction.id]
    end

    it 'searches research plans by name' do
      plan = create(:research_plan, name: 'Scale-up plan', creator: user, collections: [own_collection])

      expect(search('scale-up', 'element_type' => 'research_plan')).to eq [plan.id]
    end
  end

  describe 'arguments' do
    it 'requires a non-blank string query' do
      expect(tool_error('search_elements', 'query' => '  ')).to include('Missing required argument: query')
      expect(tool_error('search_elements', 'query' => 5)).to include('query must be a string')
    end

    it 'caps limit at 100 and pages with offset' do
      data = tool_data('search_elements', 'query' => 'a', 'limit' => 500)
      expect(data[:limit]).to eq 100

      paged = tool_data('search_elements', 'query' => 'a', 'limit' => 1, 'offset' => 1)
      expect(paged).to include(total: 2, limit: 1, offset: 1)
      expect(paged[:items].size).to eq 1
    end
  end

  describe 'with a restricted agent token' do
    it 'searches only the permitted collections' do
      second = create(:collection, user: user)
      create(:sample, name: 'Aspirin second', creator: user, collections: [second])

      result = described_class.new(user: user, permissions: restricted_to(own_collection.id))
                              .call('query' => 'aspirin')

      expect(result[:items].pluck(:id)).to eq [aspirin.id]
    end
  end
end
