# frozen_string_literal: true

module Mcp
  module Tools
    module Doe
      # The values a factor takes in a design: given levels, or a range split into n_levels evenly spaced levels.
      class Domain
        MAX_LEVELS = 10
        SCHEMA = Factors::SCHEMA.deep_merge(
          properties: {
            levels: { type: 'array', items: { type: 'number' }, minItems: 2, maxItems: MAX_LEVELS,
                      description: "The values to test, in the factor's unit" },
            range: {
              type: 'object', properties: { min: { type: 'number' }, max: { type: 'number' } }, required: %w[min max],
              description: "The range to test, in the factor's unit; latin_hypercube samples it continuously"
            },
            n_levels: { type: 'integer', minimum: 2, maximum: MAX_LEVELS, default: 2,
                        description: 'Evenly spaced levels across range' },
          },
        ).freeze

        attr_reader :factor, :min, :max

        # @raise [ToolError]
        def self.parse(factor, spec, path)
          levels = spec['levels']
          range = spec['range']
          raise ToolError, "#{path}: give levels or range, not both" if levels && range
          return new(factor, levels: numbers(levels, path)) if levels

          low, high = bounds(range, path)
          new(factor, min: low, max: high, n_levels: n_levels(spec['n_levels'], path))
        end

        def self.bounds(range, path)
          raise ToolError, "#{path}: give levels (an array) or range ({ min, max })" unless range.is_a?(Hash)

          low, high = range.values_at('min', 'max').map { |value| Analysis::Units.number(value) }
          return [low, high] if low && high && low < high

          raise ToolError, "#{path}.range: min and max must be numbers with min < max"
        end

        def self.numbers(levels, path)
          values = Array(levels).map { |value| Analysis::Units.number(value) }
          unless levels.is_a?(Array) && values.all? && values.uniq.size.between?(2, MAX_LEVELS)
            raise ToolError, "#{path}.levels: give 2 to #{MAX_LEVELS} different numbers"
          end

          values.uniq.sort
        end

        def self.n_levels(value, path)
          return 2 if value.nil?

          count = Integer(value.to_s, exception: false)
          return count if count&.between?(2, MAX_LEVELS)

          raise ToolError, "#{path}.n_levels must be an integer from 2 to #{MAX_LEVELS}"
        end

        def initialize(factor, levels: nil, min: nil, max: nil, n_levels: 2)
          @factor = factor
          @given = levels
          @min = levels ? levels.first : min
          @max = levels ? levels.last : max
          @n_levels = n_levels
        end

        def levels
          @levels ||= @given || (0...@n_levels).map do |index|
            Analysis::Units.round_sig(@min + ((@max - @min) * index / (@n_levels - 1)), 6)
          end
        end

        # Given as a range: latin_hypercube samples it continuously.
        def continuous?
          @given.nil?
        end

        def center
          Analysis::Units.round_sig((min + max) / 2.0, 6)
        end

        # The lower median level.
        def middle
          levels[(levels.size - 1) / 2]
        end

        def to_h
          tested = continuous? ? { range: { min: min, max: max } } : {}
          factor.to_h.merge(tested).merge(levels: levels)
        end
      end
    end
  end
end
