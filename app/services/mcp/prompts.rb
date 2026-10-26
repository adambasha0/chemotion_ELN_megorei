# frozen_string_literal: true

module Mcp
  # Registry of the workflow prompts the MCP server offers.
  module Prompts
    def self.all
      [WeeklyReport, ExperimentalSection, PlanNextExperiment, SafetyCheck, RegisterSamples, NotebookCheck, PiDigest]
    end

    def self.find(name)
      all.find { |prompt| prompt.prompt_name == name }
    end
  end
end
