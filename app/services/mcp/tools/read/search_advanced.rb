# frozen_string_literal: true

module Mcp
  module Tools
    module Read
      # Field criteria over one collection through the ELN's own advanced search (Usecases::Search), so the ids match
      # those of the search modal. The collection must be readable by the token at full detail for element_type.
      class SearchAdvanced < ReadTool
        MAX_CRITERIA = 10
        TEXT_MATCHES = { 'contains' => 'ILIKE', 'not_contains' => 'NOT ILIKE', 'equals' => '=' }.freeze
        NUMBER_MATCHES = { 'equals' => '=', '>' => '>', '<' => '<', '>=' => '>=', '<=' => '<=' }.freeze
        LINKS = { 'and' => 'AND', 'or' => 'OR' }.freeze
        TABLES = { 'sample' => 'samples', 'reaction' => 'reactions', 'research_plan' => 'research_plans' }.freeze
        # Private notes (content) and json columns searched by a sub-key; cas and text are the sub-keys offered.
        LEFT_OUT = %w[content xref stereo solvent body].freeze
        SUB_KEY_FIELDS = {
          'sample' => { 'cas' => { 'column' => 'xref', 'opt' => 'cas' } },
          'research_plan' => { 'text' => { 'column' => 'body', 'opt' => 'ops' } },
        }.freeze
        ANALYSIS_FIELDS = {
          'analysis_kind' => 'kind', 'analysis_status' => 'status', 'analysis_name' => 'name',
          'analysis_instrument' => 'instrument', 'analysis_description' => 'description',
          'analysis_content' => 'plain_text_content'
        }.freeze
        BOOLEAN_FIELDS = %w[is_top_secret decoupled inventory_sample dry_solvent].freeze
        RANGE_FIELDS = %w[melting_point boiling_point].freeze
        UNITS = {
          'target_amount_value' => %w[g mg mol mmol l ml], 'temperature' => ['°C', '°F', 'K'],
          'duration' => %w[Hour(s) Minute(s) Second(s) Day(s) Week(s)]
        }.freeze
        NUMBER_FIELDS = (%w[density molarity_value purity molecular_mass] + UNITS.keys).freeze
        RANGE = /\A\s*(-?\d+(?:\.\d+)?)\s*(?:-\s*(-?\d+(?:\.\d+)?))?\s*\z/.freeze

        # @return [Hash{String => Hash}] field name => the field of an advanced_params entry
        def self.fields(type)
          table = TABLES.fetch(type)
          columns = (API::WL_TABLES.fetch(table) - LEFT_OUT).index_with { |column| { 'column' => column } }
          columns.merge(SUB_KEY_FIELDS.fetch(type, {})).transform_values { |field| field.merge('table' => table) }
                 .merge(ANALYSIS_FIELDS.transform_values { |column| { 'table' => 'containers', 'column' => column } })
        end

        FIELD_NAMES = TABLES.keys.flat_map { |type| fields(type).keys }.uniq.freeze

        tool 'search_advanced',
             description: <<~TEXT.squish,
               Find samples, reactions or research plans in one collection by field criteria with the ELN's
               advanced search, e.g. purity >= 0.95 or analysis_kind contains NMR. Text: contains (case-insensitive),
               not_contains, equals; numbers: equals, <, >, <=, >=; melting_point, boiling_point: a range "100-120";
               booleans: true or false. Criteria join by link (default and).
             TEXT
             input_schema: {
               properties: {
                 collection_id: { type: 'integer' },
                 element_type: ELEMENT_TYPE_SCHEMA,
                 criteria: {
                   type: 'array',
                   minItems: 1,
                   maxItems: MAX_CRITERIA,
                   items: {
                     type: 'object',
                     required: %w[field value],
                     properties: {
                       field: { type: 'string', enum: FIELD_NAMES },
                       match: { type: 'string', enum: TEXT_MATCHES.keys | NUMBER_MATCHES.keys },
                       value: { type: %w[string number boolean] },
                       unit: { type: 'string', description: UNITS.map { |f, u| "#{f}: #{u.join(' ')}" }.join('; ') },
                       link: { type: 'string', enum: LINKS.keys },
                     },
                   },
                 },
                 limit: { type: 'integer', minimum: 1, maximum: MAX_LIMIT, default: DEFAULT_LIMIT },
                 offset: { type: 'integer', minimum: 0, default: 0 },
               },
               required: %w[collection_id element_type criteria],
             },
             read_only: true

        def call(arguments)
          type = element_type!(arguments)
          collection = detail_collection!(id_arg!(arguments, 'collection_id'), type)
          criteria = criteria!(arguments, type)
          limit, offset = paging(arguments)
          ids = matching_ids(collection, criteria)
          page = ids[offset, limit] || []
          elements = ELEMENT_TYPES.fetch(type)[:model].constantize.where(id: page).index_by(&:id)
          { element_type: type, collection_id: collection.id, total: ids.size, limit: limit, offset: offset,
            items: page.filter_map { |id| elements[id] }.map { |element| compact_entry(element, type) } }
        end

        private

        def criteria!(arguments, type)
          raw = fetch_arg!(arguments, :criteria)
          unless raw.is_a?(Array) && raw.size.between?(1, MAX_CRITERIA) && raw.all?(Hash)
            raise ToolError, "criteria must be a list of 1 to #{MAX_CRITERIA} objects"
          end

          fields = self.class.fields(type)
          raw.each_with_index.map do |criterion, index|
            criterion!(criterion, "criteria[#{index}]", fields, index).merge('table' => TABLES.fetch(type))
          end
        end

        # One advanced_params entry as the search modal sends it; the first criterion has no link.
        def criterion!(raw, path, fields, index)
          name = raw['field']
          field = fields[name] || raise(ToolError, "#{path}.field must be one of: #{fields.keys.join(', ')}")
          match, value = match_and_value!(name, raw, path)
          {
            'link' => index.zero? ? '' : choice!(LINKS, raw['link'] || 'and', "#{path}.link"),
            'match' => match, 'value' => value, 'unit' => unit!(name, raw['unit'], path),
            'element_id' => 0, 'field' => field.dup, 'sub_values' => [], 'available_options' => []
          }
        end

        # @return [Array(String, String)] the SQL match and the value as the search takes them
        def match_and_value!(name, raw, path)
          value = raw['value'].to_s.strip
          raise ToolError, "#{path}.value is required" if value.empty?
          return ['=', boolean!(value, path)] if BOOLEAN_FIELDS.include?(name)
          return ['=', range!(value, path)] if RANGE_FIELDS.include?(name)
          return [choice!(NUMBER_MATCHES, raw['match'] || 'equals', "#{path}.match"), number!(value, path)] if
            NUMBER_FIELDS.include?(name)

          [choice!(TEXT_MATCHES, raw['match'] || 'contains', "#{path}.match"), value]
        end

        def number!(value, path)
          return value if value.match?(/\A-?\d+(\.\d+)?\z/)

          raise ToolError, "#{path}.value must be a number"
        end

        def boolean!(value, path)
          return value.downcase if %w[true false].include?(value.downcase)

          raise ToolError, "#{path}.value must be true or false"
        end

        # The search reads a range as "low - high".
        def range!(value, path)
          low, high = value.match(RANGE)&.captures
          raise ToolError, "#{path}.value must be a range like 100-120" unless low

          "#{low} - #{high || low}"
        end

        def unit!(name, unit, path)
          units = UNITS[name]
          return '' unless units
          return units.first if unit.blank?
          return unit if units.include?(unit)

          raise ToolError, "#{path}.unit must be one of: #{units.join(', ')}"
        end

        def choice!(choices, value, path)
          choices[value] || raise(ToolError, "#{path} must be one of: #{choices.keys.join(', ')}")
        end

        # Every matching id once, in the order of the ELN's search. Only the id step of AdvancedSearch#perform! runs:
        # the rest collects related elements and renders list entries, and fails for research plans.
        def matching_ids(collection, criteria)
          conditions = Usecases::Search::ConditionsForAdvancedSearch.new(
            detail_levels: collection.detail_levels_for_user(user), params: criteria,
          ).filter!
          raise ToolError, conditions[:error] if conditions[:error].present?

          search = Usecases::Search::AdvancedSearch.new(
            collection_id: collection.id, user: user, params: { collection_id: collection.id }, conditions: conditions,
          )
          ActiveRecord::Base.transaction(requires_new: true) { search.send(:basic_scope) }.uniq
        rescue ActiveRecord::StatementInvalid => e
          Rails.logger.error("[MCP] search_advanced: #{e.message}")
          raise ToolError, 'The search could not run; check the values and units of the criteria'
        end
      end
    end
  end
end
