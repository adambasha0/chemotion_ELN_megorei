# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Write::UpdateReaction do
  subject(:tool) { described_class.new(user: user) }

  let(:user) { create(:person) }
  let(:collection) { create(:collection, user: user) }
  let(:reaction) do
    result = Mcp::Tools::Write::CreateReaction.new(user: user).call(
      'collection_id' => collection.id, 'name' => 'Base', 'status' => 'Planned',
      'materials' => [
        { 'role' => 'starting_material', 'smiles' => 'CCO', 'amount_value' => 1, 'amount_unit' => 'mmol',
          'reference' => true },
      ]
    )
    Reaction.find(result[:id])
  end

  def call_tool(arguments)
    Mcp::Server.new(user: user).handle(
      'jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/call',
      'params' => { 'name' => 'update_reaction', 'arguments' => arguments }
    )[:result]
  end

  before do
    allow(RdkitExtensionService).to receive(:smiles_to_ctab).and_return(nil)
    allow(Chemotion::PubchemService).to receive(:molfile_from_smiles).and_return(nil)
  end

  it 'changes the given fields only' do
    result = call_tool('id' => reaction.id, 'status' => 'Running', 'observation' => 'Turned yellow.')

    expect(result).to include(isError: false,
                              structuredContent: include(status: 'Running', observation: 'Turned yellow.'))
    expect(reaction.reload).to have_attributes(
      name: 'Base', status: 'Running', observation: { 'ops' => [{ 'insert' => "Turned yellow.\n" }] },
    )
  end

  it 'adds materials and keeps the existing ones' do
    starting_sample_id = reaction.reactions_samples.first.sample_id
    tool.call('id' => reaction.id, 'add_materials' => [
                { 'role' => 'reactant', 'smiles' => 'O=Cc1ccccc1', 'amount_value' => 3, 'amount_unit' => 'mmol' },
              ])

    links = reaction.reactions_samples.reload
    expect(links.map(&:sample_id)).to include(starting_sample_id)
    expect(links.find_by(type: 'ReactionsReactantSample')).to have_attributes(equivalent: 3.0, position: 0)
  end

  it 'reports the reaction as updated and the new sample as created' do
    reaction
    tool.call('id' => reaction.id, 'add_materials' => [{ 'role' => 'product', 'smiles' => 'CC=O' }])

    product = reaction.reactions_samples.find_by!(type: 'ReactionsProductSample').sample
    expect(tool.changes).to contain_exactly(
      { type: 'Reaction', id: reaction.id, action: 'updated' }, { type: 'Sample', id: product.id, action: 'created' }
    )
  end

  it 'refuses a second reference material' do
    expect do
      tool.call('id' => reaction.id,
                'add_materials' => [{ 'role' => 'reactant', 'smiles' => 'CC', 'reference' => true }])
    end.to raise_error(Mcp::ToolError, /already has a reference material/)
  end

  it 'needs a change' do
    expect { tool.call('id' => reaction.id) }.to raise_error(Mcp::ToolError, /give a field to change/)
  end

  describe 'permissions' do
    it "refuses another user's reaction" do
      other = create(:reaction)

      expect { tool.call('id' => other.id, 'name' => 'Mine') }
        .to raise_error(Mcp::ToolError, "Reaction #{other.id} not found or not writable")
      expect(other.reload.name).not_to eq 'Mine'
    end

    it 'refuses a reaction the agent token may not write' do
      permissions = Class.new(Mcp::Permissions) do
        def element_writable?(_element)
          false
        end
      end.new(nil)

      expect { described_class.new(user: user, permissions: permissions).call('id' => reaction.id, 'name' => 'X') }
        .to raise_error(Mcp::ToolError, /not writable/)
      expect(reaction.reload.name).to eq 'Base'
    end
  end
end
