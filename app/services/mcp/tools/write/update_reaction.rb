# frozen_string_literal: true

module Mcp
  module Tools
    module Write
      # Cf. Chemotion::ReactionAPI 'Update reaction by id'.
      class UpdateReaction < ReactionTool
        MAX_MATERIALS = 50

        tool 'update_reaction',
             description: <<~TEXT.squish,
               Change an existing reaction and/or add materials to it, all or nothing in one transaction. This edits a
               real lab record: only the fields you pass change, and description or observation replace the current
               text. Existing materials are never removed or changed here. add_materials: #{MATERIALS_DESCRIPTION}
               Needs write access to the reaction.
             TEXT
             input_schema: {
               properties: { id: { type: 'integer', description: 'Reaction id' } }.merge(REACTION_FIELDS).merge(
                 add_materials: { type: 'array', maxItems: MAX_MATERIALS, items: MATERIAL_SCHEMA },
               ),
               required: %w[id],
             },
             read_only: false

        def call(arguments)
          check_arguments(arguments)
          id = id_at(arguments, 'id', required: true)
          raise_if_invalid!

          reaction = find_updatable!(Reaction, id)
          attributes = reaction_attributes(arguments, reaction)
          materials = parse_materials(arguments, 'add_materials', max: MAX_MATERIALS,
                                                                  has_reference: reference?(reaction))
          check_change(attributes, materials)
          raise_if_invalid!

          resolve_molecules!(materials)
          write!(reaction, attributes, materials)
          reaction_result(reaction, arguments)
        end

        private

        def write!(reaction, attributes, materials)
          sample_ids = reaction.reactions_samples.pluck(:sample_id) + source_ids(materials)
          samples, side_effects = with_side_effects(reaction_relations(sample_ids)) do
            ActiveRecord::Base.transaction { update!(reaction, attributes, materials) }
          end
          schedule_pubchem_lookups
          changed!(reaction, :updated)
          samples.each { |sample| changed!(sample, :created) }
          report_side_effects(side_effects)
        end

        def check_change(attributes, materials)
          return if attributes.any? || materials.any? || errors.any?

          invalid('arguments', "give a field to change (#{REACTION_FIELDS.keys.join(', ')}) or add_materials")
        end

        def reference?(reaction)
          reaction.reactions_samples.exists?(reference: true) ||
            reaction.reactions_reactant_sbmm_samples.exists?(reference: true)
        end

        def update!(reaction, attributes, materials)
          reaction.update!(attributes.merge('updated_at' => Time.current))
          materials.any? ? add_materials!(reaction, materials, AppendMaterials) : []
        end
      end
    end
  end
end
