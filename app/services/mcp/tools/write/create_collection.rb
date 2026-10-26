# frozen_string_literal: true

module Mcp
  module Tools
    module Write
      class CreateCollection < WriteTool
        tool 'create_collection',
             description: <<~TEXT.squish,
               Create a new collection (folder) in the user's ELN, at the top level or inside one of the user's own
               collections (parent_id). This writes a real record. Returns the new collection; use its id as
               collection_id for create_samples, create_reaction, create_research_plan or add_elements_to_collection.
             TEXT
             input_schema: {
               properties: {
                 label: { type: 'string', description: 'Collection name' },
                 parent_id: { type: 'integer', description: 'Optional: one of your own collections to nest under' },
               },
               required: %w[label],
             },
             read_only: false

        def call(arguments)
          check_arguments(arguments)
          label = string_at(arguments, 'label', required: true)
          parent_id = id_at(arguments, 'parent_id')
          raise_if_invalid!

          ensure_can_create_collection!
          writable_collection!(parent_id) if parent_id
          collection = create!(label, parent_id)
          changed!(collection, :created)
          Mcp::Serializers.collection(collection)
        end

        private

        def create!(label, parent_id)
          Usecases::Collections::Create.new(user).perform!(parent_id: parent_id, label: label, inventory_id: nil)
        rescue ActiveRecord::RecordNotFound
          raise ToolError, "Collection #{parent_id} is not one of your own collections, so it cannot be a parent"
        rescue Usecases::Collections::Errors::CreateForbidden => e
          raise ToolError, e.message
        end
      end
    end
  end
end
