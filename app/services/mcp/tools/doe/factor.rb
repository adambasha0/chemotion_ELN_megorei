# frozen_string_literal: true

module Mcp
  module Tools
    module Doe
      # One factor of a screen: a reaction parameter and the variations-table cell that holds it.
      class Factor
        UNITS = {
          'temperature' => '°C', 'duration' => 'h', 'equivalents' => 'eq', 'amount' => 'mmol', 'volume' => 'ml'
        }.freeze
        # What the Variations tab stores, cf. getStandardUnits in ReactionVariationsUtils.js.
        STORED = {
          'temperature' => '°C', 'duration' => 'Second(s)', 'equivalents' => 'eq (mol per mol of the reference)',
          'amount' => 'mol', 'volume' => 'l'
        }.freeze
        TO_STORED = { 'duration' => 3600.0, 'amount' => 0.001, 'volume' => 0.001 }.freeze
        FOLLOWS = {
          'equivalents' => 'mass, amount and volume follow from the reference material',
          'amount' => 'mass and volume follow; so does the equivalent, or for the reference material the ' \
                      "other materials' equivalents (their masses stay)",
          'volume' => 'the solvent volume only',
        }.freeze

        attr_reader :parameter, :link

        # @param link [ReactionsSample, nil] the material, for equivalents, amount and volume
        def initialize(scheme, parameter, link = nil)
          @scheme = scheme
          @parameter = parameter
          @link = link
        end

        def key
          case parameter
          when 'temperature', 'duration' then "#{parameter} (#{unit})"
          when 'equivalents' then "#{label} equivalent"
          else "#{label} #{parameter} (#{unit})"
          end
        end

        def unit
          UNITS.fetch(parameter)
        end

        def material_id
          link&.sample_id
        end

        def group
          link && @scheme.group(link)
        end

        def reference?
          link&.reference && %w[startingMaterials reactants].include?(group)
        end

        def column
          return "properties.#{parameter}" if link.nil?

          "#{group}.#{material_id}.#{parameter == 'equivalents' ? 'equivalent' : parameter}"
        end

        def maps_to
          ["#{column}, stored in #{STORED.fetch(parameter)}", FOLLOWS[parameter]].compact.join('; ')
        end

        # @param value [Float] in the factor's unit
        # @return [Float] in the unit the Variations tab stores
        def stored(value)
          value * TO_STORED.fetch(parameter, 1.0)
        end

        # @param row [Hash] a variations-table row
        # @return [Float, nil] the factor's value in its unit
        def read(row)
          case parameter
          when 'temperature' then Analysis::Units.cell_celsius(row.dig('properties', 'temperature'))
          when 'duration' then hours(row.dig('properties', 'duration'))
          else read_material(row.dig(group, material_id.to_s))
          end
        end

        # The value of the reaction itself, in the factor's unit.
        def current
          value = link ? current_of_material : current_condition
          value&.finite? ? Analysis::Units.round_sig(value) : nil
        end

        def to_h
          {
            key: key, parameter: parameter, material_id: material_id, material: link && @scheme.name(link),
            role: link && @scheme.role(link), unit: unit, current: current, column: column, maps_to: maps_to
          }
        end

        private

        def label
          "#{@scheme.name(link)} [#{material_id}]"
        end

        def current_condition
          reaction = @scheme.reaction
          condition = if parameter == 'temperature'
                        Analysis::Units.reaction_temperature(reaction.temperature)
                      else
                        Analysis::Units.reaction_duration(reaction.duration)
                      end
          condition&.dig(:value)
        end

        def current_of_material
          return (reference? ? 1.0 : link.equivalent) if parameter == 'equivalents'

          material = @scheme.material(link)
          (parameter == 'amount' ? material.amount_mol : material.amount_l)&.*(1000)
        end

        def hours(cell)
          value = Analysis::Units.number(cell&.dig('value'))
          factor = Analysis::Units::HOURS_PER_UNIT[cell&.dig('unit')]
          value && factor ? value * factor : nil
        end

        def read_material(cell)
          return nil unless cell.is_a?(Hash)
          return Analysis::Units.number(cell.dig('equivalent', 'value')) if parameter == 'equivalents'

          entry = cell[parameter]
          value = Analysis::Units.number(entry&.dig('value'))
          factor = Analysis::Units::TO_MILLI[entry&.dig('unit')]&.last
          value && factor ? value * factor : nil
        end
      end
    end
  end
end
