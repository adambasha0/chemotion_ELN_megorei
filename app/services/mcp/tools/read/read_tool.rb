# frozen_string_literal: true

module Mcp
  module Tools
    module Read
      # Base of the read tools: argument parsing, detail-level gating and output trimming.
      # Elements are only served at full detail (the level the entities need for name, short_label, amounts).
      class ReadTool < Mcp::Tool
        DEFAULT_LIMIT = 25
        MAX_LIMIT = 100
        FULL_DETAIL = Collection::OWNER_LEVEL

        ELEMENT_TYPES = {
          'sample' => {
            model: 'Sample', join_model: 'CollectionsSample', foreign_key: :sample_id,
            detail_key: :sample_detail_level
          },
          'reaction' => {
            model: 'Reaction', join_model: 'CollectionsReaction', foreign_key: :reaction_id,
            detail_key: :reaction_detail_level
          },
          'research_plan' => {
            model: 'ResearchPlan', join_model: 'CollectionsResearchPlan', foreign_key: :research_plan_id,
            detail_key: :researchplan_detail_level
          },
        }.freeze

        ELEMENT_TYPE_SCHEMA = { type: 'string', enum: ELEMENT_TYPES.keys }.freeze

        SORTS = %w[created_desc updated_desc name_asc].freeze
        SORT_SCHEMA = {
          type: 'string', enum: SORTS, default: 'created_desc',
          description: 'created_desc = newest created first (default); updated_desc = last modified first; ' \
                       'name_asc = alphabetical by name, unnamed last'
        }.freeze

        private

        def element_type!(arguments, default: nil)
          type = default ? (arguments['element_type'] || default) : fetch_arg!(arguments, :element_type)
          return type if ELEMENT_TYPES.key?(type)

          raise ToolError, "element_type must be one of: #{ELEMENT_TYPES.keys.join(', ')}"
        end

        def integer_arg(arguments, key, default:, min:)
          raw = arguments[key]
          return default if raw.nil?

          value = Integer(raw, exception: false)
          raise ToolError, "#{key} must be an integer >= #{min}" if value.nil? || value < min

          value
        end

        def id_arg!(arguments, key = 'id')
          integer_arg({ key => fetch_arg!(arguments, key) }, key, default: nil, min: 1)
        end

        def sort_arg(arguments)
          sort = arguments['sort'] || SORTS.first
          return sort if SORTS.include?(sort)

          raise ToolError, "sort must be one of: #{SORTS.join(', ')}"
        end

        def sorted(scope, sort)
          case sort
          when 'updated_desc' then scope.order(updated_at: :desc, id: :desc)
          when 'name_asc' then scope.order(Arel.sql(name_order(scope)), id: :asc)
          else scope.order(created_at: :desc, id: :desc)
          end
        end

        # Case-insensitive, with blank names last.
        def name_order(scope)
          "LOWER(NULLIF(#{scope.klass.table_name}.name, '')) ASC NULLS LAST"
        end

        # @return [Array(Integer, Integer)] limit (capped at MAX_LIMIT) and offset
        def paging(arguments)
          limit = [integer_arg(arguments, 'limit', default: DEFAULT_LIMIT, min: 1), MAX_LIMIT].min
          [limit, integer_arg(arguments, 'offset', default: 0, min: 0)]
        end

        # Same message for a missing and an unreadable record, so ids cannot be probed.
        def find_readable!(model, id)
          element = model.find_by(id: id)
          return element if element && readable?(element)

          raise ToolError, "#{model.model_name.human} #{id} not found or not readable"
        end

        def readable?(element)
          ElementPolicy.new(user, element).read? && permissions.element_readable?(element)
        end

        # @return [Hash{Class => Integer}] the user's best detail level per element class for +element+
        def full_detail_levels!(element)
          levels = ElementDetailLevelCalculator.new(user: user, element: element).detail_levels
          return levels if levels[element.class] >= FULL_DETAIL

          raise ToolError, "#{element.model_name.human} #{element.id} is shared with a restricted detail level " \
                           "(#{levels[element.class]} of #{FULL_DETAIL}); it is not available through MCP"
        end

        def full_detail?(element)
          ElementDetailLevelCalculator.new(user: user, element: element).detail_levels[element.class] >= FULL_DETAIL
        end

        def detail_collection!(collection_id, type)
          collection = readable_collection!(collection_id)
          level = collection.detail_levels_for_user(user)[ELEMENT_TYPES.fetch(type)[:detail_key]]
          return collection if level >= FULL_DETAIL

          raise ToolError, "Collection #{collection.id} is shared with a restricted #{type.tr('_', ' ')} detail " \
                           "level (#{level} of #{FULL_DETAIL}); its #{type.tr('_', ' ')}s are not available " \
                           'through MCP'
        end

        # Collections the user may read at full detail for +type+, within the token's restrictions.
        def full_detail_collection_ids(type)
          column = ELEMENT_TYPES.fetch(type)[:detail_key]
          shared = CollectionShare.shared_with(user).group(:collection_id)
                                  .having("MAX(#{column}) >= ?", FULL_DETAIL).select(:collection_id)
          ids = Collection.where(user_id: user.id).or(Collection.where(id: shared)).pluck(:id)
          permissions.readable_collection_ids(ids)
        end

        def elements_in(type, collection_ids)
          config = ELEMENT_TYPES.fetch(type)
          join = config[:join_model].constantize.where(collection_id: collection_ids).select(config[:foreign_key])
          config[:model].constantize.where(id: join)
        end

        def compact_entry(element, type)
          case type
          when 'sample' then sample_entry(element)
          when 'reaction' then prune(id: element.id, short_label: element.short_label, name: element.name,
                                     status: element.status, created_at: element.created_at&.iso8601)
          else prune(id: element.id, short_label: element.short_label, name: element.name,
                     created_at: element.created_at&.iso8601)
          end
        end

        def sample_entry(sample)
          prune(
            id: sample.id, short_label: sample.short_label, name: sample.name,
            molecule_name: sample.molecule_name&.name, formula: sample.molecule_sum_formular,
            smiles: sample.molecule&.cano_smiles, created_at: sample.created_at&.iso8601
          )
        end

        def reaction_role(reactions_sample)
          reactions_sample.type.to_s.delete_prefix('Reactions').delete_suffix('Sample').underscore
        end

        # Drops nil, blank and empty values so the model is not charged for them.
        def prune(value)
          case value
          when Hash
            value.each_with_object({}) do |(key, item), result|
              pruned = prune(item)
              result[key] = pruned unless blank_value?(pruned)
            end
          when Array then value.map { |item| prune(item) }
          when Float then value.round(6)
          else value
          end
        end

        def blank_value?(value)
          value.nil? || (value.respond_to?(:empty?) && value.empty?)
        end
      end
    end
  end
end
