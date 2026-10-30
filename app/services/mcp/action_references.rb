# frozen_string_literal: true

module Mcp
  # The lab records an agent action names: in its record changes, in the changes of its proposal and by id in its
  # arguments (cf. Tools::Read::LogVisibility). nil when an argument names something this cannot place.
  module ActionReferences
    # created: the action created the record, so a record that no longer exists was reverted or deleted since.
    Ref = Struct.new(:type, :id, :created)

    # Argument keys that name a record of one type.
    KEY_TYPES = {
      'collection_id' => 'Collection', 'parent_id' => 'Collection',
      'sample_id' => 'Sample', 'sample_ids' => 'Sample', 'material_id' => 'Sample', 'product_id' => 'Sample',
      'reaction_id' => 'Reaction', 'reaction_ids' => 'Reaction',
      'research_plan_id' => 'ResearchPlan', 'research_plan_ids' => 'ResearchPlan',
      'analysis_id' => 'Container', 'dataset_id' => 'Container', 'attachment_id' => 'Attachment'
    }.freeze
    # Keys naming an element of the element_type beside them; at the top level, of the tool's own type by default.
    ELEMENT_KEYS = %w[id ids element_id element_ids].freeze
    TOOL_TYPES = {
      'get_sample' => 'sample', 'update_sample' => 'sample', 'get_reaction' => 'reaction',
      'update_reaction' => 'reaction', 'append_observation' => 'reaction', 'get_research_plan' => 'research_plan',
      'create_analysis' => 'sample', 'get_analyses' => 'sample', 'get_structure_image' => 'sample'
    }.freeze
    # A molecule belongs to no collection and is placed by the samples that use it.
    ELEMENT_MODELS = { 'sample' => 'Sample', 'reaction' => 'Reaction', 'research_plan' => 'ResearchPlan',
                       'molecule' => 'Molecule' }.freeze
    # These ids name the agent's own log, uploads or reaction variations.
    UNSCOPED_KEYS = %w[action_id before_id upload_id variation_ids].freeze
    ID_KEY = /(\A|_)ids?\z/.freeze

    class Unplaced < StandardError; end

    module_function

    # @param action [AgentAction]
    # @return [Array<Ref>, nil]
    def of(action)
      preview = action.proposal_preview.is_a?(Hash) ? action.proposal_preview['changes'] : nil
      changes(action.record_changes) + changes(preview) + arguments(action.arguments, action.tool_name)
    rescue Unplaced
      nil
    end

    def changes(list)
      Array.wrap(list).flat_map do |change|
        id = change.is_a?(Hash) && integer(change['id'])
        raise Unplaced unless id && change['type'].is_a?(String)

        collection_id = integer(change['collection_id'])
        refs = [Ref.new(change['type'], id, change['action'] == 'created')]
        collection_id ? refs << Ref.new('Collection', collection_id, false) : refs
      end
    end

    def arguments(arguments, tool_name)
      arguments.is_a?(Hash) ? hash_refs(arguments, TOOL_TYPES[tool_name]) : []
    end

    def walk(value)
      case value
      when Hash then hash_refs(value, nil)
      when Array then value.flat_map { |item| walk(item) }
      else []
      end
    end

    def hash_refs(hash, default_type)
      element_type = hash['element_type'] || default_type
      hash.flat_map { |key, value| key_refs(key.to_s, value, element_type) }
    end

    def key_refs(key, value, element_type)
      return ids(value).map { |id| Ref.new(KEY_TYPES[key], id, false) } if KEY_TYPES.key?(key)
      return element_refs(element_type, value) if ELEMENT_KEYS.include?(key)
      return [] if UNSCOPED_KEYS.include?(key)
      raise Unplaced if key.match?(ID_KEY)

      walk(value)
    end

    def element_refs(type, value)
      model = ELEMENT_MODELS[type] || raise(Unplaced)
      ids(value).map { |id| Ref.new(model, id, false) }
    end

    # Values that are no id name no record.
    def ids(value)
      Array.wrap(value).filter_map { |item| integer(item) }
    end

    def integer(value)
      id = value.is_a?(String) && value.match?(/\A\d+\z/) ? value.to_i : value
      id if id.is_a?(Integer) && id.positive?
    end
  end
end
