# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Write::CreateReaction do
  subject(:tool) { described_class.new(user: user) }

  let(:user) { create(:person) }
  let(:collection) { create(:collection, user: user) }
  let(:stock) do
    create(:sample, creator: user, collections: [collection], name: 'Stock', short_label: 'JD-1',
                    target_amount_value: 5.0, target_amount_unit: 'g')
  end
  let(:materials) do
    [
      { 'role' => 'starting_material', 'sample_id' => stock.id, 'amount_value' => 1, 'amount_unit' => 'mmol',
        'reference' => true },
      { 'role' => 'reactant', 'smiles' => 'CC(=O)c1ccccc1', 'name' => 'Acetophenone', 'amount_value' => 2,
        'amount_unit' => 'mmol' },
      { 'role' => 'solvent', 'smiles' => 'CCO', 'name' => 'EtOH', 'amount_value' => 5, 'amount_unit' => 'ml' },
      { 'role' => 'product', 'smiles' => 'O=Cc1ccccc1', 'amount_value' => 80, 'amount_unit' => 'mg' },
    ]
  end
  let(:arguments) do
    {
      'collection_id' => collection.id, 'name' => 'Aldol test', 'description' => 'Stir overnight.',
      'status' => 'Planned', 'temperature' => { 'value' => 80, 'unit' => '°C' },
      'duration' => { 'value' => 2, 'unit' => 'hours' }, 'materials' => materials
    }
  end

  def call_tool(args)
    Mcp::Server.new(user: user).handle(
      'jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/call',
      'params' => { 'name' => 'create_reaction', 'arguments' => args }
    )[:result]
  end

  def material(reaction, type)
    reaction.reactions_samples.find_by!(type: "Reactions#{type}Sample")
  end

  before do
    allow(RdkitExtensionService).to receive(:smiles_to_ctab).and_return(nil)
    allow(Chemotion::PubchemService).to receive(:molfile_from_smiles).and_return(nil)
  end

  describe 'creating' do
    it 'creates the reaction in the collection and the All collection' do
      result = call_tool(arguments)

      expect(result).to include(isError: false,
                                structuredContent: include(name: 'Aldol test', description: 'Stir overnight.'))
      reaction = Reaction.find(result[:structuredContent][:id])
      expect(reaction.collections).to contain_exactly(collection, Collection.get_all_collection_for_user(user.id))
    end

    it 'stores description, temperature and duration the way the UI does' do
      reaction = Reaction.find(tool.call(arguments)[:id])

      expect(reaction).to have_attributes(
        description: { 'ops' => [{ 'insert' => "Stir overnight.\n" }] }, status: 'Planned', duration: '2 Hour(s)',
        temperature: include('userText' => '80', 'valueUnit' => '°C'), created_by: user.id
      )
    end

    it 'splits an existing starting material and computes the equivalents' do
      reaction = Reaction.find(tool.call(arguments)[:id])

      starting = material(reaction, 'StartingMaterial')
      expect(starting.sample).to have_attributes(parent: stock, short_label: 'JD-1-1', target_amount_value: 0.001,
                                                 target_amount_unit: 'mol')
      expect([starting.reference, starting.equivalent]).to eq [true, 1.0]
      expect(material(reaction, 'Reactant').equivalent).to eq 2.0
    end

    it 'creates new samples from SMILES with the role-specific labels' do
      reaction = Reaction.find(tool.call(arguments)[:id])

      expect(material(reaction, 'Reactant').sample).to have_attributes(
        short_label: 'reactant', name: 'Acetophenone', molecule: have_attributes(sum_formular: 'C8H8O'),
      )
      expect(material(reaction, 'Solvent').sample).to have_attributes(
        short_label: 'solvent', external_label: 'EtOH', target_amount_value: 0.005, target_amount_unit: 'l',
      )
      expect(material(reaction, 'Product').sample).to have_attributes(
        name: "#{reaction.short_label}-A", real_amount_value: 0.08, real_amount_unit: 'g',
        collections: match_array(reaction.collections)
      )
    end

    it 'keeps a product name given by the caller' do
      materials[3]['name'] = 'Chalcone'
      reaction = Reaction.find(tool.call(arguments)[:id])

      expect(material(reaction, 'Product').sample.name).to eq 'Chalcone'
    end

    it 'reports the reaction and every new sample as created' do
      result = tool.call(arguments)

      sample_ids = Reaction.find(result[:id]).reactions_samples.pluck(:sample_id)
      expected = [{ type: 'Reaction', id: result[:id], action: 'created' }] +
                 sample_ids.map { |id| { type: 'Sample', id: id, action: 'created' } }
      expect(tool.changes).to match_array(expected)
    end
  end

  describe 'dry run' do
    it 'previews and writes nothing' do
      dry_run = arguments.merge('dry_run' => true)
      result = nil
      expect { result = tool.call(dry_run) }
        .to not_change(Reaction, :count).and(not_change(Sample, :count))

      expect(result[:materials].map { |entry| entry[:source][:action] })
        .to eq ['split of', 'new sample', 'new sample', 'new sample']
      expect(tool.changes).to be_empty
    end
  end

  describe 'validation' do
    it 'writes nothing when a material has an invalid SMILES' do
      materials[1]['smiles'] = 'C1CC('
      invalid = arguments
      result = nil
      expect { result = call_tool(invalid) }.to not_change(Reaction, :count).and(not_change(Sample, :count))

      expect(result[:content].first[:text]).to include('materials[1].smiles: invalid SMILES')
    end

    it 'checks units, roles, references and sources together' do
      bad = [
        { 'role' => 'starting_material', 'smiles' => 'CCO', 'reference' => true,
          'amount_value' => 1, 'amount_unit' => 'cups' },
        { 'role' => 'catalyst', 'smiles' => 'CCO' },
        { 'role' => 'reactant', 'smiles' => 'CCO', 'sample_id' => stock.id, 'reference' => true },
        { 'role' => 'product', 'smiles' => 'CCO', 'equivalent' => 1 },
      ]

      expect { tool.call(arguments.merge('materials' => bad)) }.to raise_error(Mcp::ToolError) do |error|
        expect(error.message).to include(
          'materials[0].amount_unit: "cups" is not a unit', 'materials[1].role: must be one of',
          'materials[2]: give exactly one of sample_id, smiles or molfile', 'materials[3].equivalent: only applies',
          'materials: only one material can be the reference'
        )
      end
    end

    it 'rejects an unknown status and duration unit' do
      expect { tool.call(arguments.merge('status' => 'Exploded', 'duration' => { 'value' => 1, 'unit' => 'years' })) }
        .to raise_error(Mcp::ToolError, /status: must be one of.*\n.*duration.unit: must be one of/)
    end
  end

  describe 'permissions' do
    it 'refuses a sample the user cannot read and writes nothing' do
      materials[0]['sample_id'] = create(:sample).id

      expect { tool.call(arguments) }
        .to raise_error(Mcp::ToolError, /materials\[0\].sample_id: Sample \d+ not found or not readable/)
        .and(not_change(Reaction, :count))
    end

    it 'refuses a collection shared read-only' do
      shared = create(:collection, user: create(:person))
      create(:collection_share, collection: shared, shared_with: user,
                                permission_level: CollectionShare.permission_level(:read_elements))

      expect { tool.call(arguments.merge('collection_id' => shared.id)) }
        .to raise_error(Mcp::ToolError, /not found or not writable/)
        .and(not_change(Reaction, :count))
    end

    it 'refuses a source sample the agent token may not read' do
      permissions = Class.new(Mcp::Permissions) do
        def element_readable?(_element)
          false
        end
      end.new(nil)

      expect { described_class.new(user: user, permissions: permissions).call(arguments) }
        .to raise_error(Mcp::ToolError, /not readable/)
        .and(not_change(Reaction, :count))
    end
  end
end
