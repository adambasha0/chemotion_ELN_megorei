# frozen_string_literal: true

module Mcp
  module Tools
    # Tools that create or change ELN data.
    module Write
      ALL = [
        CreateCollection, CreateSamples, UpdateSample, CreateReaction, UpdateReaction, CreateResearchPlan,
        AddElementsToCollection
      ].freeze
    end
  end
end
