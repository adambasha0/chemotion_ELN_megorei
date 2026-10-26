# frozen_string_literal: true

# Admin opt-in for AI agents on the MCP endpoint (Mcp::AgentAccess); off until enabled under Admin > UI features.
class MatriceAgentAccess < ActiveRecord::Migration[6.1]
  def up
    return if Matrice.with_deleted.exists?(name: 'agentAccess')

    Matrice.create!(
      name: 'agentAccess',
      enabled: false,
      label: 'AI agent access (MCP)',
      include_ids: [],
      exclude_ids: [],
      configs: {},
    )
  end

  def down
    Matrice.with_deleted.find_by(name: 'agentAccess')&.really_destroy!
  end
end
