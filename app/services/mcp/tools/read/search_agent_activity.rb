# frozen_string_literal: true

module Mcp
  module Tools
    module Read
      # The agent's own log of earlier tool calls, searched like the activity view of the ELN (cf. ActionSearch).
      class SearchAgentActivity < ReadTool
        include LogVisibility

        DEFAULT_ACTIVITY_LIMIT = 20
        MAX_ACTIVITY_LIMIT = 50
        # Calls are checked for visibility a batch at a time; a page stops after SCAN_LIMIT calls even if short.
        SCAN_BATCH = 100
        SCAN_LIMIT = 500
        MAX_CHANGES = 10
        MAX_MESSAGE = 300
        # Calls that only look at the log; listing them would bury the calls that did something.
        LOG_TOOLS = %w[search_agent_activity get_action_status].freeze
        STATUSES = AgentAction::STATUSES - %w[running]

        tool 'search_agent_activity',
             description: <<~TEXT.squish,
               Search earlier tool calls, newest first: an agent token sees only its own, and only those naming
               records it may still read. query words must all occur in the tool name, arguments, write result or
               error (case- and accent-insensitive). Filter by tool_name, status, from/to dates, or element_type +
               element_id (calls that changed the element, its analyses or files). Each hit has action_id, status,
               its changes with urls, and where the query matched. Page with before_id.
             TEXT
             input_schema: {
               properties: {
                 query: { type: 'string' },
                 tool_name: { type: 'string' },
                 status: { type: 'string', enum: STATUSES },
                 write_only: { type: 'boolean', default: false },
                 element_type: ELEMENT_TYPE_SCHEMA,
                 element_id: { type: 'integer' },
                 from: { type: 'string', description: 'ISO 8601 date or time' },
                 to: { type: 'string', description: 'ISO 8601 date or time; a date covers the whole day' },
                 limit: { type: 'integer', minimum: 1, maximum: MAX_ACTIVITY_LIMIT, default: DEFAULT_ACTIVITY_LIMIT },
                 before_id: { type: 'integer', description: 'next_before_id of the previous page' },
               },
             },
             read_only: true

        def call(arguments)
          permissions.readable_actions(user).expire_stale!
          search = ActionSearch.new(logged_actions, filters(arguments))
          rows, next_before_id = page(search.relation, arguments)
          prune(hits: hits(rows, search), next_before_id: next_before_id)
        rescue ActionSearch::InvalidFilter => e
          raise ToolError, e.message
        end

        private

        def logged_actions
          permissions.readable_actions(user).where.not(status: 'running').where.not(tool_name: LOG_TOOLS)
        end

        def filters(arguments)
          if arguments.key?('element_type') || arguments.key?('element_id')
            element_type!(arguments)
            id_arg!(arguments, 'element_id')
          end
          status = arguments['status']
          raise ToolError, "status must be one of: #{STATUSES.join(', ')}" if status && STATUSES.exclude?(status)

          { q: arguments['query'], write_only: arguments['write_only'] == true }
            .merge(arguments.slice('tool_name', 'status', 'from', 'to', 'element_type', 'element_id'))
        end

        # Counts would tell of hidden calls, so the page has a cursor only.
        # @return [Array(Array<AgentAction>, Integer)] the visible actions of the page, newest first, and the cursor
        #   of the next page
        def page(relation, arguments)
          limit = [integer_arg(arguments, 'limit', default: DEFAULT_ACTIVITY_LIMIT, min: 1), MAX_ACTIVITY_LIMIT].min
          cursor = integer_arg(arguments, 'before_id', default: nil, min: 1)
          rows = []
          scanned = 0
          loop do
            batch = (cursor ? relation.where(id: ...cursor) : relation).order(id: :desc).limit(SCAN_BATCH).to_a
            rows.concat(visible_actions(batch))
            scanned += batch.size
            cursor = batch.last&.id
            return [rows.first(limit), rows[limit - 1].id] if rows.size > limit
            return [rows, nil] if batch.size < SCAN_BATCH
            return [rows, cursor] if scanned >= SCAN_LIMIT
          end
        end

        def hits(actions, search)
          changes = labelled_changes(actions)
          actions.map { |action| hit(action, search.match(action), changes[action.id]) }
        end

        def hit(action, match, changes)
          entry = {
            action_id: action.id, tool_name: action.tool_name, status: action.status, write: action.write,
            created_at: action.created_at.iso8601, match: match, error: action.error&.truncate(MAX_MESSAGE),
            rejection_reason: action.rejection_reason&.truncate(MAX_MESSAGE)
          }
          return entry unless action.write

          entry.merge(changes: changes, changes_total: action.record_changes.size, review_url: review_url(action))
        end

        # @return [Hash{Integer => Array<Hash>}] the first changes of each action, labelled where the token may read
        def labelled_changes(actions)
          listed = actions.to_h { |action| [action.id, action.record_changes.first(MAX_CHANGES)] }
          entries = ActionLogPresenter.new(user).change_entries(listed.values.flatten)
          readable = readable_records(entries)
          listed.transform_values do |changes|
            entries.shift(changes.size).map { |entry| change_entry(entry, readable) }
          end
        end

        # A label only for a record the token may read: an element at full detail, the element an analysis or file
        # is on, or a collection.
        def change_entry(entry, readable)
          owner = entry[:target_type] && [entry[:target_type], entry[:target_id]]
          {
            type: entry[:type].underscore, id: entry[:id], action: entry[:action],
            label: (entry[:label] if readable.include?(subject(entry))),
            collection_id: (entry[:collection_id] if entry[:action] == 'added_to_collection'),
            element: owner && { type: owner.first.underscore, id: owner.last }
          }
        end

        # @return [Array(String, Integer)] model name and id of the record a change entry is named after
        def subject(entry)
          entry[:target_type] ? [entry[:target_type], entry[:target_id]] : [entry[:type], entry[:id]]
        end

        # @return [Set<Array(String, Integer)>] the subjects whose labels the token may see
        def readable_records(entries)
          ids = entries.map { |entry| subject(entry) }.group_by(&:first).transform_values { |pairs| pairs.map(&:last) }
          (readable_elements(ids) + readable_collections(ids.fetch('Collection', []))).to_set
        end

        def readable_elements(ids)
          ELEMENT_TYPES.flat_map do |type, config|
            readable_ids(type, ids.fetch(config[:model], [])).map { |id| [config[:model], id] }
          end
        end

        def readable_collections(ids)
          ids.empty? ? [] : (readable_collection_ids & ids).map { |id| ['Collection', id] }
        end

        def readable_ids(type, ids)
          return [] if ids.empty?

          elements_in(type, full_detail_collection_ids(type)).where(id: ids).pluck(:id)
        end

        def review_url(action)
          "#{Rails.application.config.root_url.to_s.chomp('/')}/mydb?agent_action=#{action.id}"
        end
      end
    end
  end
end
