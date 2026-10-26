# frozen_string_literal: true

module Mcp
  module Tools
    module Write
      # Creates a reaction with its materials as Chemotion::ReactionAPI 'Creates reaction' does, step by step.
      module ReactionCreation
        private

        # @param materials [Array<Hash>] parsed materials, see MaterialsPayload
        # @return [Array(Reaction, Array<Sample>)] the reaction and the samples created for its materials
        def create_reaction!(collection, attributes, materials)
          reaction = Reaction.create!(new_reaction_defaults.merge(attributes).merge('created_by' => user.id))
          reaction.container = new_root_container!
          reaction.save!
          [collection, all_collection_for(collection)].compact.uniq.each do |target|
            CollectionsReaction.find_or_create_by(reaction: reaction, collection: target)
          end
          CollectionsReaction.update_tag_by_element_ids(reaction.id)

          samples = add_materials!(reaction, materials, Usecases::Reactions::UpdateMaterials)
          reaction.reload
          reaction.update!(variations: Usecases::Reactions::UpdateVariations.new(reaction).execute!)
          [reaction, samples]
        end

        # Cf. Reaction.buildEmpty in models/Reaction.js.
        def new_reaction_defaults
          {
            'name' => '', 'status' => '', 'duration' => '', 'description' => quill_delta(''),
            'observation' => quill_delta(''), 'vessel_size' => { 'amount' => nil, 'unit' => 'ml' }
          }
        end
      end
    end
  end
end
