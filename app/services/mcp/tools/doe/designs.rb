# frozen_string_literal: true

module Mcp
  module Tools
    module Doe
      # Design generators. Runs are arrays of factor values in standard order; every random choice comes from the
      # Random passed in, so a seed reproduces a design.
      module Designs
        module_function

        # Every combination of levels, the first factor changing fastest (Yates order).
        def full_factorial(levels)
          total = levels.map(&:size).reduce(1, :*)
          (0...total).map do |index|
            rest = index
            levels.map do |values|
              value = values[rest % values.size]
              rest /= values.size
              value
            end
          end
        end

        # A maximin Latin hypercube: of +candidates+ random hypercubes, the one whose closest two runs are farthest
        # apart. Values are in [0, 1), one per stratum of width 1/runs in every dimension.
        # @return [Array(Array<Array<Float>>, Float)] the runs and their smallest pairwise distance
        def latin_hypercube(dimensions, runs, random, candidates)
          best = nil
          best_distance = -1.0
          candidates.times do
            columns = Array.new(dimensions) do
              (0...runs).to_a.shuffle(random: random).map { |stratum| (stratum + random.rand) / runs }
            end
            points = columns.transpose
            distance = min_distance(points)
            next unless distance > best_distance

            best = points
            best_distance = distance
          end
          [best, best_distance]
        end

        # The baseline, then each factor at each of its other levels with the others at the baseline.
        def one_factor_at_a_time(levels, baseline)
          runs = [baseline]
          levels.each_with_index do |values, index|
            values.each do |value|
              runs << baseline.dup.tap { |run| run[index] = value } unless value == baseline[index]
            end
          end
          runs
        end

        def min_distance(points)
          points.combination(2).map do |first, second|
            Math.sqrt(first.zip(second).sum { |a, b| (a - b)**2 })
          end.min || 0.0
        end

        # The largest absolute Pearson correlation between two factor columns; 0 for an orthogonal design.
        def max_correlation(runs)
          columns = runs.transpose
          columns.combination(2).filter_map { |first, second| correlation(first, second)&.abs }.max || 0.0
        end

        def correlation(first, second)
          mean_first = first.sum / first.size
          mean_second = second.sum / second.size
          covariance = first.zip(second).sum { |a, b| (a - mean_first) * (b - mean_second) }
          spread = Math.sqrt(first.sum { |a| (a - mean_first)**2 } * second.sum { |b| (b - mean_second)**2 })
          spread.positive? ? covariance / spread : nil
        end
      end
    end
  end
end
