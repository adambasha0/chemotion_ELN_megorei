# frozen_string_literal: true

module Mcp
  module Tools
    module Analysis
      # Converts the ELN's stored quantities to one unit per kind: °C, h, mg, ml and mmol.
      module Units
        module_function

        NUMBER = /-?(?:\d+(?:[.,]\d*)?|[.,]\d+)/.freeze
        SINGLE = /\A(#{NUMBER})\z/.freeze
        RANGE = /\A(#{NUMBER})\s*(?:~|-|–|to)\s*(#{NUMBER})\z/i.freeze

        # Cf. DurationUnit in models/Reaction.js; reactions store e.g. "2 Hour(s)".
        HOURS_PER_UNIT = {
          'Second(s)' => 1 / 3600.0, 'Minute(s)' => 1 / 60.0, 'Hour(s)' => 1.0, 'Day(s)' => 24.0, 'Week(s)' => 168.0
        }.freeze

        # Samples store g, l or mol; the variations table also offers milli and micro units (Greek mu or micro sign).
        TO_MILLI = {
          'g' => ['mg', 1000.0], 'mg' => ['mg', 1.0], 'μg' => ['mg', 0.001], 'µg' => ['mg', 0.001],
          'l' => ['ml', 1000.0], 'ml' => ['ml', 1.0], 'μl' => ['ml', 0.001], 'µl' => ['ml', 0.001],
          'mol' => ['mmol', 1000.0], 'mmol' => ['mmol', 1.0], 'μmol' => ['mmol', 0.001], 'µmol' => ['mmol', 0.001]
        }.freeze

        # @param temperature [Hash] Reaction#temperature: userText, valueUnit and a time/value profile in data
        # @return [Hash, nil] { value:, unit: '°C' } or { min:, max:, unit: '°C' }, or { text: } such as "reflux"
        def reaction_temperature(temperature)
          return nil unless temperature.is_a?(Hash)

          unit = temperature['valueUnit'].presence || '°C'
          text = temperature['userText'].to_s.strip
          return temperature_text(text, unit) if text.present?

          values = Array(temperature['data']).filter_map { |point| number(point['value']) }
          return nil if values.empty?

          celsius_range(values.min, values.max, unit)
        end

        def temperature_text(text, unit)
          single = SINGLE.match(text)
          return { value: celsius(number(single[1]), unit), unit: '°C' } if single

          range = RANGE.match(text)
          range ? celsius_range(number(range[1]), number(range[2]), unit) : { text: text }
        end

        def celsius_range(low, high, unit)
          return { value: celsius(low, unit), unit: '°C' } if low == high

          { min: celsius(low, unit), max: celsius(high, unit), unit: '°C' }
        end

        def celsius(value, unit)
          converted = case unit
                      when 'K' then value - 273.15
                      when '°F' then (value - 32) * 5 / 9.0
                      else value
                      end
          converted.round(2)
        end

        # @param duration [String] Reaction#duration, e.g. "2 Hour(s)"
        # @return [Hash, nil] { value:, unit: 'h' }, or { text: } when the unit is unknown
        def reaction_duration(duration)
          text = duration.to_s.strip
          return nil if text.empty?

          value, unit = text.split(/\s+/, 2)
          hours = number(value)
          factor = HOURS_PER_UNIT[unit]
          hours && factor ? { value: round_sig(hours * factor), unit: 'h' } : { text: text }
        end

        # @param cell [Hash, nil] a variations table cell, { 'value' => ..., 'unit' => ... }
        def cell_hours(cell)
          value = number(cell&.dig('value'))
          factor = HOURS_PER_UNIT[cell&.dig('unit')]
          value && factor ? round_sig(value * factor) : nil
        end

        def cell_celsius(cell)
          value = number(cell&.dig('value'))
          value && celsius(value, cell['unit'])
        end

        # @return [Float, nil] the cell's value in mg, ml or mmol
        def cell_milli(cell)
          amount(cell&.dig('value'), cell&.dig('unit'))&.dig(:value)
        end

        def cell_number(cell)
          value = number(cell&.dig('value'))
          value && round_sig(value)
        end

        # @return [Hash, nil] { value:, unit: } in mg, ml or mmol; nil for an empty or zero amount
        def amount(value, unit)
          value = number(value)
          return nil if value.nil? || value.zero?

          milli_unit, factor = TO_MILLI[unit]
          return nil unless milli_unit

          { value: round_sig(value * factor), unit: milli_unit }
        end

        def number(value)
          return nil if value.nil? || value == ''

          float = value.is_a?(Numeric) ? value.to_f : Float(value.to_s.strip.tr(',', '.'), exception: false)
          float&.finite? ? float : nil
        end

        # Four significant digits: lab amounts span µg to kg.
        def round_sig(value, digits = 4)
          return value if value.nil? || value.zero?

          value.round(digits - 1 - Math.log10(value.abs).floor).to_f
        end
      end
    end
  end
end
