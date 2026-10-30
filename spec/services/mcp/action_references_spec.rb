# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::ActionReferences do
  def refs(tool_name: 'get_sample', arguments: {}, record_changes: [], proposal_preview: nil)
    action = AgentAction.new(tool_name: tool_name, arguments: arguments, record_changes: record_changes,
                             proposal_preview: proposal_preview)
    described_class.of(action)&.map(&:to_a)
  end

  it 'reads the records of the changes and of a proposal, with their collections' do
    changes = [{ 'type' => 'Sample', 'id' => 3, 'action' => 'created', 'collection_id' => 9 }]
    preview = { 'changes' => [{ 'type' => 'Reaction', 'id' => 4, 'action' => 'updated' }] }
    expect(refs(record_changes: changes, proposal_preview: preview))
      .to eq [['Sample', 3, true], ['Collection', 9, false], ['Reaction', 4, false]]
  end

  it 'reads ids from the argument keys, nested ones included, and ids given as strings' do
    arguments = { 'collection_id' => '9', 'materials' => [{ 'sample_id' => 3 }], 'reaction_ids' => [4, 5] }
    expect(refs(tool_name: 'create_reaction', arguments: arguments))
      .to eq [['Collection', 9, false], ['Sample', 3, false], ['Reaction', 4, false], ['Reaction', 5, false]]
  end

  it "places an id by the element_type beside it, else by the tool's own type" do
    expect([refs(tool_name: 'add_comment', arguments: { 'element_type' => 'research_plan', 'id' => 2 }),
            refs(tool_name: 'get_reaction', arguments: { 'id' => 2 }),
            refs(tool_name: 'get_structure_image', arguments: { 'element_type' => 'molecule', 'id' => 2 })])
      .to eq [[['ResearchPlan', 2, false]], [['Reaction', 2, false]], [['Molecule', 2, false]]]
  end

  it 'ignores ids that name no lab record and values that are no id' do
    expect(refs(arguments: { 'before_id' => 5, 'upload_id' => 'abc', 'collection_id' => 'all' })).to eq []
  end

  it 'cannot place an unknown id key, an id of another element type, or an id with no type' do
    expect([refs(arguments: { 'wellplate_id' => 1 }),
            refs(tool_name: 'add_comment', arguments: { 'element_type' => 'wellplate', 'id' => 1 }),
            refs(tool_name: 'search_text', arguments: { 'items' => [{ 'id' => 1 }] }),
            refs(record_changes: [{ 'type' => 'Sample' }])]).to eq [nil, nil, nil, nil]
  end
end
