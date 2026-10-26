# frozen_string_literal: true

module Mcp
  module Tools
    module Read
      class GetReaction < ReadTool
        tool 'get_reaction',
             description: <<~TEXT.squish,
               Get one reaction by id: short_label, name, status, solvent, temperature, duration, conditions,
               description, observation, purification, and its materials (starting materials, reactants,
               solvents, products) each with role, equivalent, reference flag, amounts and molecule data. Use
               after list_elements or search_elements. Materials are withheld when the samples of the share
               have a restricted detail level. Fails when the reaction is not readable or is shared with a
               restricted detail level.
             TEXT
             input_schema: {
               properties: { id: { type: 'integer', description: 'Reaction id' } },
               required: %w[id],
             },
             read_only: true

        def call(arguments)
          reaction = find_readable!(Reaction, id_arg!(arguments))
          levels = full_detail_levels!(reaction)
          result = Mcp::Serializers.reaction(reaction, with_materials: false).merge(details(reaction))
          result = result.merge(materials_of(reaction)) if levels[Sample] >= FULL_DETAIL
          result[:materials_withheld] = 'sample detail level of this share is restricted' unless result.key?(:materials)
          prune(result)
        end

        private

        def details(reaction)
          {
            description: plain_text(reaction, :description), observation: plain_text(reaction, :observation),
            temperature: reaction.temperature_display_with_unit,
            solvent: reaction.solvent, conditions: reaction.conditions, rxno: reaction.rxno,
            rf_value: reaction.rf_value, tlc_solvents: reaction.tlc_solvents, tlc_description: reaction.tlc_description
          }
        end

        # The plain_text_* columns are filled by a background job; fall back to the Quill delta.
        def plain_text(reaction, field)
          reaction["plain_text_#{field}"].presence || QuillText.to_text(reaction.public_send(field)['ops'])
        end

        def materials_of(reaction)
          materials = reaction.reactions_samples.includes(sample: :molecule).order(:position).filter_map do |item|
            Mcp::Serializers.reaction_material(item) if item.sample
          end
          { materials: materials }
        end
      end
    end
  end
end
