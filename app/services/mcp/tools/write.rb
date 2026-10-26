# frozen_string_literal: true

module Mcp
  module Tools
    # Tools that create or change ELN data, and calculate_stoichiometry, which shares their parsing but writes nothing.
    module Write
      ALL = [
        CreateCollection, CreateSamples, UpdateSample, CreateReaction, UpdateReaction, CreateResearchPlan,
        AddElementsToCollection, CalculateStoichiometry, ScaleReaction, AddComment, AppendObservation
      ].freeze
    end
  end
end
