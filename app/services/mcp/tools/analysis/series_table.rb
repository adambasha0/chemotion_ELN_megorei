# frozen_string_literal: true

module Mcp
  module Tools
    module Analysis
      # One flat row per reaction, with the unit in each column name. Materials are numbered per role in scheme
      # order (SM1, R1, S1, P1, ...); columns equal in every row are reported once as constant_columns.
      class SeriesTable
        PREFIX = { 'starting_material' => 'SM', 'reactant' => 'R', 'solvent' => 'S', 'product' => 'P' }.freeze
        MAIN_YIELD = 'P1 yield (%)'

        # @param rows [Array<Hash{String => Object}>] parameter columns per row
        # @return [Array(Hash, Array<String>)] the columns with one value in every row, and the names of the others
        def self.split(rows)
          keys = rows.flat_map(&:keys).uniq
          constant = keys.each_with_object({}) do |key, result|
            values = rows.map { |row| row[key] }
            result[key] = values.first if values.uniq.size == 1 && !values.first.nil?
          end
          [constant, keys - constant.keys]
        end

        def self.stats(values)
          return nil if values.empty?

          sorted = values.sort
          middle = sorted.size / 2
          median = sorted.size.odd? ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2.0
          { n: values.size, min: sorted.first, max: sorted.last, mean: (values.sum / values.size).round(1),
            median: median.round(1) }
        end

        # @param reactions [Array<Reaction>] in series order
        # @param materials [ReactionMaterials]
        # @param visible [Set<Integer>] reactions whose materials may be shown
        def initialize(reactions, materials, visible)
          @reactions = reactions
          @materials = materials
          @visible = visible
          @substances = {}
          @columns = reactions.to_h { |reaction| [reaction.id, columns(reaction)] }
        end

        def to_h
          constant, varying = self.class.split(@columns.values.pluck(:params))
          rows = @reactions.map { |reaction| row(reaction, varying) }
          {
            constant_columns: constant, varying_columns: varying, rows: rows, substances: @substances,
            summary: summary(rows)
          }
        end

        private

        def row(reaction, varying)
          columns = @columns.fetch(reaction.id)
          {
            'id' => reaction.id, 'short_label' => reaction.short_label, 'name' => reaction.name,
            'created_at' => reaction.created_at&.to_date&.iso8601, 'status' => reaction.status
          }.merge(columns[:params].slice(*varying), columns[:outcomes], 'variations' => columns[:variations])
        end

        def columns(reaction)
          params = condition_columns(reaction)
          return { params: params, outcomes: { 'materials_withheld' => true } } unless @visible.include?(reaction.id)

          outcomes = {}
          keys = {}
          counters = Hash.new(0)
          @materials.of(reaction.id).each do |item|
            role = @materials.role(item)
            key = keys[item.sample_id] = "#{PREFIX.fetch(role)}#{counters[role] += 1}"
            params[key] = substance(item.sample)
            role == 'product' ? outcomes.merge!(product_columns(key, item)) : params.merge!(material_columns(key, item))
          end
          { params: params, outcomes: outcomes, variations: VariationTable.new(reaction, keys).to_h }
        end

        def condition_columns(reaction)
          conditions = ReactionMaterials.conditions(reaction)
          temperature = conditions[:temperature] || {}
          duration = conditions[:duration] || {}
          {
            'temperature (°C)' => celsius_column(temperature), 'temperature' => temperature[:text],
            'duration (h)' => duration[:value], 'duration' => duration[:text],
            'conditions' => conditions[:conditions], 'solvent (text)' => reaction.solvent.presence
          }.compact
        end

        def celsius_column(temperature)
          return temperature[:value] if temperature[:value]

          "#{temperature[:min]} to #{temperature[:max]}" if temperature[:min]
        end

        def substance(sample)
          name = @materials.name(sample)
          smiles = @materials.smiles(sample)
          @substances[name] ||= smiles if smiles
          name
        end

        def material_columns(key, item)
          sample = item.sample
          if @materials.role(item) == 'solvent'
            amount = @materials.amount(sample)
            return amount ? { "#{key} amount (#{amount[:unit]})" => amount[:value] } : {}
          end
          { 'reference' => (key if item.reference), "#{key} equivalent" => @materials.equivalent(item),
            "#{key} amount (mmol)" => @materials.mmol(sample) }.compact
        end

        def product_columns(key, item)
          shown, uncapped = @materials.yield_of(item)
          isolated = @materials.isolated(item.sample)
          {
            "#{key} yield (%)" => shown, "#{key} yield uncapped (%)" => uncapped,
            "#{key} isolated (#{isolated&.dig(:unit)})" => isolated&.dig(:value),
            "#{key} analyses" => @materials.analyses(item.sample_id).presence
          }.compact
        end

        def summary(rows)
          stats, best = yield_stats(rows)
          {
            MAIN_YIELD => stats, best_reaction: best&.slice('id', 'short_label', MAIN_YIELD),
            without_yield: rows.reject { |row| row[MAIN_YIELD] }.pluck('id'), variations: variations_summary(rows)
          }
        end

        def variations_summary(rows)
          variations = rows.flat_map do |row|
            Array(row.dig('variations', :rows)).map { |variation| variation.merge('reaction_id' => row['id']) }
          end
          return nil if variations.empty?

          stats, best = yield_stats(variations)
          { n: variations.size, MAIN_YIELD => stats, best: best&.slice('reaction_id', 'id', MAIN_YIELD) }
        end

        # @return [Array(Hash, Hash)] statistics of the P1 yields and the entry with the highest one
        def yield_stats(entries)
          with_yield = entries.select { |entry| entry[MAIN_YIELD] }
          [self.class.stats(with_yield.pluck(MAIN_YIELD)), with_yield.max_by { |entry| entry[MAIN_YIELD] }]
        end
      end
    end
  end
end
