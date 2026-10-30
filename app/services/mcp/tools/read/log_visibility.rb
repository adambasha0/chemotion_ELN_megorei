# frozen_string_literal: true

module Mcp
  module Tools
    module Read
      # Which earlier calls of its lineage an agent may look back on: only those whose every named record
      # (cf. ActionReferences) it could read now, so narrowing a token's collections narrows its history too.
      # A record the call created and that is gone since names nothing; a call naming something that cannot be
      # placed, or a record of a type no read tool serves, is hidden.
      module LogVisibility
        MODEL_TYPES = ReadTool::ELEMENT_TYPES.to_h { |type, config| [config[:model], type] }.freeze
        OWNED_TYPES = %w[Container Attachment Comment].freeze
        # Calls that only look at the log: they would bury the calls that did something, and their results show
        # calls that may be hidden now.
        LOG_TOOLS = %w[search_agent_activity get_action_status].freeze
        CONTAINER_ROOTS = <<~SQL.squish
          WITH RECURSIVE chain(start_id, parent_id, containable_type, containable_id) AS (
            SELECT id, parent_id, containable_type, containable_id FROM containers
            WHERE id IN (:ids) AND deleted_at IS NULL
            UNION ALL
            SELECT chain.start_id, containers.parent_id, containers.containable_type, containers.containable_id
            FROM containers JOIN chain ON containers.id = chain.parent_id WHERE containers.deleted_at IS NULL
          )
          SELECT start_id, containable_type, containable_id FROM chain WHERE parent_id IS NULL
        SQL

        private

        # @param actions [Array<AgentAction>] at most a page; the records of all of them are looked up together
        # @return [Array<AgentAction>] the visible ones, in the given order
        def visible_actions(actions)
          refs = actions.to_h { |action| [action.id, ActionReferences.of(action)] }
          lookup = record_lookup(refs.values.compact.flatten)
          actions.select { |action| refs[action.id]&.all? { |ref| ref_visible?(ref, lookup) } }
        end

        # @return [Hash] readable: the elements and collections the agent may read now; owners: the element of each
        #   existing analysis, file and comment; existing: the named records that still exist
        def record_lookup(refs)
          by_type = refs.group_by(&:type).transform_values { |list| list.map(&:id).uniq }
          owners = owners_of(by_type)
          readable = reachable_records(by_type, owners.values.compact)
          { readable: readable, owners: owners,
            existing: readable.keys.to_set + owners.keys + existing_records(by_type) }
        end

        def ref_visible?(ref, lookup)
          key = [ref.type, ref.id]
          target = OWNED_TYPES.include?(ref.type) ? lookup[:owners][key] : key
          lookup[:readable][target] || (ref.created && known_type?(ref.type) && lookup[:existing].exclude?(key))
        end

        def known_type?(type)
          MODEL_TYPES.key?(type) || OWNED_TYPES.include?(type) || type == 'Collection'
        end

        # @return [Hash{Array(String, Integer) => Array(String, Integer), nil}] each existing owned record and the
        #   element it belongs to
        def owners_of(by_type)
          comments = Comment.where(id: by_type.fetch('Comment', [])).pluck(:id, :commentable_type, :commentable_id)
          attachments = Attachment.where(id: by_type.fetch('Attachment', []))
                                  .pluck(:id, :attachable_type, :attachable_id)
          on_datasets = attachments.select { |row| row[1] == 'Container' }.map(&:last)
          roots = container_roots(by_type.fetch('Container', []) + on_datasets)
          owners = roots.transform_keys { |id| ['Container', id] }
          comments.each { |id, type, owner_id| owners[['Comment', id]] = [type, owner_id] }
          attachments.each do |id, type, owner_id|
            owners[['Attachment', id]] = type == 'Container' ? roots[owner_id] : [type, owner_id]
          end
          owners
        end

        # @return [Hash{Integer => Array(String, Integer)}] container id => the element its tree hangs on
        def container_roots(ids)
          return {} if ids.empty?

          sql = ActiveRecord::Base.sanitize_sql_array([CONTAINER_ROOTS, { ids: ids.uniq }])
          ActiveRecord::Base.connection.select_rows(sql).to_h { |id, type, owner_id| [id, [type, owner_id]] }
        end

        # @return [Hash{Array(String, Integer) => true}] the elements and collections the agent may read now
        def reachable_records(by_type, owner_keys)
          wanted = owner_keys.group_by(&:first).transform_values { |keys| keys.map(&:last) }
          keys = MODEL_TYPES.flat_map do |model, type|
            reachable_elements(type, (by_type.fetch(model, []) + wanted.fetch(model, [])).uniq).map { |id| [model, id] }
          end
          (keys + reachable_collections(by_type.fetch('Collection', [])) +
            reachable_molecules(by_type.fetch('Molecule', []))).index_with(true)
        end

        def reachable_elements(type, ids)
          ids.empty? ? [] : elements_in(type, full_detail_collection_ids(type)).where(id: ids).pluck(:id)
        end

        def reachable_collections(ids)
          ids.empty? ? [] : (readable_collection_ids & ids).map { |id| ['Collection', id] }
        end

        # Cf. GetStructureImage#locate_molecule: a molecule is readable through a full-detail sample that uses it.
        def reachable_molecules(ids)
          return [] if ids.empty?

          samples = elements_in('sample', full_detail_collection_ids('sample'))
          samples.where(molecule_id: ids).distinct.pluck(:molecule_id).map { |id| ['Molecule', id] }
        end

        # @return [Array<Array(String, Integer)>] the named elements and collections that still exist
        def existing_records(by_type)
          (MODEL_TYPES.keys + ['Collection']).flat_map do |model|
            ids = by_type.fetch(model, [])
            ids.empty? ? [] : model.constantize.where(id: ids).pluck(:id).map { |id| [model, id] }
          end
        end
      end
    end
  end
end
