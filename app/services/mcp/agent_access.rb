# frozen_string_literal: true

module Mcp
  # Admin opt-in for AI agents: the agentAccess matrice (Admin > UI features), off by default, gates the MCP endpoint
  # for every kind of credential. The action log and token management stay available without it.
  module AgentAccess
    MATRICE_NAME = 'agentAccess'
    # JSON-RPC implementation-defined server error range: -32000 to -32099.
    ERROR_CODE = -32_001
    DENIED_MESSAGE = 'AI agent access (MCP) is not enabled for your account. An administrator must enable ' \
                     'agentAccess under UI features in the administration before AI agents can connect.'

    def self.enabled?(user)
      user.matrix_check_by_name(MATRICE_NAME)
    end

    # @return [Hash] the JSON-RPC error body sent with HTTP 403
    def self.denied_response
      { jsonrpc: '2.0', id: nil, error: { code: ERROR_CODE, message: DENIED_MESSAGE } }
    end
  end
end
