# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Write::CreateSamples do
  subject(:tool) { described_class.new(user: user) }

  let(:user) { create(:person) }
  let(:collection) { create(:collection, user: user) }
  let(:all_collection) { Collection.get_all_collection_for_user(user.id) }
  let(:entries) do
    [
      {
        'name' => 'Ethanol', 'smiles' => 'CCO', 'target_amount_value' => 250, 'target_amount_unit' => 'mg',
        'purity' => 0.99, 'location' => 'Shelf 2'
      },
      { 'name' => 'Benzaldehyde', 'smiles' => 'O=Cc1ccccc1', 'density' => 1.04 },
    ]
  end

  def call_tool(arguments)
    Mcp::Server.new(user: user).handle(
      'jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/call',
      'params' => { 'name' => 'create_samples', 'arguments' => arguments }
    )[:result]
  end

  # The structure editor's RDKit/PubChem layouts are not available here; OpenBabel's own molfile is the fallback.
  before do
    allow(RdkitExtensionService).to receive(:smiles_to_ctab).and_return(nil)
    allow(Chemotion::PubchemService).to receive(:molfile_from_smiles).and_return(nil)
  end

  describe 'creating' do
    it 'creates every sample with the molecule of its SMILES' do
      result = call_tool('collection_id' => collection.id, 'samples' => entries)

      expect(result).to include(isError: false, structuredContent: include(created: 2))
      samples = Sample.where(id: result[:structuredContent][:samples].pluck(:id))
      expect(samples.map { |sample| [sample.name, sample.molecule.inchikey] }).to contain_exactly(
        %w[Ethanol LFQSCWFLJHTTHZ-UHFFFAOYSA-N], %w[Benzaldehyde HUMNYLRZRPPJDN-UHFFFAOYSA-N]
      )
    end

    it 'links every created sample' do
      result = call_tool('collection_id' => collection.id, 'samples' => entries)

      expect(result[:structuredContent][:samples]).to all(include(url: %r{/mydb/collection/\d+/sample/\d+\z}))
    end

    it "files the samples in the collection and the user's All collection" do
      tool.call('collection_id' => collection.id, 'samples' => entries)

      collection_ids = Sample.where(name: %w[Ethanol Benzaldehyde]).map { |sample| sample.collections.ids.sort }
      expect(collection_ids).to eq [[collection.id, all_collection.id].sort] * 2
    end

    it 'gives a sample a short label, an analyses container and amounts in the stored unit' do
      tool.call('collection_id' => collection.id, 'samples' => entries.first(1))

      sample = Sample.find_by(name: 'Ethanol')
      expect(sample).to have_attributes(
        short_label: "#{user.name_abbreviation}-1", target_amount_value: 0.25, target_amount_unit: 'g',
        metrics: 'mmmm', purity: 0.99, location: 'Shelf 2', created_by: user.id
      )
      expect(sample.container.children.map(&:container_type)).to eq ['analyses']
    end

    it 'reports every created sample as a change' do
      result = tool.call('collection_id' => collection.id, 'samples' => entries)

      expected = result[:samples].map { |sample| { type: 'Sample', id: sample[:id], action: 'created' } }
      expect(tool.changes).to match_array(expected)
    end

    it 'creates a decoupled sample without a structure' do
      tool.call('collection_id' => collection.id, 'samples' => [{ 'name' => 'Crude oil', 'decoupled' => true }])

      expect(Sample.find_by(name: 'Crude oil'))
        .to have_attributes(decoupled: true, molecule: Molecule.find_by(inchikey: 'DUMMY'))
    end

    it "uses the owner's All collection for a collection shared with add_elements" do
      owner = create(:person)
      shared = create(:collection, user: owner)
      create(:collection_share, collection: shared, shared_with: user,
                                permission_level: CollectionShare.permission_level(:add_elements))
      tool.call('collection_id' => shared.id, 'samples' => entries.first(1))

      expect(Sample.find_by(name: 'Ethanol').collections).to contain_exactly(
        shared, Collection.get_all_collection_for_user(owner.id)
      )
    end
  end

  describe 'dry run' do
    it 'previews the samples and writes nothing' do
      result = nil
      expect { result = tool.call('collection_id' => collection.id, 'samples' => entries, 'dry_run' => true) }
        .not_to change(Sample, :count)

      expect(result[:samples].first)
        .to include('target_amount_value' => 0.25, 'molecule' => include(sum_formula: 'C2H6O'))
      expect(tool.changes).to be_empty
    end

    it 'still reports invalid entries' do
      expect { tool.call('collection_id' => collection.id, 'samples' => [{ 'smiles' => 'xyz' }], 'dry_run' => true) }
        .to raise_error(Mcp::ToolError, /samples\[0\]\.smiles: invalid SMILES/)
    end
  end

  describe 'validation' do
    it 'writes nothing when one SMILES in the batch is invalid' do
      result = nil
      batch = entries + [{ 'name' => 'Broken', 'smiles' => 'C1CC(' }]
      expect { result = call_tool('collection_id' => collection.id, 'samples' => batch) }.not_to change(Sample, :count)

      expect(result[:isError]).to be true
      expect(result[:content].first[:text]).to include('Nothing was written', 'samples[2].smiles: invalid SMILES')
    end

    it 'lists every problem of the batch at once' do
      batch = [
        entries.first.merge('target_amount_unit' => 'pounds'),
        entries.last.merge('purity' => 98, 'colour' => 'red'),
        { 'name' => 'No structure' },
      ]

      expect { tool.call('collection_id' => collection.id, 'samples' => batch) }
        .to raise_error(Mcp::ToolError) do |error|
        expect(error.message).to include(
          'samples[0].target_amount_unit: "pounds" is not a unit', 'samples[1].purity: must be between 0 and 1',
          'samples[1].colour: unknown field', 'samples[2]: smiles or molfile is required'
        )
      end
    end

    it 'rejects an empty batch and more than the maximum' do
      expect { tool.call('collection_id' => collection.id, 'samples' => []) }
        .to raise_error(Mcp::ToolError, /samples: must be a non-empty array/)
      expect { tool.call('collection_id' => collection.id, 'samples' => [{}] * 101) }
        .to raise_error(Mcp::ToolError, /at most 100/)
    end
  end

  describe 'permissions' do
    it "refuses another user's collection" do
      expect { tool.call('collection_id' => create(:collection).id, 'samples' => entries) }
        .to raise_error(Mcp::ToolError, /not found or not writable/)
        .and(not_change(Sample, :count))
    end

    it 'refuses a collection shared read-only' do
      shared = create(:collection, user: create(:person))
      create(:collection_share, collection: shared, shared_with: user,
                                permission_level: CollectionShare.permission_level(:edit_elements))

      expect { tool.call('collection_id' => shared.id, 'samples' => entries) }
        .to raise_error(Mcp::ToolError, /not found or not writable/)
        .and(not_change(Sample, :count))
    end

    it 'refuses a collection the agent token may not write to' do
      permissions = Class.new(Mcp::Permissions) do
        def collection_writable?(_collection)
          false
        end
      end.new(nil)
      restricted = described_class.new(user: user, permissions: permissions)

      expect { restricted.call('collection_id' => collection.id, 'samples' => entries) }
        .to raise_error(Mcp::ToolError, /not found or not writable/)
        .and(not_change(Sample, :count))
    end
  end
end
