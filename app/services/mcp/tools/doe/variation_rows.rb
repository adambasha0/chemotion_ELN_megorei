# frozen_string_literal: true

module Mcp
  module Tools
    module Doe
      # New rows for a reaction's variations table, built like the Variations tab's "add row" (createVariationsRow in
      # ReactionVariationsUtils.js) and then set to a run's factor values. Product amounts and yields stay empty for
      # the results. All rows of a table share its columns, so columns the screen needs are added to existing rows.
      class VariationRows
        ENTRIES = {
          'startingMaterials' => %w[mass amount volume equivalent concentration],
          'reactants' => %w[mass amount volume equivalent concentration],
          'products' => %w[mass amount volume yield], 'solvents' => %w[volume]
        }.freeze
        UNITS = {
          'mass' => 'g', 'amount' => 'mol', 'volume' => 'l', 'equivalent' => nil, 'concentration' => 'mol/l',
          'yield' => '%'
        }.freeze
        METADATA = %w[notes analyses group].freeze
        MATERIAL_GROUPS = Scheme::GROUPS.values.freeze
        # Factors apply in this order, so that equivalents follow the reference amount of the same run.
        APPLY_ORDER = %w[reference conditions amount volume equivalents].freeze

        attr_reader :existing, :added_columns

        def initialize(scheme, factors)
          @scheme = scheme
          @factors = factors.sort_by { |factor| APPLY_ORDER.index(apply_kind(factor)) }
          @existing = scheme.reaction.variations.map(&:deep_dup)
          @added_columns = []
        end

        # @param runs [Array<Hash>] per run: 'values' (factor key => value) and 'note'
        # @return [Array<Hash>] the new rows, numbered after the existing ones
        def build(runs)
          first_id = (existing.map { |row| row['id'].to_i }.max || 0) + 1
          group = (existing.filter_map { |row| row.dig('metadata', 'group', 'group').to_i }.max || 0) + 1
          runs.each_with_index.map { |run, index| new_row(first_id + index, run, group, index + 1) }
        end

        # Adds the screen's columns to existing rows that lack them.
        def backfill!
          existing.each do |row|
            columns.each do |group, keys|
              row[group] = {} unless row[group].is_a?(Hash)
              (keys - row[group].keys).each do |key|
                row[group][key] = column_default(group, key)
                @added_columns |= ["#{group}.#{key}"]
                complete_material!(row, group, key) if MATERIAL_GROUPS.include?(group)
              end
            end
          end
        end

        # Column keys per group: those of the table's first row (cf. getVariationsColumns) plus what the screen needs.
        def columns
          @columns ||= begin
            first = existing.first || {}
            {
              'properties' => keys(first, 'properties') | (existing.empty? ? %w[temperature duration] : conditions),
              'metadata' => keys(first, 'metadata') | (existing.empty? ? METADATA : %w[notes]),
              'segments' => keys(first, 'segments'),
            }.merge(material_columns(first))
          end
        end

        private

        def apply_kind(factor)
          return 'conditions' if factor.link.nil?
          return 'reference' if factor.parameter == 'amount' && factor.reference?

          factor.parameter
        end

        def conditions
          @factors.reject(&:link).map(&:parameter)
        end

        def keys(row, group)
          row[group].is_a?(Hash) ? row[group].keys : []
        end

        def material_columns(first)
          needed = existing.empty? ? @scheme.links : needed_links
          MATERIAL_GROUPS.to_h do |group|
            current = @scheme.of(group).map { |link| link.sample_id.to_s }
            added = needed.select { |link| @scheme.group(link) == group }.map { |link| link.sample_id.to_s }
            [group, (keys(first, group) & current) | added]
          end
        end

        # The factors' materials, the reference their amounts relate to, and the products for the results.
        def needed_links
          (@factors.filter_map(&:link) + [@scheme.reference].compact + @scheme.of('products')).uniq
        end

        def new_row(id, run, group, subgroup)
          row = {
            'id' => id,
            'properties' => columns['properties'].index_with { |property| base_property(property) },
            'metadata' => columns['metadata'].index_with { |key| metadata(key, run, group, subgroup) },
            'segments' => segments,
          }.merge(base_materials)
          VariationCells.update_equivalents!(row)
          @factors.each { |factor| apply!(row, factor, run['values'].fetch(factor.key)) }
          row['products'].each_value { |cell| clear!(cell) }
          row
        end

        def base_materials
          MATERIAL_GROUPS.index_with do |group|
            columns[group].index_with { |key| material_cell(@scheme.link(key.to_i)) }
          end
        end

        def apply!(row, factor, value)
          return row['properties'][factor.parameter] = property(factor, value) if factor.link.nil?

          cell = row[factor.group][factor.material_id.to_s]
          reference = VariationCells.reference(row)
          case factor.parameter
          when 'equivalents' then VariationCells.set_equivalent!(cell, value, reference)
          when 'volume' then VariationCells.store!(cell, 'volume' => factor.stored(value))
          else
            VariationCells.set_amount!(cell, factor.stored(value), reference)
            VariationCells.update_equivalents!(row) if factor.reference?
          end
        end

        def property(factor, value)
          { 'value' => factor.stored(value), 'unit' => Factor::STORED.fetch(factor.parameter) }
        end

        # The reaction's own temperature and duration. Cf. getPropertyData.
        def base_property(property)
          case property
          when 'temperature'
            { 'value' => Analysis::Units.reaction_temperature(@scheme.reaction.temperature)&.dig(:value), 'unit' => '°C' }
          when 'duration' then { 'value' => base_seconds, 'unit' => 'Second(s)' }
          else { 'value' => nil, 'unit' => nil }
          end
        end

        def base_seconds
          value, unit = @scheme.reaction.duration.to_s.strip.split(/\s+/, 2)
          hours = Analysis::Units::HOURS_PER_UNIT[unit]
          number = Analysis::Units.number(value)
          number && hours ? number * hours * 3600 : nil
        end

        # Cf. getMetaData.
        def metadata(key, run, group, subgroup)
          case key
          when 'notes' then run['note']
          when 'analyses' then []
          when 'group' then { 'group' => group, 'subgroup' => subgroup }
          end
        end

        # The table's segment fields at their defaults, cf. getSegmentData.
        def segments
          first = existing.first || {}
          (first['segments'].is_a?(Hash) ? first['segments'] : {}).transform_values do |fields|
            next fields unless fields.is_a?(Hash)

            fields.transform_values do |cell|
              cell.is_a?(Hash) ? cell.merge('value' => Array(cell['options']).first) : cell
            end
          end
        end

        # Cf. getMaterialData: the sample's amounts in g, mol and l; equivalents are filled in from the masses.
        def material_cell(link)
          group = @scheme.group(link)
          material = @scheme.material(link)
          values = {
            'mass' => material.amount_g, 'amount' => material.amount_mol, 'volume' => material.amount_l,
            'equivalent' => link.reference ? 1 : 0, 'concentration' => concentration(material)
          }
          cell = ENTRIES.fetch(group).index_with { |entry| { 'value' => nil, 'unit' => UNITS[entry] } }
          VariationCells.store!(cell, values.slice(*ENTRIES.fetch(group)))
          cell.merge('aux' => aux(link, group))
        end

        def concentration(material)
          volume = @scheme.concentration_volume
          material.amount_mol && volume ? material.amount_mol / volume : nil
        end

        # Cf. getMaterialAux.
        def aux(link, group)
          sample = link.sample
          {
            'coefficient' => link.coefficient, 'isReference' => link.reference || false, 'loading' => nil,
            'purity' => sample.purity, 'density' => sample.density, 'molarity' => sample.molarity_value,
            'molecularWeight' => Stoichiometry::Entries.molecular_weight(sample),
            'sumFormula' => sample.decoupled ? sample.sum_formula.to_s : sample.molecule&.sum_formular,
            'gasType' => 'off', 'vesselVolume' => nil, 'materialType' => group
          }
        end

        def column_default(group, key)
          case group
          when 'properties' then base_property(key)
          when 'metadata' then metadata(key, { 'note' => '' }, 1, 1)
          when 'segments' then segments[key]
          else material_cell(@scheme.link(key.to_i))
          end
        end

        # A material added to an existing row relates to that row's reference; a product carries no result.
        def complete_material!(row, group, key)
          cell = row[group][key]
          return clear!(cell) if group == 'products'
          return VariationCells.update_equivalents!(row) if cell.dig('aux', 'isReference')

          reference = VariationCells.reference(row)
          return unless reference && cell.key?('equivalent')

          VariationCells.store!(cell, 'equivalent' => VariationCells.equivalent(cell, reference))
        end

        def clear!(cell)
          (ENTRIES['products'] & cell.keys).each { |entry| cell[entry] = cell[entry].merge('value' => nil) }
        end
      end
    end
  end
end
