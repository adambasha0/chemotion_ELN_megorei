# frozen_string_literal: true

module Mcp
  module Tools
    module Doe
      # Turns factor domains into a run table: the chosen design, replicates and center points, a seeded random run
      # order, the design's properties and the feasibility warnings.
      class Planner
        TYPES = %w[full_factorial fractional_factorial latin_hypercube one_factor_at_a_time].freeze
        MAX_RUNS = 64
        DEFAULT_MAX_RUNS = 16
        MAX_REPLICATES = 5
        LHS_CANDIDATES = 50
        # The default fraction is the smallest that keeps main effects clear of two-factor interactions.
        DEFAULT_RESOLUTION = 4
        RESOLUTION_MEANING = {
          3 => 'main effects are aliased with two-factor interactions',
          4 => 'main effects are clear of two-factor interactions, which are aliased with each other',
        }.freeze

        OPTIONS = { max_runs: DEFAULT_MAX_RUNS, replicates: 1, center_points: 0, seed: 1, runs: nil,
                    min_resolution: nil }.freeze

        # @param domains [Array<Domain>]
        # @param options [Hash] type: (one of TYPES) and any of OPTIONS
        def initialize(scheme, domains, **options)
          unknown = options.keys - OPTIONS.keys - [:type]
          raise ArgumentError, "unknown options: #{unknown.join(', ')}" if unknown.any?

          @scheme = scheme
          @domains = domains
          @type = options.fetch(:type)
          @max_runs, @replicates, @center_points, @seed, @runs, @min_resolution =
            OPTIONS.merge(options.compact).values_at(*OPTIONS.keys)
        end

        def to_h
          base, properties = base_design
          rows = randomized(assemble(base))
          {
            design: { type: @type, runs: rows.size, base_runs: base.size, replicates: @replicates,
                      center_points: @center_points, seed: @seed, run_order: 'randomized with the seed' }
              .merge(properties),
            factors: @domains.map(&:to_h),
            runs: rows,
            coverage: coverage(base),
            warnings: warnings(rows),
          }
        end

        private

        def keys
          @domains.map { |domain| domain.factor.key }
        end

        # Runs one replicate of the design may use.
        def budget
          (@max_runs - @center_points) / @replicates
        end

        def check_size!(base_runs)
          total = (base_runs * @replicates) + @center_points
          return if total <= @max_runs

          raise ToolError, "#{@type} needs #{total} runs (#{base_runs} x #{@replicates} replicate(s) + " \
                           "#{@center_points} center point(s)), more than max_runs #{@max_runs} (at most " \
                           "#{MAX_RUNS}). Use fewer factors or levels, fractional_factorial or latin_hypercube."
        end

        def base_design
          case @type
          when 'full_factorial' then full_factorial
          when 'fractional_factorial' then fractional_factorial
          when 'latin_hypercube' then latin_hypercube
          else one_factor_at_a_time
          end
        end

        def full_factorial
          levels = @domains.map(&:levels)
          check_size!(levels.map(&:size).reduce(1, :*))
          [Designs.full_factorial(levels), { estimable: 'all main effects and interactions' }]
        end

        def fractional_factorial
          two_levels!
          design = choose_fraction
          check_size!(design.runs)
          runs = Fractional.matrix(design).map do |coded|
            coded.each_with_index.map { |sign, index| sign.negative? ? @domains[index].min : @domains[index].max }
          end
          [runs, fraction_properties(design)]
        end

        def two_levels!
          raise ToolError, 'fractional_factorial needs at least 3 factors; use full_factorial' if @domains.size < 3

          many = @domains.reject { |domain| domain.levels.size == 2 }.map { |domain| domain.factor.key }
          return if many.empty?

          raise ToolError, "fractional_factorial uses 2 levels per factor (low, high); #{many.join(', ')} " \
                           'have more'
        end

        def choose_fraction
          options = Fractional.options(@domains.size)
          fitting = options.select { |design| design.runs <= budget }
          chosen = @min_resolution ? smallest(fitting, @min_resolution) : default_fraction(fitting)
          chosen || raise(ToolError, "No #{@domains.size}-factor fraction#{resolution_wish} fits in #{budget} runs; " \
                                     "available: #{alternatives(options).join(', ')}")
        end

        def default_fraction(fitting)
          smallest(fitting, DEFAULT_RESOLUTION) || fitting.max_by { |design| [resolution(design), -design.runs] }
        end

        def smallest(fitting, min_resolution)
          fitting.select { |design| resolution(design) >= min_resolution }.min_by(&:runs)
        end

        def resolution_wish
          @min_resolution ? " of resolution >= #{@min_resolution}" : ''
        end

        def resolution(design)
          design.resolution || Float::INFINITY
        end

        def alternatives(options)
          options.map do |design|
            "#{design.runs} runs (#{design.resolution ? "resolution #{design.resolution_text}" : 'full factorial'})"
          end
        end

        def fraction_properties(design)
          words = design.words.map { |word| Fractional.text(word) }
          {
            name: design.fraction.zero? ? "2^#{design.factors}" : "2^(#{design.factors}-#{design.fraction})",
            resolution: design.resolution_text,
            meaning: meaning(design.resolution),
            letters: Fractional::LETTERS.first(@domains.size).zip(keys).to_h,
            generators: design.generator_texts,
            defining_relation: words.any? ? "I = #{words.join(' = ')}" : nil,
            aliases: Fractional.aliases(design),
            alternatives: alternatives(Fractional.options(@domains.size)),
          }
        end

        def meaning(resolution)
          return 'every main effect and interaction is estimable' if resolution.nil?

          RESOLUTION_MEANING.fetch(resolution, 'main effects and two-factor interactions are clear of each other')
        end

        def latin_hypercube
          size = @runs || budget
          raise ToolError, 'latin_hypercube needs at least 2 runs' if size < 2

          check_size!(size)
          points, distance = Designs.latin_hypercube(@domains.size, size, Random.new(@seed), LHS_CANDIDATES)
          runs = points.map do |point|
            point.each_with_index.map do |share, index|
              hypercube_value(@domains[index], share)
            end
          end
          @min_distance = distance
          [runs, { strata: size, criterion: "maximin distance over #{LHS_CANDIDATES} seeded candidates" }]
        end

        def hypercube_value(domain, share)
          return domain.levels[(share * domain.levels.size).floor] unless domain.continuous?

          Analysis::Units.round_sig(domain.min + (share * (domain.max - domain.min)), 3)
        end

        def one_factor_at_a_time
          baseline = @domains.map do |domain|
            current = domain.factor.current
            current&.between?(domain.min, domain.max) ? current : domain.middle
          end
          runs = Designs.one_factor_at_a_time(@domains.map(&:levels), baseline)
          check_size!(runs.size)
          [runs, { baseline: keys.zip(baseline).to_h,
                   estimable: 'main effects from the baseline only; interactions cannot be estimated' }]
        end

        # @return [Array<Hash>] the runs in standard order: replicates of the design, then the center points
        def assemble(base)
          rows = (1..@replicates).flat_map do |replicate|
            base.map { |values| row(values).merge(@replicates > 1 ? { 'replicate' => replicate } : {}) }
          end
          rows += Array.new(@center_points) { row(@domains.map(&:center)).merge('point' => 'center') }
          rows.each_with_index.map { |values, index| { 'std' => index + 1 }.merge(values) }
        end

        def row(values)
          keys.zip(values).to_h
        end

        def randomized(rows)
          order = (1..rows.size).to_a.shuffle(random: Random.new(@seed))
          rows.zip(order).map { |values, run| { 'run' => run }.merge(values) }.sort_by { |values| values['run'] }
        end

        def coverage(base)
          numeric = base.map { |values| values.map(&:to_f) }
          result = { max_abs_correlation: Designs.max_correlation(numeric).round(3) }
          result[:balanced] = balanced?(base) unless @type == 'latin_hypercube'
          result[:min_distance_unit_cube] = @min_distance.round(3) if @min_distance
          result
        end

        # Every level of every factor appears equally often.
        def balanced?(base)
          base.transpose.all? { |column| column.tally.values.uniq.size == 1 }
        end

        def warnings(rows)
          feasibility = Feasibility.new(@scheme)
          @domains.flat_map do |domain|
            values = rows.map { |values_of_run| values_of_run[domain.factor.key] }
            errors = values.uniq.filter_map do |value|
              problem = feasibility.error(domain.factor, value)
              "#{domain.factor.key} #{value}: #{problem}" if problem
            end
            raise ToolError, errors.join('; ') if errors.any?

            feasibility.warnings(domain.factor, values)
          end
        end
      end
    end
  end
end
