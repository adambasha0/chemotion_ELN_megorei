# frozen_string_literal: true

module Mcp
  module Tools
    module Write
      # Cf. Chemotion::CollectionElementsAPI 'Adds elements to a collection'.
      class AddElementsToCollection < WriteTool
        MAX_IDS = 200
        ELEMENT_TYPES = {
          'sample' => [Sample, CollectionsSample, :sample_id],
          'reaction' => [Reaction, CollectionsReaction, :reaction_id],
          'research_plan' => [ResearchPlan, CollectionsResearchPlan, :research_plan_id],
        }.freeze

        tool 'add_elements_to_collection',
             description: <<~TEXT.squish,
               Add existing samples, reactions or research plans to a collection, as dragging them onto it in the UI
               does. This changes real records: the elements stay in their current collections as well, and adding a
               reaction also adds its samples. Elements already in the collection are left as they are. Needs
               permission to add elements to the target collection and read access to every element.
             TEXT
             input_schema: {
               properties: {
                 collection_id: { type: 'integer', description: 'Target collection' },
                 element_type: { type: 'string', enum: ELEMENT_TYPES.keys },
                 ids: { type: 'array', items: { type: 'integer' }, minItems: 1, maxItems: MAX_IDS },
               },
               required: %w[collection_id element_type ids],
             },
             read_only: false

        def call(arguments)
          check_arguments(arguments)
          collection_id = id_at(arguments, 'collection_id', required: true)
          type = string_at(arguments, 'element_type', required: true)
          if type && !ELEMENT_TYPES.key?(type)
            invalid('element_type', "must be one of: #{ELEMENT_TYPES.keys.join(', ')}")
          end
          ids = parse_ids(arguments)
          raise_if_invalid!

          collection = writable_collection!(collection_id)
          model, join_model, foreign_key = ELEMENT_TYPES.fetch(type)
          added = add!(collection, type, find_elements(model, ids), join_model, foreign_key)
          added.each { |element| changed!(element, :added_to_collection, collection_id: collection.id) }
          result(collection, type, ids, added)
        end

        private

        # Every unreadable id is reported before anything is added.
        def find_elements(model, ids)
          elements = ids.filter_map do |id|
            find_readable!(model, id)
          rescue ToolError => e
            invalid('ids', e.message)
          end
          raise_if_invalid!
          elements
        end

        def parse_ids(arguments)
          Array(array_at(arguments, 'ids', max: MAX_IDS)).each_with_index.map do |value, index|
            id = Integer(value.to_s, exception: false)
            id&.positive? ? id : invalid("ids[#{index}]", 'must be a positive integer id')
          end.uniq
        end

        # @return [Array<ActiveRecord::Base>] the elements (and reaction samples) that were not in the collection
        def add!(collection, type, elements, join_model, foreign_key)
          samples = type == 'reaction' ? Sample.where(id: Reaction.get_associated_samples(elements.map(&:id))).to_a : []
          new_elements = not_in(collection, elements, join_model, foreign_key)
          new_samples = not_in(collection, samples, CollectionsSample, :sample_id)

          Usecases::Collections::AddElements.new(user).perform!(
            collection_id: collection.id,
            ui_state: { type => { checkedAll: false, checkedIds: elements.map(&:id) } }.with_indifferent_access,
          )
          new_elements + new_samples
        rescue Usecases::Collections::Errors::InsufficientPermissionError => e
          raise ToolError, e.message
        end

        def not_in(collection, elements, join_model, foreign_key)
          present = join_model.where(collection_id: collection.id, foreign_key => elements.map(&:id)).pluck(foreign_key)
          elements.reject { |element| present.include?(element.id) }
        end

        def result(collection, type, ids, added)
          added_ids = added.grep(ELEMENT_TYPES.fetch(type).first).map(&:id)
          {
            collection: Mcp::Serializers.collection(collection),
            element_type: type,
            added_ids: added_ids,
            already_present_ids: ids - added_ids,
            reaction_samples_added_ids: type == 'reaction' ? added.grep(Sample).map(&:id) : nil,
          }.compact
        end
      end
    end
  end
end
