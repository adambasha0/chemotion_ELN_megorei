# frozen_string_literal: true

module Mcp
  module Tools
    # Read-only tools that aggregate ELN data for progress reports and analysis.
    module Analysis
      ALL = [
        SummarizeWork, CheckEntries, FindSimilarReactions, ReactionSeriesTable, DesignExperiments, AnalyzeScreen
      ].freeze
    end
  end
end
