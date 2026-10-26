# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Read::GetResearchPlan do
  include_context 'with mcp read tools'

  let(:body) do
    [
      { 'id' => 'a', 'type' => 'richtext',
        'value' => { 'ops' => [{ 'insert' => 'Heat to reflux' }, { 'insert' => "\n" }] } },
      { 'id' => 'b', 'type' => 'sample', 'value' => { 'sample_id' => 42 } },
    ]
  end
  let(:plan) { create(:research_plan, name: 'Scale-up', body: body, creator: user, collections: [own_collection]) }

  it 'returns the plan with its body as readable fields' do
    data = tool_data('get_research_plan', 'id' => plan.id)

    expect(data).to include(id: plan.id, name: 'Scale-up', short_label: plan.short_label,
                            created_at: plan.created_at.iso8601)
    expect(data[:body]).to eq [{ type: 'text', text: 'Heat to reflux' }, { type: 'sample', id: 42 }]
  end

  describe 'permissions' do
    let(:foreign_plan) { create(:research_plan, creator: other_user, collections: [foreign_collection]) }

    it 'refuses a plan of another user' do
      expect(tool_error('get_research_plan', 'id' => foreign_plan.id)).to include('not found or not readable')
    end

    it 'refuses a plan shared with a restricted detail level' do
      share(foreign_collection, research_plan: 5)

      expect(tool_error('get_research_plan', 'id' => foreign_plan.id)).to include('restricted detail level')
    end

    it 'returns a plan shared at full detail' do
      share(foreign_collection)

      expect(tool_data('get_research_plan', 'id' => foreign_plan.id)).to include(id: foreign_plan.id)
    end

    it 'refuses a plan outside the collections a restricted agent token allows' do
      other = create(:collection, user: user)
      tool = described_class.new(user: user, permissions: restricted_to(other.id))

      expect { tool.call('id' => plan.id) }.to raise_error(Mcp::ToolError, /not found or not readable/)
    end
  end
end
