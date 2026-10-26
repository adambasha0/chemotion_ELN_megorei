# frozen_string_literal: true

module Mcp
  # Registry of the tools the MCP server exposes.
  module Tools
    def self.all
      Read::ALL + Analysis::ALL + Write::ALL + Doe::ALL + Files::ALL + SampleImport::ALL
    end

    def self.find(name)
      all.find { |tool| tool.tool_name == name }
    end
  end
end
