# frozen_string_literal: true

module Mcp
  module Tools
    module Doe
      # Two-level fractional factorial designs 2^(k-p) from the standard generator table (Montgomery, Design and
      # Analysis of Experiments, table "Selected 2^(k-p) fractional factorial designs"). Resolution and aliases are
      # computed from the generators.
      module Fractional
        module_function

        LETTERS = %w[A B C D E F G H J K L].freeze
        SIXTEEN_RUNS = %w[ABC BCD ACD ABD ABCD AB AC].freeze
        # Number of factors => runs => generator words of the added factors, which follow the base factors.
        CATALOGUE = {
          3 => { 4 => %w[AB] },
          4 => { 8 => %w[ABC] },
          5 => { 8 => %w[AB AC], 16 => %w[ABCD] },
          6 => { 8 => %w[AB AC BC], 16 => %w[ABC BCD], 32 => %w[ABCDE] },
          7 => { 8 => %w[AB AC BC ABC], 16 => %w[ABC BCD ACD], 32 => %w[ABCD ABDE], 64 => %w[ABCDEF] },
          8 => { 16 => %w[BCD ACD ABC ABD], 32 => %w[ABC ABD BCDE], 64 => %w[ABCD ABEF] },
          9 => { 16 => SIXTEEN_RUNS.first(5), 32 => %w[BCDE ACDE ABDE ABCE], 64 => %w[ABCD ACEF CDEF] },
          10 => { 16 => SIXTEEN_RUNS.first(6), 32 => %w[ABCD ABCE ABDE ACDE BCDE], 64 => %w[BCDF ACDF ABDE ABCE] },
          11 => { 16 => SIXTEEN_RUNS, 32 => %w[ABC BCD CDE ACD ADE BDE], 64 => %w[CDE ABCD ABF BDEF ADEF] },
        }.freeze
        MAX_RUNS = 64
        ROMAN = { 3 => 'III', 4 => 'IV', 5 => 'V', 6 => 'VI', 7 => 'VII' }.freeze

        Design = Struct.new(:factors, :runs, :generators, keyword_init: true) do
          def fraction
            factors - Math.log2(runs).round
          end

          def base
            factors - fraction
          end

          # Generators as written, e.g. "D = AB".
          def generator_texts
            generators.each_with_index.map { |word, index| "#{LETTERS[base + index]} = #{word}" }
          end

          def words
            @words ||= Fractional.defining_words(self)
          end

          # The length of the shortest word of the defining relation; nil for the full factorial.
          def resolution
            words.map { |word| Fractional.order(word) }.min
          end

          def resolution_text
            resolution ? ROMAN.fetch(resolution, resolution.to_s) : 'full'
          end
        end

        # @return [Array<Design>] the fractions of the catalogue and the full factorial, fewest runs first
        def options(factors)
          designs = CATALOGUE.fetch(factors, {}).map do |runs, generators|
            Design.new(factors: factors, runs: runs, generators: generators)
          end
          designs << Design.new(factors: factors, runs: 2**factors, generators: []) if 2**factors <= MAX_RUNS
          designs.sort_by(&:runs)
        end

        # @return [Array<Array<Integer>>] coded runs (-1/+1) in standard order, the first factor alternating fastest
        def matrix(design)
          (0...design.runs).map do |index|
            base = (0...design.base).map { |bit| index[bit].zero? ? -1 : 1 }
            base + design.generators.map { |word| word.chars.map { |letter| base[LETTERS.index(letter)] }.reduce(:*) }
          end
        end

        # Every word of the defining relation I = ..., as bit masks over the factor letters.
        def defining_words(design)
          generators = design.generators.each_with_index.map do |word, index|
            mask(word) | (1 << (design.base + index))
          end
          (1...(2**generators.size)).map do |subset|
            generators.each_with_index.reduce(0) do |product, (word, index)|
              subset[index].zero? ? product : product ^ word
            end
          end
        end

        # Alias chains among main effects and two-factor interactions, e.g. "A = BD = CE"; effects without an alias
        # of order two or less are left out.
        def aliases(design)
          chains = low_order_effects(design.factors).map { |effect| chain(design, effect) }.uniq.select(&:many?)
          chains.map { |effects| effects.map { |effect| text(effect) }.join(' = ') }
        end

        # Main effects and two-factor interactions, as bit masks.
        def low_order_effects(factors)
          (0...factors).flat_map do |first|
            [1 << first] + ((first + 1)...factors).map { |second| (1 << first) | (1 << second) }
          end
        end

        # +effect+ and its aliases of order two or less, lowest order first.
        def chain(design, effect)
          aliased = design.words.map { |word| effect ^ word }.select { |other| order(other) <= 2 }
          ([effect] + aliased).sort_by { |other| [order(other), other] }
        end

        def mask(word)
          word.chars.sum { |letter| 1 << LETTERS.index(letter) }
        end

        def order(mask)
          mask.to_s(2).count('1')
        end

        def text(mask)
          LETTERS.each_index.select { |index| mask[index] == 1 }.map { |index| LETTERS[index] }.join
        end
      end
    end
  end
end
