# frozen_string_literal: true

# The agentAccess matrice, which requests to /api/v1/mcp need (cf. Mcp::AgentAccess).
module McpAgentAccessHelpers
  # A fixed id keeps the users.matrix bit in integer range: the id sequence outlives rolled-back examples.
  def create_agent_access_matrice(**attributes)
    create(:matrice, id: 1, name: Mcp::AgentAccess::MATRICE_NAME, enabled: true, **attributes)
  end
end

RSpec.shared_context 'with MCP agent access' do
  include McpAgentAccessHelpers

  # The matrix bit is set in the database; the reload lets a stubbed session user see it too.
  before do
    create_agent_access_matrice
    user.reload
  end
end
