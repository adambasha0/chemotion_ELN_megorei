# frozen_string_literal: true

module Mcp
  module Tools
    module Doe
      # Fits a linear model of a response (yield, %) to the factors of screened runs and finds the predicted optimum
      # within the tested ranges. Interaction and quadratic terms enter only with enough runs to judge them.
      class ScreenFit
        MODELS = %w[auto main_effects interactions quadratic].freeze
        MIN_RESIDUAL_DF = 2
        # Runs beyond the parameter count that interaction or quadratic terms need.
        EXTRA_RUNS = 3
        FLAGGED = 2.0
        CODING = 'Coefficients are in yield % per coded unit (-1 = lowest, +1 = highest tested value of the factor); ' \
                 'the intercept is the predicted yield at the center of the tested ranges; effect = 2 x coefficient, ' \
                 'the change from the lowest to the highest tested value.'

        Observation = Struct.new(:id, :label, :settings, :response, keyword_init: true)
        Coding = Struct.new(:low, :high) do
          def center
            (low + high) / 2.0
          end

          def half
            (high - low) / 2.0
          end

          def code(value)
            (value - center) / half
          end

          def decode(coded)
            center + (coded * half)
          end
        end

        attr_reader :active, :constant

        # @param factors [Array<Factor>]
        # @param observations [Array<Observation>] runs with a recorded response and every factor value
        def initialize(factors, observations, model: 'auto')
          @observations = observations
          @model_choice = model
          varying = factors.each_index.select { |index| observations.map { |run| run.settings[index] }.uniq.size > 1 }
          @active = varying.map { |index| factors[index] }
          @constant = factors - @active
          @columns = varying
          @codings = varying.map do |index|
            values = observations.map { |run| run.settings[index] }
            Coding.new(values.min, values.max)
          end
        end

        def n
          @observations.size
        end

        # @return [String, nil] why no model is fitted
        def refusal
          return 'no factor varies between the runs with a yield' if active.empty?

          needed = parameters(main_terms) + MIN_RESIDUAL_DF
          return too_few_runs(needed) if n < needed

          too_few(unfitted) if unfitted.df < MIN_RESIDUAL_DF
        rescue ToolError => e
          e.message
        end

        def model
          @model ||= unfitted.fit
        end

        # @return [Hash] the fit, its diagnostics and the predicted optimum
        def to_h
          {
            terms: description, n: n, parameters: model.parameters, residual_df: model.df,
            r_squared: model.r_squared&.round(3), adjusted_r_squared: model.adjusted_r_squared&.round(3),
            residual_sd: Math.sqrt(model.mse).round(2), coding: CODING,
            intercept: coefficient_entry(0), effects: effects, not_estimable: model.aliased.map(&:name),
            diagnostics: diagnostics
          }
        end

        # @return [Hash] the predicted best settings within the tested ranges
        def optimum
          search.to_h
        end

        # The predicted optimum in natural units, per active factor.
        def optimum_values
          search.values
        end

        def codings
          active.zip(@codings).to_h
        end

        private

        def coded
          @coded ||= @observations.map do |run|
            @columns.each_with_index.map { |column, index| @codings[index].code(run.settings[column]) }
          end
        end

        def response
          @observations.map(&:response)
        end

        def parameters(terms)
          terms.size + 1
        end

        def main_terms
          active.each_index.map { |index| LinearModel::Term.new(active[index].key, [index]) }
        end

        def interaction_terms
          active.each_index.to_a.combination(2).map do |first, second|
            LinearModel::Term.new("#{active[first].key} x #{active[second].key}", [first, second])
          end
        end

        # Squares of the factors tested at three or more values.
        def quadratic_terms
          active.each_index.select { |index| coded.map { |run| run[index] }.uniq.size >= 3 }.map do |index|
            LinearModel::Term.new("#{active[index].key}^2", [index, index])
          end
        end

        def terms
          tiers = [main_terms]
          case @model_choice
          when 'main_effects' then tiers
          when 'interactions' then tiers << required!(interaction_terms, tiers, 'interaction')
          when 'quadratic' then tiers << required!(interaction_terms + quadratic_terms, tiers, 'quadratic')
          else automatic(tiers)
          end.flatten
        end

        def automatic(tiers)
          [interaction_terms, quadratic_terms].each do |tier|
            break unless tier.any? && n >= parameters(tiers.flatten + tier) + EXTRA_RUNS

            tiers << tier
          end
          tiers
        end

        def required!(tier, tiers, name)
          needed = parameters(tiers.flatten + tier) + EXTRA_RUNS
          return tier if n >= needed

          raise ToolError, "A #{name} model of #{active.size} factor(s) has #{needed - EXTRA_RUNS} parameters and " \
                           "needs at least #{needed} runs with a yield; there are #{n}"
        end

        def unfitted
          @unfitted ||= LinearModel.new(terms, coded, response)
        end

        def too_few_runs(needed)
          "#{n} run(s) with a yield; a main-effects model of #{active.size} factor(s) has " \
            "#{parameters(main_terms)} parameters and needs at least #{needed} runs (#{MIN_RESIDUAL_DF} residual " \
            'degrees of freedom) to estimate effects with standard errors'
        end

        def too_few(fitted)
          "#{n} run(s) with a yield leave #{fitted.df} residual degree(s) of freedom for #{fitted.parameters} " \
            "estimable parameters; at least #{MIN_RESIDUAL_DF} are needed"
        end

        def description
          kinds = model.terms.map { |term| term.main? ? 'main effects' : term_kind(term) }.uniq
          kinds.join(' + ')
        end

        def term_kind(term)
          term.factors.uniq.size == 1 ? 'quadratic terms' : 'two-factor interactions'
        end

        def coefficient_entry(index)
          se = model.standard_errors[index]
          entry = { coefficient: model.coefficients[index].round(2), se: se.round(2) }
          p_value = model.p_values[index]
          p_value ? entry.merge(p_value: p_text(p_value)) : entry
        end

        # Most significant first.
        def effects
          entries = model.terms.each_with_index.map do |term, index|
            entry = { term: term.name }.merge(coefficient_entry(index + 1))
            entry[:effect] = (2 * model.coefficients[index + 1]).round(2) if term.main?
            [model.p_values[index + 1] || 0, entry]
          end
          entries.sort_by(&:first).map(&:last)
        end

        # Below 0.0001 as text, as statistics tools print it.
        def p_text(value)
          value < 0.0001 ? '<0.0001' : value.round(4)
        end

        def diagnostics
          studentized = model.studentized
          flagged = @observations.each_with_index.filter_map do |run, index|
            value = studentized[index]
            next unless value && value.abs > FLAGGED

            { variation_id: run.id, label: run.label, observed: run.response.round(1),
              predicted: model.fitted[index].round(1), studentized_residual: value.round(2) }
          end
          { durbin_watson: model.durbin_watson&.round(2), flagged_runs: flagged, lack_of_fit: lack_of_fit }
        end

        # Lack of fit against the pure error of replicated settings.
        def lack_of_fit
          groups = replicate_groups
          pure_df = groups.sum { |group| group.size - 1 }
          lack_df = model.df - pure_df
          return nil if pure_df.zero? || lack_df <= 0

          lack_of_fit_entry(groups.sum { |group| squares(group.map { |index| response[index] }) }, pure_df, lack_df)
        end

        # Indices of runs at the same settings, for settings run more than once.
        def replicate_groups
          @observations.each_index.group_by { |index| coded[index] }.values.select(&:many?)
        end

        # Sum of squared deviations from the mean.
        def squares(values)
          mean = values.sum / values.size
          values.sum { |value| (value - mean)**2 }
        end

        def lack_of_fit_entry(pure, pure_df, lack_df)
          return { pure_error_df: pure_df, note: 'replicates agree exactly' } if pure.zero?

          f = ((model.sse - pure) / lack_df) / (pure / pure_df)
          { f: f.round(2), df: [lack_df, pure_df], p_value: p_text(Distributions.f_upper(f, lack_df, pure_df)) }
        end

        def search
          @search ||= Optimum.new(model, active, @codings)
        end
      end
    end
  end
end
