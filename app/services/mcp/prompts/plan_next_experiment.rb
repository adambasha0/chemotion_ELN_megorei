# frozen_string_literal: true

module Mcp
  module Prompts
    # Analyse a reaction series and propose the next experiments.
    class PlanNextExperiment < Prompt
      prompt 'plan_next_experiment',
             description: 'Analyse a reaction series (and similar earlier work) and propose the next experiments.',
             arguments: [
               { name: 'reaction_ids', description: 'Comma-separated reaction ids of the series', required: false },
               { name: 'collection_id', description: 'Or: a collection holding the series', required: false },
               { name: 'goal', description: 'e.g. maximise yield, lower catalyst loading', required: false },
             ]

      private

      def text(arguments)
        series = arguments['reaction_ids'].presence ? "reactions #{arguments['reaction_ids']}" : scope_line(arguments)
        <<~TEXT
          Help me plan the next experiments for #{series}. Goal: #{arguments['goal'].presence || 'improve the yield'}.

          1. Call reaction_series_table for the series.
          2. Call find_similar_reactions with the target product's SMILES to include my related earlier work.
          3. Analyse which parameters varied and how the yield responded. State n for every claim, flag outliers
             and data gaps, and do not over-interpret small series (n < 5).
          4. Propose 2-4 next experiments as a table: the change versus the best run, the rationale citing short
             labels, the expected outcome and the risk. Include a replicate if the best result is a single run.
          5. Call get_safety_data for any new reagent you propose and flag notable hazards.
          6. Ask me which ones to set up. Only after I confirm, create them with create_reaction, dry_run first.
        TEXT
      end
    end
  end
end
