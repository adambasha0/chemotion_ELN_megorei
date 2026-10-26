# frozen_string_literal: true

# Fixtures and helpers shared by the MCP read tool specs.
RSpec.shared_context 'with mcp read tools' do
  let(:user) { create(:person) }
  let(:other_user) { create(:person) }
  let(:server) { Mcp::Server.new(user: user) }
  let(:own_collection) { create(:collection, user: user, label: 'Own project') }
  let(:foreign_collection) { create(:collection, user: other_user, label: 'Foreign project') }

  # Runs a tool through the JSON-RPC dispatcher, as an MCP client would, and returns the raw tool result.
  def call_tool(name, arguments = {}, as: server)
    response = as.handle(
      'jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/call',
      'params' => { 'name' => name, 'arguments' => arguments }
    )
    response.fetch(:result)
  end

  def tool_data(name, arguments = {}, as: server)
    result = call_tool(name, arguments, as: as)
    raise "#{name} failed: #{result[:content].first[:text]}" if result[:isError]

    JSON.parse(result[:content].first[:text], symbolize_names: true)
  end

  # @return [String, nil] the error message when the tool reported isError
  def tool_error(name, arguments = {}, as: server)
    result = call_tool(name, arguments, as: as)
    result[:content].first[:text] if result[:isError]
  end

  # @param detail [Hash] sample:, reaction:, research_plan: detail levels (default 10)
  def share(collection, with: user, permission: 0, **detail)
    levels = { sample: 10, reaction: 10, research_plan: 10 }.merge(detail)
    create(
      :collection_share, collection: collection, shared_with: with, permission_level: permission,
                         sample_detail_level: levels[:sample], reaction_detail_level: levels[:reaction],
                         researchplan_detail_level: levels[:research_plan]
    )
  end

  # Permissions that allow only +collection_ids+, as a restricted agent token would.
  def restricted_to(*collection_ids)
    Mcp::Permissions.unrestricted.tap do |permissions|
      allow(permissions).to receive(:readable_collection_ids) { |ids| ids & collection_ids }
      allow(permissions).to receive(:collection_readable?) { |collection| collection_ids.include?(collection.id) }
      allow(permissions).to receive(:element_readable?) do |element|
        element.collections.exists?(id: collection_ids)
      end
    end
  end
end
