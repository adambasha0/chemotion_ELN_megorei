# frozen_string_literal: true

module Mcp
  module Tools
    module Read
      class SearchElements < ReadTool
        MATCH_SQL = {
          'sample' => <<~SQL.squish,
            samples.name ILIKE :q OR samples.short_label ILIKE :q OR samples.external_label ILIKE :q
            OR samples.sum_formula ILIKE :q OR samples.xref ->> 'cas' ILIKE :q
            OR molecules.iupac_name ILIKE :q OR molecules.sum_formular ILIKE :q
            OR molecules.cano_smiles ILIKE :q OR molecules.inchikey ILIKE :q OR molecule_names.name ILIKE :q
          SQL
          'reaction' => 'reactions.name ILIKE :q OR reactions.short_label ILIKE :q',
          'research_plan' => 'research_plans.name ILIKE :q OR research_plans.short_label ILIKE :q',
        }.freeze

        tool 'search_elements',
             description: <<~TEXT.squish,
               Find samples (default), reactions or research plans by a case-insensitive substring. Matches name,
               short_label and, for samples, external_label, CAS number, molecule name, IUPAC name, sum formula,
               SMILES and InChIKey; reactions and research plans match name and short_label. Searches every
               collection the user can read, or only collection_id. Returns the same compact entries as
               list_elements (including created_at) plus the total number of matches, newest created first by
               default; sort changes the order. Collections shared with a restricted detail level
               are skipped and reported in skipped_restricted_collections.
             TEXT
             input_schema: {
               properties: {
                 query: { type: 'string', description: 'Text to look for, e.g. a name, formula, SMILES or CAS number' },
                 element_type: ELEMENT_TYPE_SCHEMA.merge(default: 'sample', description: 'What to search'),
                 collection_id: { type: 'integer', description: 'Restrict the search to this collection' },
                 limit: { type: 'integer', minimum: 1, maximum: MAX_LIMIT, default: DEFAULT_LIMIT },
                 offset: { type: 'integer', minimum: 0, default: 0 },
                 sort: SORT_SCHEMA,
               },
               required: %w[query],
             },
             read_only: true

        def call(arguments)
          query = query_arg!(arguments)
          type = element_type!(arguments, default: 'sample')
          limit, offset = paging(arguments)
          collection_ids, skipped = searchable_collections(arguments, type)
          sort = sort_arg(arguments)
          scope = sorted(matches(type, collection_ids, query), sort)
          items = scope.offset(offset).limit(limit).map { |element| compact_entry(element, type) }
          result = { query: query, element_type: type, total: scope.count, sort: sort, limit: limit, offset: offset,
                     items: items }
          skipped.any? ? result.merge(skipped_restricted_collections: skipped) : result
        end

        private

        def query_arg!(arguments)
          query = fetch_arg!(arguments, :query)
          raise ToolError, 'query must be a string' unless query.is_a?(String)

          query.strip.presence || raise(ToolError, 'Missing required argument: query')
        end

        # @return [Array(Array<Integer>, Array<Integer>)] collection ids to search, readable ids skipped as restricted
        def searchable_collections(arguments, type)
          if arguments['collection_id'].present?
            return [[detail_collection!(id_arg!(arguments, 'collection_id'), type).id], []]
          end

          full = full_detail_collection_ids(type)
          [full, (readable_collection_ids - full).sort]
        end

        def matches(type, collection_ids, query)
          pattern = "%#{ActiveRecord::Base.sanitize_sql_like(query)}%"
          scope = elements_in(type, collection_ids)
          scope = scope.left_joins(:molecule, :molecule_name).includes(:molecule, :molecule_name) if type == 'sample'
          scope.where(MATCH_SQL.fetch(type), q: pattern)
        end
      end
    end
  end
end
