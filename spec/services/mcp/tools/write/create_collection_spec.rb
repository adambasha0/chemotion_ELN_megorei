# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Write::CreateCollection do
  subject(:tool) { described_class.new(user: user) }

  let!(:user) { create(:person) }

  def call_tool(arguments)
    Mcp::Server.new(user: user).handle(
      'jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/call',
      'params' => { 'name' => 'create_collection', 'arguments' => arguments }
    )[:result]
  end

  it 'creates a top-level collection of the user' do
    result = call_tool('label' => 'MCP batch')

    collection = Collection.find(result[:structuredContent][:id])
    expect(collection).to have_attributes(label: 'MCP batch', user_id: user.id, is_locked: false)
    expect(collection.parent).to be_nil
  end

  it 'nests under an own collection and reports the new collection as created' do
    parent = create(:collection, user: user)
    result = tool.call('label' => 'Child', 'parent_id' => parent.id)

    expect(Collection.find(result[:id]).parent).to eq parent
    expect(tool.changes).to eq [{ type: 'Collection', id: result[:id], action: 'created' }]
  end

  it "refuses another user's collection as parent" do
    parent = create(:collection)

    expect { tool.call('label' => 'Child', 'parent_id' => parent.id) }
      .to raise_error(Mcp::ToolError, /not found or not writable/)
      .and(not_change(Collection, :count))
  end

  it 'refuses a parent the user may add to but does not own' do
    parent = create(:collection)
    create(:collection_share, collection: parent, shared_with: user)

    expect { tool.call('label' => 'Child', 'parent_id' => parent.id) }
      .to raise_error(Mcp::ToolError, /not one of your own collections/)
  end

  it 'refuses the locked All collection as parent' do
    all = Collection.get_all_collection_for_user(user.id)

    expect { tool.call('label' => 'Child', 'parent_id' => all.id) }.to raise_error(Mcp::ToolError, /locked/)
  end

  it 'refuses when the agent token may not create collections' do
    permissions = Class.new(Mcp::Permissions) do
      def create_collections_allowed?
        false
      end
    end.new(nil)

    expect { described_class.new(user: user, permissions: permissions).call('label' => 'Nope') }
      .to raise_error(Mcp::ToolError, /may not create collections/)
      .and(not_change(Collection, :count))
  end

  it 'requires a label' do
    result = call_tool('label' => ' ')

    expect(result).to include(isError: true)
    expect(result[:content].first[:text]).to include('label: must not be blank')
  end
end
