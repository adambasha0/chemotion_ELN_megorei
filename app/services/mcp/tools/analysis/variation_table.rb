# frozen_string_literal: true

module Mcp
  module Tools
    module Analysis
      # The rows of a reaction's variations table (Reaction#variations), with the material columns of SeriesTable.
      # Cf. ReactionVariationsUtils.js and ReactionVariationsMaterials.js for the stored cells.
      class VariationTable
        GROUPS = {
          'startingMaterials' => :material, 'reactants' => :material, 'solvents' => :solvent, 'products' => :product
        }.freeze

        # @param keys [Hash{Integer => String}] sample id => SeriesTable column key, e.g. "SM1"
        def initialize(reaction, keys)
          @reaction = reaction
          @keys = keys
        end

        # @return [Hash, nil] constant_columns: and rows: with the columns that differ between variations
        def to_h
          variations = @reaction.variations
          return nil if variations.blank?

          columns = variations.map { |variation| columns(variation) }
          constant, varying = SeriesTable.split(columns.map(&:first))
          rows = variations.zip(columns).map do |variation, (params, outcomes)|
            { 'id' => variation['id'] }.merge(params.slice(*varying), outcomes)
          end
          { constant_columns: constant, rows: rows }
        end

        private

        # @return [Array(Hash, Hash)] parameter columns and outcome columns of one variation
        def columns(variation)
          properties = variation['properties'] || {}
          params = {
            'temperature (°C)' => Units.cell_celsius(properties['temperature']),
            'duration (h)' => Units.cell_hours(properties['duration']),
          }
          outcomes = {}
          GROUPS.each do |group, kind|
            (variation[group] || {}).each do |sample_id, cell|
              key = @keys.fetch(sample_id.to_i) { "sample #{sample_id}" }
              kind == :product ? outcomes.merge!(product(key, cell)) : params.merge!(material(key, cell, kind))
            end
          end
          [params.merge(segments(variation['segments'])).compact,
           outcomes.merge(metadata(variation['metadata'])).compact]
        end

        def material(key, cell, kind)
          return { "#{key} amount (ml)" => Units.cell_milli(cell['volume']) } if kind == :solvent

          { "#{key} equivalent" => Units.cell_number(cell['equivalent']),
            "#{key} amount (mmol)" => Units.cell_milli(cell['amount']) }
        end

        def product(key, cell)
          { "#{key} yield (%)" => Units.number(cell.dig('yield', 'value'))&.round(1),
            "#{key} mass (mg)" => Units.cell_milli(cell['mass']) }
        end

        # Generic segment fields, e.g. "Photoreactor: wavelength (nm)".
        def segments(segments)
          return {} unless segments.is_a?(Hash)

          segments.each_with_object({}) do |(segment, fields), result|
            next unless fields.is_a?(Hash)

            fields.each do |field, cell|
              result[segment_column(segment, field, cell)] = cell['value'] if cell.is_a?(Hash)
            end
          end
        end

        def segment_column(segment, field, cell)
          unit = " (#{cell['unit']})" if cell['unit'].present?
          "#{segment}: #{cell['label'].presence || field}#{unit}"
        end

        def metadata(metadata)
          return {} unless metadata.is_a?(Hash)

          { 'notes' => metadata['notes'].presence, 'analyses' => Array(metadata['analyses']).size.nonzero? }
        end
      end
    end
  end
end
