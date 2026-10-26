# frozen_string_literal: true

module Mcp
  module Tools
    module SampleImport
      # The mapped cells of one row as create_samples fields, with what had to be changed or dropped. Numbers go
      # through Import::ValueCoercion as in the ELN's spreadsheet import; units are those create_samples accepts.
      class RowValues
        AMOUNT_UNITS = Write::WriteTool::AMOUNT_UNITS
        AMOUNT_WITH_UNIT = /\A\s*(?<number>[-+]?[\d.,]+(?:[eE][-+]?\d+)?)\s*(?<unit>[[:alpha:]µμ]+)\s*\z/.freeze
        MOLARITY_FACTORS = { 'm' => 1, 'mol/l' => 1, 'mm' => Rational(1, 1000), 'mmol/l' => Rational(1, 1000) }.freeze
        CAS_NUMBER = /\A\d{2,7}-\d{2}-\d\z/.freeze
        TEXT_FIELDS = %w[name external_label location description].freeze

        attr_reader :fields, :errors, :warnings

        # @param cells [Hash{String => String}] field => raw cell text, for the mapped columns with content
        def initialize(cells)
          @cells = cells
          @fields = {}
          @errors = []
          @warnings = []
          parse
        end

        # The entry as create_samples takes it (amounts with their unit, purity as a fraction), without structure.
        def sample_entry
          entry = fields.slice(*TEXT_FIELDS, 'purity', 'density')
          entry['molarity_value'] = fields['molarity'] if fields['molarity']
          %w[target real].each do |kind|
            amount = fields["#{kind}_amount"]
            entry.merge!("#{kind}_amount_value" => amount[:value], "#{kind}_amount_unit" => amount[:unit]) if amount
          end
          entry
        end

        def cas
          fields['cas']
        end

        private

        def parse
          TEXT_FIELDS.each { |field| @fields[field] = @cells[field] if @cells[field] }
          %w[target real].each { |kind| parse_amount(kind) }
          coerce('purity') { |raw| ::Import::ValueCoercion.purity(raw) }
          coerce('density') { |raw| ::Import::ValueCoercion.density(raw) }
          parse_molarity
          parse_cas
        end

        def coerce(field)
          raw = @cells[field]
          return unless raw

          value, note = yield(raw)
          @fields[field] = value unless value.nil?
          @warnings << "#{field}: #{note}" if note
        end

        # A unit column, or a unit written into the amount cell ("250 mg").
        def parse_amount(kind)
          raw = @cells["#{kind}_amount"]
          unit_raw = @cells["#{kind}_amount_unit"]
          return unless raw

          number_text, unit_raw = split_amount(raw, unit_raw)
          value, note = ::Import::ValueCoercion.float(number_text, "#{kind}_amount_value")
          label = "#{kind} amount"
          return @errors << "#{label}: #{note || 'not a number'}" if value.nil?
          return @errors << "#{label}: #{raw.inspect} has no unit (#{AMOUNT_UNITS.keys.join(', ')})" unless unit_raw

          unit = amount_unit(unit_raw)
          return @errors << "#{label}: #{unit_raw.inspect} is not a unit (#{AMOUNT_UNITS.keys.join(', ')})" unless unit

          @warnings << "#{label}: #{note}" if note
          @fields["#{kind}_amount"] = { value: value, unit: unit }
        end

        def split_amount(raw, unit_raw)
          match = AMOUNT_WITH_UNIT.match(raw)
          return [raw, unit_raw] unless match && unit_raw.nil?

          [match[:number], match[:unit]]
        end

        def amount_unit(raw)
          unit = raw.to_s.strip.downcase.tr('µμ', 'uu')
          unit if AMOUNT_UNITS.key?(unit)
        end

        # Stored in mol/L; a bare number is read as mol/L, as the ELN's sample form shows it.
        def parse_molarity
          raw = @cells['molarity']
          return unless raw

          number, unit = molarity_parts(raw)
          factor = unit.empty? ? 1 : MOLARITY_FACTORS[unit]
          if number.nil? || factor.nil?
            @warnings << "molarity: #{raw.inspect} is not a molarity in M or mol/L, value not used"
          else
            @fields['molarity'] = (number.to_r * factor).to_f
          end
        end

        def molarity_parts(raw)
          text = raw.strip.tr(',', '.')
          number = text[/\A[-+]?\d*\.?\d+(?:e[-+]?\d+)?/i]
          [number && Float(number, exception: false), text.delete_prefix(number.to_s).strip.downcase.delete(' ')]
        end

        def parse_cas
          raw = @cells['cas']
          return unless raw

          return @fields['cas'] = raw.strip if CAS_NUMBER.match?(raw.strip)

          @warnings << "cas: #{raw.inspect} is not a CAS number, not used"
        end
      end
    end
  end
end
