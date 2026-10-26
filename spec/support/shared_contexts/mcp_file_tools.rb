# frozen_string_literal: true

# Fixtures and helpers shared by the specs of the MCP file tools (Mcp::Tools::Files).
RSpec.shared_context 'with mcp file tools' do
  let(:user) { create(:person) }
  let(:other_user) { create(:person) }
  let(:token) do
    user.api_tokens.create!(name: 'agent', agent_permissions: { access: 'write', collections: { mode: 'all' } })
  end
  let(:collection) { create(:collection, user: user) }
  let(:sample) { create(:sample, name: 'Product', creator: user, collections: [collection]) }
  let(:server) { Mcp::Server.new(user: user, api_token: token) }

  def call_tool(name, arguments = {}, as: server)
    as.handle('jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/call',
              'params' => { 'name' => name, 'arguments' => arguments })[:result]
  end

  def tool_data(name, arguments = {}, as: server)
    result = call_tool(name, arguments, as: as)
    raise "#{name} failed: #{result[:content].first[:text]}" if result[:isError]

    result[:structuredContent]
  end

  # @return [String, nil] the error message when the tool reported isError
  def tool_error(name, arguments = {}, as: server)
    result = call_tool(name, arguments, as: as)
    result[:content].first[:text] if result[:isError]
  end

  # A file uploaded to a request_upload URL, as the upload endpoint stores it.
  def staged_upload(fixture = 'upload.csv', owner: user, api_token: token, filename: fixture)
    Mcp::Tools::Files::StagedUpload.create!(user: owner, api_token_id: api_token&.id, filename: filename,
                                            path: Rails.root.join('spec/fixtures', fixture))
  end

  def analyses_of(element)
    element.reload.container.analyses.to_a
  end
end
