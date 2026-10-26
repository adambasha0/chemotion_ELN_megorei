# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Read::ListElements do
  include_context 'with mcp read tools'

  let(:molecule) do
    create(:molecule, sum_formular: 'C9H8O4', cano_smiles: 'CC(=O)Oc1ccccc1C(=O)O', iupac_name: 'acetylsalicylic acid')
  end
  let!(:older) do
    create(:sample, name: 'Older', creator: user, collections: [own_collection], molecule: molecule,
                    force_attributes: { updated_at: 2.days.ago })
  end
  let!(:newer) { create(:sample, name: 'Newer', creator: user, collections: [own_collection]) }

  def list(arguments, **options)
    tool_data('list_elements', { 'collection_id' => own_collection.id, 'element_type' => 'sample' }.merge(arguments),
              **options)
  end

  describe 'samples' do
    it 'returns compact entries, newest first, with the total' do
      data = list({})

      expect(data).to include(total: 2, limit: 25, offset: 0)
      expect(data[:items].pluck(:id)).to eq [newer.id, older.id]
      expect(data[:items].last).to include(
        short_label: older.short_label, name: 'Older', formula: 'C9H8O4', smiles: 'CC(=O)Oc1ccccc1C(=O)O',
      )
    end

    it 'pages with limit and offset' do
      data = list('limit' => 1, 'offset' => 1)

      expect(data).to include(total: 2, limit: 1, offset: 1)
      expect(data[:items].pluck(:id)).to eq [older.id]
    end

    it 'caps limit at 100' do
      expect(list('limit' => 1000)[:limit]).to eq 100
    end

    it 'rejects a limit below 1 and a non-integer offset' do
      expect(tool_error('list_elements', 'collection_id' => own_collection.id, 'element_type' => 'sample',
                                         'limit' => 0)).to include('limit must be an integer')
      expect(tool_error('list_elements', 'collection_id' => own_collection.id, 'element_type' => 'sample',
                                         'offset' => 'x')).to include('offset must be an integer')
    end

    it 'leaves out samples that only serve as reaction solvents, as the ELN list does' do
      solvent = create(:sample, name: 'Solvent', creator: user, collections: [own_collection])
      reaction = create(:reaction, creator: user, collections: [own_collection])
      create(:reactions_solvent_sample, reaction: reaction, sample: solvent)
      product = create(:sample, name: 'Product', creator: user, collections: [own_collection])
      create(:reactions_product_sample, reaction: reaction, sample: product)

      ids = list({})[:items].pluck(:id)

      expect(ids).to include(product.id)
      expect(ids).not_to include(solvent.id)
    end
  end

  describe 'sort and created_at' do
    let(:second) { create(:collection, user: user) }
    let!(:bravo) { sample_in_second('Bravo', created: 3.days.ago, updated: 1.hour.ago) }
    let!(:alpha) { sample_in_second('alpha', created: 1.day.ago, updated: 2.days.ago) }
    let!(:charlie) { sample_in_second('Charlie', created: 2.days.ago, updated: 3.days.ago) }
    let!(:unnamed) { sample_in_second('', created: 4.days.ago, updated: 4.days.ago) }

    def sample_in_second(name, created:, updated:)
      create(:sample, name: name, creator: user, collections: [second],
                      force_attributes: { created_at: created, updated_at: updated })
    end

    def ids_sorted_by(sort)
      arguments = { 'collection_id' => second.id, 'element_type' => 'sample' }
      arguments['sort'] = sort if sort
      tool_data('list_elements', arguments)[:items].pluck(:id)
    end

    it 'lists the newest created first by default' do
      expect(ids_sorted_by(nil)).to eq [alpha, charlie, bravo, unnamed].map(&:id)
    end

    it 'sorts by last modification' do
      expect(ids_sorted_by('updated_desc')).to eq [bravo, alpha, charlie, unnamed].map(&:id)
    end

    it 'sorts by name ignoring case and puts unnamed samples last' do
      expect(ids_sorted_by('name_asc')).to eq [alpha, bravo, charlie, unnamed].map(&:id)
    end

    it 'reports the sort and gives each entry its creation time' do
      data = tool_data('list_elements', 'collection_id' => second.id, 'element_type' => 'sample')

      expect(data[:sort]).to eq 'created_desc'
      expect(data[:items].first[:created_at]).to eq alpha.reload.created_at.iso8601
    end

    it 'rejects an unknown sort' do
      expect(tool_error('list_elements', 'collection_id' => second.id, 'element_type' => 'sample', 'sort' => 'size'))
        .to include('sort must be one of: created_desc, updated_desc, name_asc')
    end

    it 'sorts reactions by creation time and by name' do
      older = create(:reaction, name: 'b', creator: user, collections: [second], created_at: 2.days.ago)
      newer = create(:reaction, name: 'a', creator: user, collections: [second], created_at: 1.day.ago)

      expect(list_ids('reaction', 'created_desc')).to eq [newer.id, older.id]
      expect(list_ids('reaction', 'name_asc')).to eq [newer.id, older.id]
    end

    it 'sorts research plans by creation time and by last modification' do
      older = create(:research_plan, name: 'a', creator: user, collections: [second],
                                     created_at: 2.days.ago, updated_at: 1.hour.ago)
      newer = create(:research_plan, name: 'b', creator: user, collections: [second],
                                     created_at: 1.day.ago, updated_at: 3.hours.ago)

      expect(list_ids('research_plan', 'created_desc')).to eq [newer.id, older.id]
      expect(list_ids('research_plan', 'updated_desc')).to eq [older.id, newer.id]
    end

    def list_ids(type, sort)
      tool_data('list_elements', 'collection_id' => second.id, 'element_type' => type,
                                 'sort' => sort)[:items].pluck(:id)
    end
  end

  describe 'reactions and research plans' do
    it 'lists reactions with their status' do
      reaction = create(:reaction, name: 'Esterification', status: 'Planned', creator: user,
                                   collections: [own_collection])

      data = list('element_type' => 'reaction')

      expect(data[:items]).to contain_exactly(
        include(id: reaction.id, name: 'Esterification', status: 'Planned', short_label: reaction.short_label),
      )
    end

    it 'lists research plans' do
      plan = create(:research_plan, name: 'Plan A', creator: user, collections: [own_collection])

      expect(list('element_type' => 'research_plan')[:items]).to contain_exactly(include(id: plan.id, name: 'Plan A'))
    end
  end

  describe 'permissions' do
    it 'refuses a collection of another user that is not shared' do
      create(:sample, creator: other_user, collections: [foreign_collection])

      expect(tool_error('list_elements', 'collection_id' => foreign_collection.id, 'element_type' => 'sample'))
        .to include('not found or not readable')
    end

    it 'lists a collection shared at full detail' do
      sample = create(:sample, creator: other_user, collections: [foreign_collection])
      share(foreign_collection)

      expect(list({ 'collection_id' => foreign_collection.id })[:items].pluck(:id)).to eq [sample.id]
    end

    it 'refuses a collection shared with a restricted detail level for that element type' do
      create(:sample, creator: other_user, collections: [foreign_collection])
      share(foreign_collection, sample: 5)

      expect(tool_error('list_elements', 'collection_id' => foreign_collection.id, 'element_type' => 'sample'))
        .to include('restricted sample detail level (5 of 10)')
      expect(list({ 'collection_id' => foreign_collection.id, 'element_type' => 'reaction' })[:total]).to eq 0
    end

    it 'lists a collection a restricted agent token allows and refuses the others' do
      share(foreign_collection)
      tool = described_class.new(user: user, permissions: restricted_to(own_collection.id))

      expect(tool.call('collection_id' => own_collection.id, 'element_type' => 'sample')[:total]).to eq 2
      expect { tool.call('collection_id' => foreign_collection.id, 'element_type' => 'sample') }
        .to raise_error(Mcp::ToolError, /not found or not readable/)
    end
  end

  describe 'arguments' do
    it 'requires collection_id and a known element_type' do
      expect(tool_error('list_elements',
                        'element_type' => 'sample')).to include('Missing required argument: collection_id')
      expect(tool_error('list_elements', 'collection_id' => own_collection.id, 'element_type' => 'wellplate'))
        .to include('element_type must be one of: sample, reaction, research_plan')
    end
  end
end
