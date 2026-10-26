# frozen_string_literal: true

module Mcp
  module Tools
    module Analysis
      class ReactionSeriesTable < AnalysisTool
        MAX_REACTIONS = 100

        tool 'reaction_series_table',
             description: <<~TEXT.squish,
               Comparison table of a reaction series (optimisation, screening or substrate scope), for questions
               such as "how did the yields of my Suzuki series depend on temperature?". Pass reaction_ids (in the
               order wanted) or a collection_id with an optional name_contains filter. Returns one flat row per
               reaction whose column names carry their units: temperature (°C), duration (h), materials numbered
               per role in scheme order (SM1, R1 = starting material / reactant: name, equivalent, amount (mmol);
               S1 = solvent: name, amount (ml); P1 = product: name, yield (%), isolated amount, analyses by kind).
               Columns with the same value in every reaction are given once in constant_columns; varying_columns
               names the parameters that change across the series, so the varied parameter can be read directly.
               substances maps material names to SMILES. ELN reaction variations appear as sub-rows under their
               reaction (only the columns that differ between variations, plus yields and notes). summary gives n,
               min, max, mean and median of the P1 yield, the best reaction and the reactions without a yield. All
               numbers come from the ELN; interpret them rather than recomputing them.
             TEXT
             input_schema: {
               properties: {
                 reaction_ids: {
                   type: 'array', items: { type: 'integer' }, minItems: 1, maxItems: MAX_REACTIONS,
                   description: 'Reactions to compare, in row order'
                 },
                 collection_id: { type: 'integer', description: 'Use the reactions of this collection instead' },
                 name_contains: {
                   type: 'string',
                   description: 'With collection_id: only reactions whose name or short_label contain this',
                 },
               },
             },
             read_only: true

        def call(arguments)
          reactions, scope = select_reactions(arguments)
          visible = materials_visible(reactions.map(&:id))
          table = SeriesTable.new(reactions, ReactionMaterials.new(visible.to_a), visible).to_h
          prune(scope.merge(reactions: reactions.size).merge(table).merge(yield_source: Yields::SOURCE))
        end

        private

        # @return [Array(Array<Reaction>, Hash)] the reactions in row order and a description of the selection
        def select_reactions(arguments)
          ids = arguments['reaction_ids']
          has_collection = !arguments['collection_id'].nil?
          raise ToolError, 'Pass either reaction_ids or collection_id, not both' if ids && has_collection
          return by_ids(ids) if ids
          return by_collection(arguments) if has_collection

          raise ToolError, 'Pass reaction_ids or collection_id'
        end

        def by_ids(raw)
          ids = reaction_ids!(raw)
          found = elements_in('reaction', full_ids('reaction')).where(id: ids).index_by(&:id)
          [ids.filter_map { |id| found[id] }, { not_found_or_not_readable: ids - found.keys }]
        end

        def reaction_ids!(raw)
          ids = Array.wrap(raw).map { |id| Integer(id.to_s, 10, exception: false) }
          raise ToolError, 'reaction_ids must be a non-empty array of reaction ids' if ids.empty? || ids.any?(&:nil?)
          raise ToolError, "reaction_ids takes at most #{MAX_REACTIONS} ids" if ids.size > MAX_REACTIONS

          ids.uniq
        end

        # The latest MAX_REACTIONS matching reactions, oldest first.
        def by_collection(arguments)
          collection = detail_collection!(id_arg!(arguments, 'collection_id'), 'reaction')
          scope = elements_in('reaction', [collection.id])
          text = arguments['name_contains']
          if text.present?
            pattern = "%#{ActiveRecord::Base.sanitize_sql_like(text.to_s)}%"
            scope = scope.where('reactions.name ILIKE :q OR reactions.short_label ILIKE :q', q: pattern)
          end
          total = scope.count
          reactions = scope.order(created_at: :desc, id: :desc).limit(MAX_REACTIONS).to_a.reverse
          [reactions, { collection_id: collection.id, name_contains: text.presence, total_matching: total,
                        truncated: total > MAX_REACTIONS ? "latest #{MAX_REACTIONS} of #{total} shown" : nil }]
        end
      end
    end
  end
end
