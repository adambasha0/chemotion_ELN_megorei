# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Write::UpdateSample do
  subject(:tool) { described_class.new(user: user) }

  let(:user) { create(:person) }
  let(:collection) { create(:collection, user: user) }
  let(:sample) { create(:sample, creator: user, collections: [collection], name: 'Old', metrics: 'mmmm') }

  def call_tool(arguments)
    Mcp::Server.new(user: user).handle(
      'jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/call',
      'params' => { 'name' => 'update_sample', 'arguments' => arguments }
    )[:result]
  end

  it 'changes only the given fields and reports the sample as updated' do
    result = call_tool('id' => sample.id, 'name' => 'New', 'real_amount_value' => 1.5, 'real_amount_unit' => 'g')

    expect(result).to include(isError: false, structuredContent: include(name: 'New'))
    expect(sample.reload).to have_attributes(
      name: 'New', real_amount_value: 1.5, real_amount_unit: 'g', metrics: 'nmmm', target_amount_value: 1.0,
    )
  end

  it 'reports the sample as updated' do
    tool.call('id' => sample.id, 'location' => 'Freezer')

    expect(tool.changes).to eq [{ type: 'Sample', id: sample.id, action: 'updated' }]
  end

  it 'also reports the reaction rows its callbacks recompute' do
    reaction = create(:reaction, creator: user, collections: [collection])
    create(:reactions_starting_material_sample, reaction: reaction, sample: sample, reference: true)
    other = create(:reactions_reactant_sample, reaction: reaction, equivalent: 1.0,
                                               sample: create(:sample, creator: user, molecule: sample.molecule))
    tool.call('id' => sample.id, 'target_amount_value' => 2, 'target_amount_unit' => 'g')

    expect(other.reload.equivalent).to be_within(1e-6).of(0.5)
    expect(tool.changes).to include({ type: 'ReactionsSample', id: other.id, action: 'updated' })
  end

  it 'converts a volume to litres and keeps the display prefix' do
    tool.call('id' => sample.id, 'target_amount_value' => 5, 'target_amount_unit' => 'ml')

    expect(sample.reload).to have_attributes(target_amount_value: 0.005, target_amount_unit: 'l', metrics: 'mmmm')
  end

  it 'writes nothing on an invalid field' do
    expect { tool.call('id' => sample.id, 'name' => 'New', 'purity' => 1.2) }
      .to raise_error(Mcp::ToolError, /purity: must be between 0 and 1/)
    expect(sample.reload.name).to eq 'Old'
  end

  it 'needs at least one field' do
    expect { tool.call('id' => sample.id) }.to raise_error(Mcp::ToolError, /at least one field/)
  end

  it 'does not change the structure' do
    expect { tool.call('id' => sample.id, 'smiles' => 'CCO') }.to raise_error(Mcp::ToolError, /smiles: unknown field/)
  end

  describe 'permissions' do
    it "refuses another user's sample with the same message as a missing one" do
      other = create(:sample)

      expect { tool.call('id' => other.id, 'name' => 'Mine') }
        .to raise_error(Mcp::ToolError, "Sample #{other.id} not found or not writable")
      expect { tool.call('id' => 0, 'name' => 'Mine') }.to raise_error(Mcp::ToolError, /must be a positive integer/)
    end

    it 'refuses a sample shared read-only' do
      shared = create(:collection, user: create(:person))
      other = create(:sample, collections: [shared], name: 'Theirs')
      create(:collection_share, collection: shared, shared_with: user,
                                permission_level: CollectionShare.permission_level(:read_elements))

      expect { tool.call('id' => other.id, 'name' => 'Mine') }.to raise_error(Mcp::ToolError, /not writable/)
      expect(other.reload.name).to eq 'Theirs'
    end

    it 'refuses a sample the agent token may not write' do
      permissions = Class.new(Mcp::Permissions) do
        def element_writable?(_element)
          false
        end
      end.new(nil)

      expect { described_class.new(user: user, permissions: permissions).call('id' => sample.id, 'name' => 'New') }
        .to raise_error(Mcp::ToolError, /not writable/)
      expect(sample.reload.name).to eq 'Old'
    end
  end
end
