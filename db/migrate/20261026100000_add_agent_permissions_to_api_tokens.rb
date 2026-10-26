# frozen_string_literal: true

# NULL keeps a token classic (whole REST API); a config makes it an MCP-only agent token.
class AddAgentPermissionsToApiTokens < ActiveRecord::Migration[6.1]
  def change
    add_column :api_tokens, :agent_permissions, :jsonb
  end
end
