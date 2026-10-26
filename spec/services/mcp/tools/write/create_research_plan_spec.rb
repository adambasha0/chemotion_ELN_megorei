# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Write::CreateResearchPlan do
  subject(:tool) { described_class.new(user: user) }

  let!(:user) { create(:person) }
  let(:collection) { create(:collection, user: user) }

  def call_tool(arguments)
    Mcp::Server.new(user: user).handle(
      'jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/call',
      'params' => { 'name' => 'create_research_plan', 'arguments' => arguments }
    )[:result]
  end

  it 'creates the plan with the text as a rich text field' do
    result = call_tool('collection_id' => collection.id, 'name' => 'Plan A', 'text' => "Step 1\nStep 2")

    research_plan = ResearchPlan.find(result[:structuredContent][:id])
    expect(research_plan.body).to match [
      include('type' => 'richtext', 'title' => 'Text', 'value' => { 'ops' => [{ 'insert' => "Step 1\nStep 2\n" }] }),
    ]
    expect(research_plan).to have_attributes(name: 'Plan A', created_by: user.id)
  end

  it 'files the plan in the collection and the All collection with an analyses container' do
    result = tool.call('collection_id' => collection.id, 'name' => 'Plan B')

    research_plan = ResearchPlan.find(result[:id])
    expect(research_plan.collections).to contain_exactly(collection, Collection.get_all_collection_for_user(user.id))
    expect(research_plan.container.children.map(&:container_type)).to eq ['analyses']
    expect(tool.changes).to eq [{ type: 'ResearchPlan', id: research_plan.id, action: 'created' }]
  end

  it "refuses another user's collection and writes nothing" do
    other = create(:collection)

    expect { tool.call('collection_id' => other.id, 'name' => 'Plan C') }
      .to raise_error(Mcp::ToolError, /not found or not writable/)
      .and(not_change(ResearchPlan, :count))
  end

  it 'requires a name' do
    expect { tool.call('collection_id' => collection.id) }.to raise_error(Mcp::ToolError, /name: is required/)
  end
end
