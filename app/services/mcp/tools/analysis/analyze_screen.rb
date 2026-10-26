# frozen_string_literal: true

module Mcp
  module Tools
    module Analysis
      # Fits the yields of a reaction's variations to its factors and suggests where to look next.
      class AnalyzeScreen < AnalysisTool
        MAX_LISTED = 30
        YIELD_SOURCE = 'Yields are the values the ELN variations table stored for each row (the product mass ' \
                       'entered, relative to the reference material, capped at 100 %). Rows without a yield or ' \
                       'with 0 % and no product mass count as not yet run.'
        NEXT_NOTE = 'Ranges are centered on the predicted optimum with half the tested width; at an edge of the ' \
                    'tested range they reach beyond it, so those runs test an extrapolation.'

        tool 'analyze_screen',
             description: <<~TEXT.squish,
               Analyze a reaction's variations (e.g. a screen written by create_variation_screen): the yield of one
               product against the factors, by least squares on coded factors. Returns effect estimates with standard
               errors and p-values, R² and adjusted R², residual diagnostics (studentized residuals, Durbin-Watson in
               variation order, lack of fit when settings are replicated), the best observed run, and the
               model-predicted optimum searched within the tested ranges only. Interaction and quadratic terms enter
               only with at least 3 runs more than parameters; with too few runs no model is fitted and the reason
               is given. factors default to every temperature, duration, equivalents, reference amount and solvent
               volume that varies. next_design proposes the next screen around the optimum with the same generator
               as design_experiments.
             TEXT
             input_schema: {
               properties: {
                 reaction_id: { type: 'integer' },
                 factors: { type: 'array', maxItems: Doe::Factors::MAX_FACTORS, items: Doe::Factors::SCHEMA },
                 product_id: { type: 'integer', description: 'Sample id of the product; default: the first product' },
                 variation_ids: { type: 'array', items: { type: 'integer' }, maxItems: 200,
                                  description: 'Rows to analyze (variation ids); default: all' },
                 model: { type: 'string', enum: Doe::ScreenFit::MODELS, default: 'auto' },
                 next_design: { type: 'string', enum: Doe::Planner::TYPES },
                 next_max_runs: { type: 'integer', minimum: 2, maximum: Doe::Planner::MAX_RUNS,
                                  default: Doe::Planner::DEFAULT_MAX_RUNS },
                 seed: { type: 'integer', minimum: 0, default: 1 },
               },
               required: %w[reaction_id],
             }

        def call(arguments)
          @reaction = full_detail_reaction!(id_arg!(arguments, 'reaction_id'))
          @scheme = screenable_scheme!(@reaction)
          @product = product!(arguments['product_id'])
          @rows = rows(arguments['variation_ids'])
          @recorded = @rows.select { |row| response(row) }
          @factors = arguments['factors'] ? Doe::Factors.new(@scheme).parse!(arguments['factors']) : automatic_factors
          @observations, @incomplete = observations
          @fit = Doe::ScreenFit.new(@factors, @observations, model: enum_arg(arguments, 'model', Doe::ScreenFit::MODELS))
          prune(summary.merge(model_part(arguments)))
        end

        private

        def product!(id)
          products = @scheme.of('products')
          raise ToolError, "Reaction #{@reaction.id} has no product" if products.empty?
          return products.first if id.nil?

          products.find { |link| link.sample_id == Integer(id.to_s, exception: false) } ||
            raise(ToolError, "Sample #{id} is not a product of reaction #{@reaction.id}")
        end

        def rows(ids)
          rows = @reaction.variations
          raise ToolError, "Reaction #{@reaction.id} has no variations" if rows.empty?
          return rows if ids.nil?

          wanted = Array(ids).map(&:to_i)
          rows.select { |row| wanted.include?(row['id'].to_i) }.presence ||
            raise(ToolError, "None of the variation_ids are rows of reaction #{@reaction.id}")
        end

        # @return [Float, nil] the stored yield in %, nil when the row has no result
        def response(row)
          cell = row.dig('products', @product.sample_id.to_s)
          value = Units.number(cell&.dig('yield', 'value'))
          return nil if value.nil? || cell.dig('aux', 'gasType') == 'gas'
          return nil if value.zero? && !Units.number(cell.dig('mass', 'value')).to_f.positive?

          value
        end

        # Every parameter a screen can vary that has a value in each row with a yield and differs between them.
        def automatic_factors
          candidates = %w[temperature duration].map { |parameter| Doe::Factor.new(@scheme, parameter) }
          @scheme.links.each do |link|
            parameter = automatic_parameter(link)
            candidates << Doe::Factor.new(@scheme, parameter, link) if parameter
          end
          candidates.select do |factor|
            values = @recorded.map { |row| factor.read(row) }
            values.all? && values.uniq.size > 1
          end
        end

        def automatic_parameter(link)
          case @scheme.group(link)
          when 'solvents' then 'volume'
          when 'startingMaterials', 'reactants' then link.reference ? 'amount' : 'equivalents'
          end
        end

        def observations
          complete, incomplete = @recorded.partition { |row| @factors.all? { |factor| factor.read(row) } }
          observations = complete.map do |row|
            Doe::ScreenFit::Observation.new(
              id: row['id'], label: "#{@reaction.short_label}-#{row['id']}",
              settings: @factors.map { |factor| factor.read(row) }, response: response(row)
            )
          end
          [observations, incomplete.pluck('id')]
        end

        def summary
          {
            reaction: reaction_reference(@reaction), yield_source: YIELD_SOURCE,
            response: "#{@scheme.name(@product)} [#{@product.sample_id}] yield (%)",
            runs: { rows: @rows.size, with_yield: @recorded.size, used: @observations.size,
                    without_yield: (@rows - @recorded).pluck('id').first(MAX_LISTED),
                    missing_factor_values: @incomplete.first(MAX_LISTED) },
            factors: @fit.codings.map do |factor, coding|
              { key: factor.key, tested_min: round(coding.low), tested_max: round(coding.high) }
            end,
            constant_factors: @fit.constant.map(&:key), best_observed: best
          }
        end

        def best
          run = @observations.max_by(&:response)
          return nil unless run

          settings = @factors.each_with_index.to_h { |factor, index| [factor.key, round(run.settings[index])] }
          { variation_id: run.id, label: run.label, yield_percent: run.response.round(1), settings: settings }
        end

        def model_part(arguments)
          reason = @fit.refusal
          return { model: { fitted: false, reason: reason } } if reason

          part = { model: @fit.to_h, predicted_optimum: @fit.optimum }
          part[:next_design] = next_design(arguments) if arguments['next_design']
          part
        end

        def next_design(arguments)
          domains = @fit.active.zip(@fit.optimum_values).map do |factor, center|
            half = @fit.codings[factor].half / 2
            Doe::Domain.new(factor, min: round(lower_bound(factor, center, half)), max: round(center + half))
          end
          type = enum_arg(arguments, 'next_design', Doe::Planner::TYPES)
          options = { type: type, seed: bounded_integer(arguments, 'seed', default: 1, range: 0..(2**31)),
                      max_runs: bounded_integer(arguments, 'next_max_runs', default: Doe::Planner::DEFAULT_MAX_RUNS,
                                                                            range: 2..Doe::Planner::MAX_RUNS) }
          plan(domains, options).merge(note: NEXT_NOTE)
        rescue ToolError => e
          { error: e.message }
        end

        # Center points check curvature when the budget allows them.
        def plan(domains, options)
          center = %w[full_factorial fractional_factorial].include?(options[:type]) ? 3 : 0
          Doe::Planner.new(@scheme, domains, **options, center_points: center).to_h
        rescue ToolError
          raise if center.zero?

          Doe::Planner.new(@scheme, domains, **options).to_h
        end

        # Amounts, equivalents, volumes and durations stay positive; temperatures above absolute zero.
        def lower_bound(factor, center, half)
          low = center - half
          return [low, Doe::Feasibility::ABSOLUTE_ZERO].max if factor.parameter == 'temperature'

          low.positive? ? low : center / 2
        end

        def round(value)
          Units.round_sig(value, 4)
        end
      end
    end
  end
end
