# frozen_string_literal: true

module Mcp
  module Tools
    module Doe
      # Checks factor values against physical limits (errors) and lab sense (warnings, one per factor and check).
      class Feasibility
        # Normal boiling and melting points in °C at 1 atm of common solvents, by InChIKey; rounded literature values.
        SOLVENTS = {
          'XLYOFNOQVPJJNP-UHFFFAOYSA-N' => [100.0, 0.0], 'OKKJLVBELUTLKV-UHFFFAOYSA-N' => [64.7, -97.6],
          'LFQSCWFLJHTTHZ-UHFFFAOYSA-N' => [78.4, -114.1], 'KFZMGEQAYNKOFK-UHFFFAOYSA-N' => [82.3, -88.0],
          'LRHPLDYGYMQRHN-UHFFFAOYSA-N' => [117.7, -88.6], 'DKGAVHZHDRPRBM-UHFFFAOYSA-N' => [82.4, 25.7],
          'CSCPPACGZOOCGX-UHFFFAOYSA-N' => [56.1, -94.7], 'WEVYAHXRMPXWCK-UHFFFAOYSA-N' => [81.6, -43.8],
          'WYURNTSHIVDZCO-UHFFFAOYSA-N' => [66.0, -108.4], 'JWUJQDFVADABEY-UHFFFAOYSA-N' => [80.2, -136.0],
          'RYHBNJHYFVUHQT-UHFFFAOYSA-N' => [101.1, 11.8], 'RTZKZFJDLAIYFH-UHFFFAOYSA-N' => [34.6, -116.3],
          'BZLVMXJERCGZMT-UHFFFAOYSA-N' => [55.2, -108.6], 'YMWUJEATGCHHMB-UHFFFAOYSA-N' => [39.6, -96.7],
          'HEDRZPFGACZZDS-UHFFFAOYSA-N' => [61.2, -63.5], 'WSLDOOZREJYCGB-UHFFFAOYSA-N' => [83.5, -35.7],
          'YXFVVABEGXRONW-UHFFFAOYSA-N' => [110.6, -95.0], 'UHOVQNZJYSORNB-UHFFFAOYSA-N' => [80.1, 5.5],
          'VLKZOEOYAKHREP-UHFFFAOYSA-N' => [68.7, -95.3], 'IMNFDUFMRHMDMM-UHFFFAOYSA-N' => [98.4, -90.6],
          'XDTMQSROBMDMFD-UHFFFAOYSA-N' => [80.7, 6.5], 'XEKOWRVHYACXOJ-UHFFFAOYSA-N' => [77.1, -83.6],
          'ZMXDDKWLCZADIW-UHFFFAOYSA-N' => [153.0, -60.5], 'IAZDPXIOMUYVGZ-UHFFFAOYSA-N' => [189.0, 18.5],
          'SECXISVLQFMRJM-UHFFFAOYSA-N' => [202.0, -24.0], 'JUJWROOIHBZHMG-UHFFFAOYSA-N' => [115.2, -41.6],
          'QTBSBXVTEAMEQO-UHFFFAOYSA-N' => [117.9, 16.6], 'ZMANZCXQSJIPKH-UHFFFAOYSA-N' => [89.5, -114.7],
          'MVPPADPHJFYWMZ-UHFFFAOYSA-N' => [131.7, -45.6], 'XTHFKEDIFFGKHM-UHFFFAOYSA-N' => [85.0, -58.0],
          'LYGJENNIWJXYER-UHFFFAOYSA-N' => [101.2, -28.4]
        }.freeze
        ABSOLUTE_ZERO = -273.15
        MAX_EQUIVALENTS = 10
        # The share of the reaction's own amount below or above which an amount is flagged.
        AMOUNT_RATIO = (0.1..10).freeze
        MASS_G = (0.0001..1000).freeze

        Point = Struct.new(:solvent, :boiling, :melting, :source)

        def initialize(scheme)
          @scheme = scheme
        end

        # @return [String, nil] why +value+ cannot be stored
        def error(factor, value)
          return 'is below absolute zero (-273.15 °C)' if factor.parameter == 'temperature' && value < ABSOLUTE_ZERO
          return 'must not be negative' if factor.parameter != 'temperature' && value.negative?

          nil
        end

        # @param values [Array<Float>] the factor's value in each run
        # @return [Array<String>]
        def warnings(factor, values)
          case factor.parameter
          when 'temperature' then temperature_warnings(factor, values)
          when 'duration' then [count(factor, values.reject(&:positive?), values, 'have no duration (<= 0 h)')]
          when 'equivalents' then equivalent_warnings(factor, values)
          else amount_warnings(factor, values)
          end.compact
        end

        # Boiling and melting points of the reaction's solvents: the sample's own entry, else a literature value.
        def points
          @points ||= @scheme.of('solvents').filter_map { |link| point(link) }
        end

        private

        def point(link)
          sample = link.sample
          literature_boiling, literature_melting = literature(sample)
          boiling = bound(sample.boiling_point)
          melting = bound(sample.melting_point) || literature_melting
          return if boiling.nil? && literature_boiling.nil? && melting.nil?

          source = boiling ? 'entered for the sample' : 'literature value at 1 atm'
          Point.new(@scheme.name(link), boiling || literature_boiling, melting, source)
        end

        # [boiling, melting] point in °C at 1 atm, if the solvent is listed.
        def literature(sample)
          sample.decoupled ? [] : SOLVENTS.fetch(sample.molecule&.inchikey, [])
        end

        def temperature_warnings(factor, values)
          points.flat_map do |point|
            [
              point.boiling && count(factor, values.select { |value| value > point.boiling }, values,
                                     "are above the boiling point of #{point.solvent} (#{point.boiling} °C, " \
                                     "#{point.source}); they need reflux or a sealed vessel"),
              point.melting && count(factor, values.select { |value| value < point.melting }, values,
                                     "are below the melting point of #{point.solvent} (#{point.melting} °C)"),
            ]
          end
        end

        def equivalent_warnings(factor, values)
          [count(factor, values.select { |value| value <= 0 }, values, 'have no equivalents (<= 0)'),
           count(factor, values.select { |value| value > MAX_EQUIVALENTS }, values,
                 "have more than #{MAX_EQUIVALENTS} equivalents")]
        end

        def amount_warnings(factor, values)
          warnings = [count(factor, values.select { |value| value <= 0 }, values, 'have no amount (<= 0)')]
          current = factor.current
          if current&.positive?
            outside = values.select { |value| value.positive? && !AMOUNT_RATIO.cover?(value / current) }
            warnings << count(factor, outside, values, "differ more than tenfold from the reaction's " \
                                                       "#{current} #{factor.unit}")
          end
          warnings << mass_warning(factor, values) if factor.parameter == 'amount'
          warnings
        end

        def mass_warning(factor, values)
          material = @scheme.material(factor.link)
          return unless material.molecular_weight?

          masses = values.select(&:positive?).map do |mmol|
            mmol / 1000 * material.molecular_weight / material.purity_factor
          end
          count(factor, masses.reject { |mass| MASS_G.cover?(mass) }, values,
                'need a mass below 0.1 mg or above 1 kg')
        end

        def count(factor, flagged, values, text)
          return if flagged.empty?

          "#{factor.key}: #{flagged.size} of #{values.size} runs #{text}"
        end

        def bound(range)
          return nil unless range.is_a?(Range)

          [range.begin, range.end].map { |value| value&.to_f }.find { |value| value&.finite? }
        end
      end
    end
  end
end
