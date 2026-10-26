# frozen_string_literal: true

module Mcp
  # Raised by a tool for an expected failure; reported to the model as an isError tool result.
  class ToolError < StandardError; end
end
