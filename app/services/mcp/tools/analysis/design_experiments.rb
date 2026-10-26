# frozen_string_literal: true

module Mcp
  module Tools
    module Analysis
      # Plans a Design of Experiments screen on a reaction. The design is computed here; nothing is written.
      class DesignExperiments < AnalysisTool
        tool 'design_experiments',
             description: <<~TEXT.squish,
               Design a screen of runs for a reaction (Design of Experiments). The server computes the design; you
               choose factors and levels and explain the result. Factors: temperature (°C), duration (h), equivalents
               or amount (mmol) of a starting material or reactant, volume (ml) of a solvent; each with levels or a
               range (min, max, n_levels). Designs: full_factorial; fractional_factorial (2 levels, 3 or more factors;
               reports resolution, generators and aliases); latin_hypercube (seeded maximin sampling of the ranges);
               one_factor_at_a_time (from the reaction's own values). Returns the run table in a seeded random run
               order (same arguments, same table), the design's properties and coverage, feasibility warnings
               (solvent boiling and melting points, equivalents, amounts) and the variations-table column each factor
               maps to. Writes nothing: pass factors and runs to create_variation_screen to add them as variations.
             TEXT
             input_schema: {
               properties: {
                 reaction_id: { type: 'integer', description: 'The reaction to vary' },
                 factors: { type: 'array', minItems: 1, maxItems: Doe::Factors::MAX_FACTORS,
                            items: Doe::Domain::SCHEMA },
                 design: { type: 'string', enum: Doe::Planner::TYPES },
                 max_runs: { type: 'integer', minimum: 2, maximum: Doe::Planner::MAX_RUNS,
                             default: Doe::Planner::DEFAULT_MAX_RUNS,
                             description: 'Most runs in total, replicates and center points included' },
                 replicates: { type: 'integer', minimum: 1, maximum: Doe::Planner::MAX_REPLICATES, default: 1 },
                 center_points: { type: 'integer', minimum: 0, maximum: 10, default: 0,
                                  description: 'Runs at the middle of every range, to see curvature and pure error' },
                 runs: { type: 'integer', minimum: 2, maximum: Doe::Planner::MAX_RUNS,
                         description: 'latin_hypercube: runs per replicate (default: as many as max_runs allows)' },
                 min_resolution: {
                   type: 'integer', minimum: 3, maximum: 5,
                   description: 'fractional_factorial: lowest acceptable resolution. Default: the smallest design of ' \
                                'resolution IV or more within max_runs, else the best that fits'
                 },
                 seed: { type: 'integer', minimum: 0, default: 1, description: 'Seeds the run order and sampling' },
               },
               required: %w[reaction_id factors design],
             }

        def call(arguments)
          reaction = full_detail_reaction!(id_arg!(arguments, 'reaction_id'))
          scheme = screenable_scheme!(reaction)
          plan = Doe::Planner.new(scheme, domains(scheme, arguments['factors']), **options(arguments)).to_h
          prune({ reaction: reaction_reference(reaction) }.merge(plan).merge(
                  next_step: 'Check the warnings, then pass factors and runs to create_variation_screen.',
                ))
        end

        private

        def domains(scheme, specs)
          factors = Doe::Factors.new(scheme).parse!(specs)
          factors.zip(specs).each_with_index.map do |(factor, spec), index|
            Doe::Domain.parse(factor, spec, "factors[#{index}]")
          end
        end

        def options(arguments)
          {
            type: enum_arg(arguments, 'design', Doe::Planner::TYPES),
            max_runs: bounded_integer(arguments, 'max_runs', default: Doe::Planner::DEFAULT_MAX_RUNS,
                                                             range: 2..Doe::Planner::MAX_RUNS),
            replicates: bounded_integer(arguments, 'replicates', default: 1, range: 1..Doe::Planner::MAX_REPLICATES),
            center_points: bounded_integer(arguments, 'center_points', default: 0, range: 0..10),
            runs: arguments['runs'] && bounded_integer(arguments, 'runs', default: nil, range: 2..Doe::Planner::MAX_RUNS),
            min_resolution: arguments['min_resolution'] &&
              bounded_integer(arguments, 'min_resolution', default: nil, range: 3..5),
            seed: bounded_integer(arguments, 'seed', default: 1, range: 0..(2**31)),
          }
        end
      end
    end
  end
end
