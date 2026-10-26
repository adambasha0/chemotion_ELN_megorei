# frozen_string_literal: true

module Mcp
  module Tools
    module Read
      class ListCollections < ReadTool
        tool 'list_collections',
             description: <<~TEXT.squish,
               List the signed-in user's collections: their own collections as a tree (children are nested;
               the locked collection with all_elements: true holds every element the user owns) and the
               collections other users or groups shared with them. Shared collections carry the permission
               level and per-type detail levels; elements of a collection whose detail level is below 10 are
               restricted and cannot be read through this server. Call this first to get the collection ids
               needed by list_elements and search_elements.
             TEXT
             input_schema: { properties: {} },
             read_only: true

        def call(_arguments)
          { own: own_tree, shared_with_me: shared }
        end

        private

        def own_tree
          collections = Collection.own_collections_for(user).where(id: readable_collection_ids).to_a
          by_parent = collections.group_by { |collection| parent_id(collection) }
          known = collections.to_set(&:id)
          roots = collections.select { |collection| (parent = parent_id(collection)).nil? || known.exclude?(parent) }
          roots.map { |collection| node(collection, by_parent) }
        end

        def node(collection, by_parent)
          children = by_parent.fetch(collection.id, []).map { |child| node(child, by_parent) }
          prune(
            id: collection.id, label: collection.label,
            locked: collection.is_locked || nil,
            all_elements: (collection.is_locked && collection.label == 'All') || nil,
            children: children
          )
        end

        def shared
          collections = Collection.serialized_shared_collections_for(user).where(id: readable_collection_ids).to_a
          levels = detail_levels(collections.map(&:id))
          known = collections.to_set(&:id)
          collections.map { |collection| shared_entry(collection, levels.fetch(collection.id, {}), known) }
        end

        def shared_entry(collection, levels, known)
          parent = parent_id(collection)
          prune(
            id: collection.id, label: collection.label,
            owner: collection[:owner_name],
            permission: CollectionShare::PERMISSION_LEVELS.key(collection[:permission_level])&.to_s,
            permission_level: collection[:permission_level],
            detail_level: levels,
            full_detail: levels.values.all? { |level| level >= FULL_DETAIL },
            via_group: collection[:shared_via_group] || nil,
            locked: collection.is_locked || nil,
            parent_id: (parent if known.include?(parent))
          )
        end

        def parent_id(collection)
          collection.ancestry.to_s.split('/').last&.to_i
        end

        # Highest level over the user's own and group shares, as Collection#detail_levels_for_user reduces them.
        def detail_levels(collection_ids)
          columns = ELEMENT_TYPES.transform_values { |config| config[:detail_key] }
          maxima = columns.values.map { |column| Arel.sql("MAX(#{column})") }
          rows = CollectionShare.shared_with(user).where(collection_id: collection_ids)
                                .group(:collection_id).pluck(:collection_id, *maxima)
          rows.to_h { |id, *values| [id, columns.keys.zip(values).to_h] }
        end
      end
    end
  end
end
