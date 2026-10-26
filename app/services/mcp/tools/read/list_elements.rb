# frozen_string_literal: true

module Mcp
  module Tools
    module Read
      class ListElements < ReadTool
        tool 'list_elements',
             description: <<~TEXT.squish,
               List the samples, reactions or research plans of one collection as compact entries (id, short_label,
               name, created_at; samples also molecule_name, formula and SMILES; reactions also status), with the
               total count for paging. Newest created first by default, so the first item is the latest created
               element; sort changes the order. Pass the id of the locked collection marked all_elements: true in
               list_collections to list everything the user owns. Samples that only occur as reactants or solvents of a reaction are
               not listed, as in the ELN sample list (use get_reaction for those). Use the id with get_sample,
               get_reaction or get_research_plan for full details. Fails for a collection that is not readable
               or is shared with a restricted detail level.
             TEXT
             input_schema: {
               properties: {
                 collection_id: { type: 'integer', description: 'Collection id from list_collections' },
                 element_type: ELEMENT_TYPE_SCHEMA.merge(description: 'What to list'),
                 limit: { type: 'integer', minimum: 1, maximum: MAX_LIMIT, default: DEFAULT_LIMIT },
                 offset: { type: 'integer', minimum: 0, default: 0 },
                 sort: SORT_SCHEMA,
               },
               required: %w[collection_id element_type],
             },
             read_only: true

        def call(arguments)
          type = element_type!(arguments)
          collection = detail_collection!(id_arg!(arguments, 'collection_id'), type)
          limit, offset = paging(arguments)
          sort = sort_arg(arguments)
          scope = sorted(scope_for(collection, type), sort)
          items = scope.offset(offset).limit(limit).map { |element| compact_entry(element, type) }
          { collection_id: collection.id, element_type: type, total: scope.count, sort: sort, limit: limit,
            offset: offset, items: items }
        end

        private

        def scope_for(collection, type)
          scope = elements_in(type, collection.id)
          return scope unless type == 'sample'

          scope.sample_or_startmat_or_products.includes(:molecule, :molecule_name)
        end
      end
    end
  end
end
