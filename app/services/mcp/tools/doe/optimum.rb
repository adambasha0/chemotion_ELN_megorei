# frozen_string_literal: true

module Mcp
  module Tools
    module Doe
      # The highest predicted response within the tested ranges: the best point of a grid over the coded box
      # (-1 to +1 per factor), refined by a coordinate search that never leaves the box.
      class Optimum
        GRID_POINTS = 20_000
        EDGE = 0.999
        ITERATIONS = 40

        # @param model [LinearModel] fitted on coded factors
        # @param factors [Array<Factor>] the model's factors
        # @param codings [Array<ScreenFit::Coding>] per factor
        def initialize(model, factors, codings)
          @model = model
          @factors = factors
          @codings = codings
        end

        # In natural units, per factor.
        def values
          coded.each_with_index.map { |value, index| @codings[index].decode(value) }
        end

        def to_h
          value, se = @model.predict(coded)
          margin = Distributions.t_critical(@model.df) * se
          edges = @factors.each_index.select { |index| coded[index].abs > EDGE }.map { |index| @factors[index].key }
          {
            settings: settings,
            predicted_yield: value.round(1), standard_error: se.round(1),
            ci95: [(value - margin).round(1), (value + margin).round(1)],
            extrapolation: false, at_range_edge: edges, note: note(value, edges)
          }
        end

        private

        def coded
          @coded ||= refine(grid.max_by { |point| @model.predict_value(point) }, 2.0 / (grid_levels - 1))
        end

        def grid_levels
          (GRID_POINTS**(1.0 / @factors.size)).floor.clamp(2, 21)
        end

        def grid
          axis = (0...grid_levels).map { |index| -1 + (2.0 * index / (grid_levels - 1)) }
          Designs.full_factorial(Array.new(@factors.size, axis))
        end

        # Moves one factor at a time while the prediction improves, halving the step when no move helps.
        def refine(point, step)
          ITERATIONS.times do
            moved = step_once(point, step)
            moved ? point = moved : step /= 2
          end
          point
        end

        # @return [Array, nil] a better point one step away, if any
        def step_once(point, step)
          best = point
          point.each_index do |index|
            [step, -step].each do |delta|
              candidate = best.dup.tap { |shifted| shifted[index] = (shifted[index] + delta).clamp(-1.0, 1.0) }
              best = candidate if @model.predict_value(candidate) > @model.predict_value(best) + 1e-12
            end
          end
          best.equal?(point) ? nil : best
        end

        def settings
          @factors.zip(values).to_h { |factor, value| [factor.key, Analysis::Units.round_sig(value, 4)] }
        end

        def note(value, edges)
          notes = ['Searched within the tested ranges only.']
          notes << "At the tested range's edge for #{edges.join(', ')}: the optimum may lie beyond it." if edges.any?
          notes << 'The model predicts more than 100 %; actual yields cannot exceed 100 %.' if value > 100
          notes.join(' ')
        end
      end
    end
  end
end
