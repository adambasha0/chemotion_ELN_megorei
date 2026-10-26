# frozen_string_literal: true

module Mcp
  module Tools
    module Write
      # Cf. Chemotion::ResearchPlanAPI 'Create a research plan', whose steps #create! follows.
      class CreateResearchPlan < WriteTool
        tool 'create_research_plan',
             description: <<~TEXT.squish,
               Create a research plan in a collection of the user's ELN. This writes a real record. The plain text
               becomes the plan's first text field, as if typed into a new text field in the UI; line breaks are kept.
             TEXT
             input_schema: {
               properties: {
                 collection_id: { type: 'integer', description: 'Collection to create the research plan in' },
                 name: { type: 'string', description: 'Research plan name' },
                 text: { type: 'string', description: 'Body text, plain text' },
               },
               required: %w[collection_id name],
             },
             read_only: false

        def call(arguments)
          check_arguments(arguments)
          collection_id = id_at(arguments, 'collection_id', required: true)
          name = string_at(arguments, 'name', required: true)
          text = string_at(arguments, 'text')
          raise_if_invalid!

          collection = writable_collection!(collection_id)
          research_plan = ActiveRecord::Base.transaction { create!(collection, name, text) }
          changed!(research_plan, :created)
          Mcp::Serializers.research_plan(research_plan)
        end

        private

        def create!(collection, name, text)
          research_plan = ResearchPlan.new(name: name, body: text.present? ? [text_field(text)] : [])
          research_plan.creator = user
          research_plan.container = new_root_container!
          research_plan.save!
          research_plan.collections << [collection, all_collection_for(collection)].compact.uniq
          research_plan.reload
        end

        # Cf. ResearchPlan#addBodyField('richtext') in models/ResearchPlan.js.
        def text_field(text)
          { 'id' => SecureRandom.uuid, 'type' => 'richtext', 'title' => 'Text', 'value' => quill_delta(text) }
        end
      end
    end
  end
end
