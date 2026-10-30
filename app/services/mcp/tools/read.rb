# frozen_string_literal: true

module Mcp
  module Tools
    # Tools that only read ELN data.
    module Read
      ALL = [
        ListCollections, ListElements, SearchElements, GetSample, GetReaction, GetResearchPlan,
        GetStructureImage, GetAnalyses, GetSafetyData, GetActionStatus, SearchText, SearchStructure,
        SearchAgentActivity, SearchAdvanced
      ].freeze
    end
  end
end
