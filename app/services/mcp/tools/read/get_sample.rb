# frozen_string_literal: true

module Mcp
  module Tools
    module Read
      class GetSample < ReadTool
        tool 'get_sample',
             description: <<~TEXT.squish,
               Get one sample by id: short_label, name, molecule (formula, molecular weight, SMILES, InChIKey,
               IUPAC name), CAS number, amounts, purity, density, molarity, location and description, plus the
               collections that contain it and the reactions it takes part in (with its role: starting_material,
               reactant, solvent, product). Use after list_elements or search_elements. Fails when the sample is
               not readable or is shared with a restricted detail level.
             TEXT
             input_schema: {
               properties: { id: { type: 'integer', description: 'Sample id' } },
               required: %w[id],
             },
             read_only: true

        def call(arguments)
          sample = find_readable!(Sample, id_arg!(arguments))
          full_detail_levels!(sample)
          prune(
            Mcp::Serializers.sample(sample).merge(
              cas: sample.xref&.dig('cas'), sample_type: sample.sample_type,
              collections: collections_of(sample), reactions: reactions_of(sample)
            ),
          )
        end

        private

        def collections_of(sample)
          Collection.where(id: sample.collection_ids & readable_collection_ids).map do |collection|
            Mcp::Serializers.collection(collection).merge(locked: collection.is_locked || nil)
          end
        end

        def reactions_of(sample)
          sample.reactions_samples.includes(:reaction).filter_map do |reactions_sample|
            reaction = reactions_sample.reaction
            next unless reaction && readable?(reaction) && full_detail?(reaction)

            { id: reaction.id, short_label: reaction.short_label, name: reaction.name,
              role: reaction_role(reactions_sample) }
          end
        end
      end
    end
  end
end
