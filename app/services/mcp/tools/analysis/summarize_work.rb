# frozen_string_literal: true

module Mcp
  module Tools
    module Analysis
      class SummarizeWork < AnalysisTool
        DEFAULT_DAYS = 7
        TYPES = %w[sample reaction research_plan].freeze

        tool 'summarize_work',
             description: <<~TEXT.squish,
               Digest of the lab work in a time window, for progress reports and "what did I do this week"
               questions, computed by the ELN in one call. Returns counts of samples, reactions and research plans
               created and updated (modified in the window but created before it); the reactions with status,
               temperature (°C), duration (h), solvents, starting materials and products with yield (%) and
               analyses counted by kind (e.g. "1H NMR": 2); the research plans and the other samples touched; and
               open_items: reactions without status or still Planned/Running, products without analysis or without
               yield (of reactions not Planned, Running or Not Successful) and samples without any amount. Lists
               stop at 50 entries and open items consider the 500 most recently updated reactions; truncated gives
               the full count of each cut list. Samples are counted as in the ELN sample list (not those that are
               only reactants or solvents). Defaults: the last 7 days, all readable collections, only elements the
               user created; with created_by_me false every entry carries the creator's name as owner. All numbers come from the ELN; report them rather than recomputing them.
             TEXT
             input_schema: {
               properties: {
                 since: { type: 'string', description: 'Start, ISO 8601 date or time (default: 7 days before until)' },
                 until: { type: 'string', description: 'End, ISO 8601 date (inclusive) or time (default: now)' },
                 collection_id: { type: 'integer', description: 'Only this collection (default: all readable)' },
                 created_by_me: {
                   type: 'boolean', default: true,
                   description: 'Only elements the user created; false adds shared elements created by others'
                 },
               },
             },
             read_only: true

        def call(arguments)
          window = window_arg(arguments)
          mine = boolean_arg(arguments, 'created_by_me', default: true)
          collection = arguments['collection_id'].nil? ? nil : readable_collection!(id_arg!(arguments, 'collection_id'))
          touched = TYPES.index_with { |type| touched(scope_for(type, collection, mine), window) }
          result = {
            window: { since: window.begin.iso8601, until: window.end.iso8601, created_by_me: mine,
                      collection_id: collection&.id },
            counts: TYPES.index_with { |type| counts(touched[type], window) },
            **digest(touched, window, !mine),
            yield_source: Yields::SOURCE,
            skipped_restricted_collections: skipped_restricted(TYPES, within: collection && [collection.id]),
          }
          prune(result)
        end

        private

        def digest(touched, window, owners)
          reactions = touched['reaction'].includes(:creator).order(updated_at: :desc, id: :desc)
                                         .limit(WorkDigest::REACTION_CAP).to_a
          WorkDigest.new(reactions, visible: materials_visible(reactions.map(&:id)), window: window, owners: owners)
                    .lists(touched)
        end

        def scope_for(type, collection, mine)
          ids = full_ids(type)
          ids &= [collection.id] if collection
          scope = elements_in(type, ids)
          scope = scope.sample_or_startmat_or_products if type == 'sample'
          mine ? scope.where(created_by: user.id) : scope
        end

        def touched(scope, window)
          table = scope.arel_table
          scope.where(table[:created_at].between(window).or(table[:updated_at].between(window)))
        end

        def counts(scope, window)
          {
            created: scope.where(created_at: window).count,
            updated: scope.where(updated_at: window).where(scope.arel_table[:created_at].lt(window.begin)).count,
          }
        end

        # @return [Range<ActiveSupport::TimeWithZone>]
        def window_arg(arguments)
          finish = time_arg(arguments, 'until', end_of_day: true) || Time.current
          start = time_arg(arguments, 'since') || (finish - DEFAULT_DAYS.days)
          raise ToolError, 'since must be before until' unless start < finish

          start..finish
        end

        def time_arg(arguments, key, end_of_day: false)
          raw = arguments[key]
          return nil if raw.nil? || raw == ''
          raise ToolError, "#{key} must be an ISO 8601 date or time" unless raw.is_a?(String)

          if raw.match?(/\A\d{4}-\d{2}-\d{2}\z/)
            day = Date.iso8601(raw).in_time_zone
            return end_of_day ? day.end_of_day : day
          end
          Time.zone.iso8601(raw)
        rescue ArgumentError
          raise ToolError, "#{key} must be an ISO 8601 date or time, e.g. 2026-10-19 or 2026-10-19T08:00:00Z"
        end
      end
    end
  end
end
