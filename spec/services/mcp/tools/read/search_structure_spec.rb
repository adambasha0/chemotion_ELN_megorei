# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Read::SearchStructure do
  include_context 'with mcp read tools'

  def molfile_for(smiles)
    Chemotion::OpenBabelService.smiles_to_molfile(smiles)
  end

  def make_sample(name, smiles, collections: [own_collection], creator: user)
    create(:sample, name: name, molfile: molfile_for(smiles), creator: creator, collections: collections)
  end

  def search(arguments)
    tool_data('search_structure', arguments)
  end

  # The test database has no rdkit extension; the ELN then screens substructures with OpenBabel fingerprints.
  before { allow(Rails.configuration).to receive(:pg_cartridge).and_return('none') }

  let!(:acetophenone) { make_sample('Acetophenone', 'CC(=O)c1ccccc1') }
  let!(:benzaldehyde) { make_sample('Benzaldehyde', 'O=Cc1ccccc1') }
  let!(:ethanol) { make_sample('Ethanol', 'CCO') }
  let!(:reaction) do
    create(:reaction, name: 'Aldol', creator: user, collections: [own_collection]).tap do |reaction|
      create(:reactions_starting_material_sample, reaction: reaction, sample: benzaldehyde)
      create(:reactions_product_sample, reaction: reaction, sample: acetophenone)
    end
  end

  describe 'substructure' do
    it 'finds samples containing the scaffold, with molecule data and reactions' do
      data = search('smiles' => 'c1ccccc1')

      expect(data[:samples].pluck(:id)).to contain_exactly(acetophenone.id, benzaldehyde.id)
      entry = data[:samples].find { |sample| sample[:id] == acetophenone.id }
      expect(entry).to include(type: 'sample', short_label: acetophenone.short_label, formula: 'C8H8O')
      expect(entry[:reactions]).to match [
        include(type: 'reaction', id: reaction.id, short_label: reaction.short_label, name: 'Aldol', role: 'product',
                url: end_with("/reaction/#{reaction.id}")),
      ]
    end

    it 'accepts a molfile' do
      data = search('molfile' => molfile_for('CC(=O)c1ccccc1'))

      expect(data[:samples].pluck(:id)).to eq [acetophenone.id]
    end

    it 'returns reactions with the matching samples when only reaction is asked for' do
      data = search('smiles' => 'c1ccccc1', 'element_types' => ['reaction'])

      expect(data).not_to have_key(:samples)
      expect(data[:reactions]).to contain_exactly(
        include(id: reaction.id, matching_samples: contain_exactly(
          { id: acetophenone.id, role: 'product' }, { id: benzaldehyde.id, role: 'starting_material' }
        )),
      )
    end

    it 'finds nothing for an absent scaffold' do
      expect(search('smiles' => 'c1ccncc1')[:samples]).to be_empty
    end
  end

  describe 'exact' do
    it 'matches the same structure only' do
      data = search('smiles' => 'CCO', 'mode' => 'exact')

      expect(data[:samples].pluck(:id)).to eq [ethanol.id]
      expect(data[:samples].first[:similarity]).to eq 1.0
    end
  end

  describe 'similarity' do
    it 'returns samples above the threshold, most similar first, with the score' do
      data = search('smiles' => 'CC(=O)c1ccccc1', 'mode' => 'similarity', 'threshold' => 0.3)

      expect(data[:samples].first).to include(id: acetophenone.id, similarity: 1.0)
      expect(data[:samples].pluck(:id)).not_to include(ethanol.id)
    end
  end

  describe 'permissions' do
    let!(:foreign) do
      make_sample('Foreign benzene', 'c1ccccc1C', collections: [foreign_collection], creator: other_user)
    end

    it 'does not search unshared collections' do
      expect(search('smiles' => 'c1ccccc1')[:samples].pluck(:id)).not_to include(foreign.id)
    end

    it 'searches collections shared at full detail' do
      share(foreign_collection)

      expect(search('smiles' => 'c1ccccc1')[:samples].pluck(:id)).to include(foreign.id)
    end

    it 'skips restricted detail levels and reports them' do
      share(foreign_collection, sample: 5)

      data = search('smiles' => 'c1ccccc1')

      expect(data[:samples].pluck(:id)).not_to include(foreign.id)
      expect(data[:skipped_restricted_collections]).to eq [foreign_collection.id]
    end

    it 'respects the collections a token may read' do
      other = create(:collection, user: user)
      hidden = make_sample('Hidden', 'c1ccccc1O', collections: [other])
      tool = described_class.new(user: user, permissions: restricted_to(own_collection.id))

      ids = tool.call('smiles' => 'c1ccccc1')[:samples].pluck(:id)

      expect(ids).to include(acetophenone.id)
      expect(ids).not_to include(hidden.id)
    end

    it 'does not list reactions the user cannot read' do
      create(:reaction, name: 'Hidden', creator: other_user, collections: [foreign_collection]).tap do |hidden|
        create(:reactions_product_sample, reaction: hidden, sample: ethanol)
      end

      entry = search('smiles' => 'CCO', 'mode' => 'exact')[:samples].first

      expect(entry).not_to have_key(:reactions)
    end
  end

  describe 'limits and invalid input' do
    it 'applies limit and reports the total' do
      data = search('smiles' => 'c1ccccc1', 'limit' => 1)

      expect(data[:samples].size).to eq 1
      expect(data[:total_samples]).to eq 2
    end

    it 'rejects invalid SMILES with a clear error' do
      expect(tool_error('search_structure', 'smiles' => 'not a [smiles(')).to include('Could not parse SMILES')
    end

    it 'requires smiles or molfile' do
      expect(tool_error('search_structure', {})).to include('smiles or molfile')
    end

    it 'rejects an empty molfile, bad mode and bad threshold' do
      expect(tool_error('search_structure', 'molfile' => 'garbage')).to include('no atoms')
      expect(tool_error('search_structure', 'smiles' => 'CCO', 'mode' => 'fuzzy')).to include('mode')
      expect(tool_error('search_structure', 'smiles' => 'CCO', 'threshold' => 5)).to include('threshold')
    end
  end
end
