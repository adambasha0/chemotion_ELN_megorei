# frozen_string_literal: true

require 'rails_helper'
require_relative 'support/analysis_fixtures'

RSpec.describe Mcp::Tools::Analysis::FindSimilarReactions do
  include_context 'with mcp analysis fixtures'

  let(:chalcone) { 'O=C(/C=C/c1ccccc1)c1ccccc1' }
  let(:methoxy_chalcone) { 'COc1ccc(/C=C/C(=O)c2ccccc2)cc1' }
  let!(:best) { aldol(chalcone, 0.9) }
  let!(:weaker) { aldol(chalcone, 0.5) }
  let!(:methoxy) { aldol(methoxy_chalcone, 0.8) }

  before { reaction_with(materials: { product: [[sample_for('CCO'), 0.7]] }) }

  def aldol(product_smiles, equivalent, collection: own_collection, creator: user)
    aldehyde = sample_for('O=Cc1ccccc1', name: 'benzaldehyde', collection: collection, creator: creator)
    product = sample_for(product_smiles, collection: collection, creator: creator,
                                         real_amount_value: 1.0, real_amount_unit: 'g')
    reaction_with(collection: collection, creator: creator, temperature: temperature('25'), duration: '3 Hour(s)',
                  materials: { starting_material: [[aldehyde, 1.0]], product: [[product, equivalent]] })
  end

  def found(arguments = {})
    tool_data('find_similar_reactions', { 'smiles' => chalcone }.merge(arguments))
  end

  it 'finds reactions with a similar product, by similarity and then yield' do
    data = found

    expect(data[:reactions].pluck(:id)).to eq [best.id, weaker.id, methoxy.id]
    expect(data[:reactions].pluck(:similarity)).to eq [1.0, 1.0, 0.77]
    expect(data).to include(total_reactions: 3, query: include(mode: 'similarity', role: 'product', threshold: 0.6))
  end

  it 'returns the matching material, conditions, materials and yields of each reaction' do
    entry = found[:reactions].first

    expect(entry).to include(matched: include(role: 'product', sample_id: best.reload.products.first.id),
                             temperature: { value: 25.0, unit: '°C' }, duration: { value: 3.0, unit: 'h' })
    expect(entry[:materials]).to contain_exactly(include(role: 'starting_material', name: 'benzaldehyde',
                                                         reference: true, equivalent: 1.0))
    expect(entry[:products]).to contain_exactly(include(yield_percent: 90.0, isolated: { value: 1000, unit: 'mg' }))
  end

  it 'applies the threshold to the Tanimoto similarity' do
    expect(found('threshold' => 0.8)[:reactions].pluck(:id)).to eq [best.id, weaker.id]
  end

  it 'caps the number of reactions with limit' do
    data = found('limit' => 1)

    expect(data[:reactions].pluck(:id)).to eq [best.id]
    expect(data[:total_reactions]).to eq 3
  end

  it 'matches only the given role' do
    expect(found('role' => 'starting_material')[:total_reactions]).to eq 0
    expect(found('smiles' => 'O=Cc1ccccc1', 'role' => 'starting_material', 'mode' => 'exact')[:reactions].size)
      .to eq 3
  end

  it 'finds the same molecule only in mode exact' do
    expect(found('mode' => 'exact')[:reactions].pluck(:id)).to eq [best.id, weaker.id]
  end

  it 'finds reactions whose product contains the structure in mode substructure' do
    allow(Rails.configuration).to receive(:pg_cartridge).and_return('none')

    data = found('smiles' => 'O=C(C=C)c1ccccc1', 'mode' => 'substructure')

    expect(data[:reactions].pluck(:id)).to contain_exactly(best.id, weaker.id, methoxy.id)
  end

  describe 'permissions' do
    it 'does not return reactions of another user' do
      foreign = aldol(chalcone, 1.0, collection: foreign_collection, creator: other_user)

      expect(found[:reactions].pluck(:id)).not_to include(foreign.id)
    end

    it 'returns reactions shared at full detail' do
      shared = aldol(chalcone, 0.95, collection: foreign_collection, creator: other_user)
      share(foreign_collection)

      expect(found[:reactions].first[:id]).to eq shared.id
    end

    it 'skips collections shared with a restricted detail level and reports them' do
      restricted = aldol(chalcone, 1.0, collection: foreign_collection, creator: other_user)
      share(foreign_collection, sample: 5)

      data = found

      expect(data[:reactions].pluck(:id)).not_to include(restricted.id)
      expect(data[:skipped_restricted_collections]).to eq [foreign_collection.id]
    end

    it 'searches only the collections a restricted agent token allows' do
      tool = described_class.new(user: user, permissions: restricted_to(create(:collection, user: user).id))

      expect(tool.call('smiles' => chalcone)).not_to have_key(:reactions)
    end
  end

  it 'rejects an invalid SMILES' do
    expect(tool_error('find_similar_reactions', 'smiles' => 'C1CC')).to include('invalid SMILES')
  end
end
