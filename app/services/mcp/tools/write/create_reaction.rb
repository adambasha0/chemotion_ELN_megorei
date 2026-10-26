# frozen_string_literal: true

module Mcp
  module Tools
    module Write
      class CreateReaction < ReactionTool
        include ReactionCreation

        MAX_MATERIALS = 50

        tool 'create_reaction',
             description: <<~TEXT.squish,
               Create a reaction in a collection of the user's ELN, with its materials, all or nothing in one
               transaction. This writes real lab records: the reaction gets a short label (e.g. AB-R7), and every
               material becomes a sample of its own. #{MATERIALS_DESCRIPTION} Temperature takes a value and a unit
               (°C, °F, K), duration a value and a unit (weeks, days, hours, minutes, seconds). Call with dry_run: true
               first to validate everything (including the structures) without writing anything.
             TEXT
             input_schema: {
               properties: {
                 collection_id: { type: 'integer', description: 'Collection to create the reaction in' },
               }.merge(REACTION_FIELDS).merge(
                 materials: { type: 'array', maxItems: MAX_MATERIALS, items: MATERIAL_SCHEMA },
                 dry_run: { type: 'boolean', default: false, description: 'Validate and preview only; writes nothing' },
               ),
               required: %w[collection_id],
             },
             read_only: false

        def call(arguments)
          check_arguments(arguments)
          collection_id = id_at(arguments, 'collection_id', required: true)
          dry_run = boolean_at(arguments, 'dry_run')
          attributes = reaction_attributes(arguments)
          materials = parse_materials(arguments, 'materials', max: MAX_MATERIALS)
          raise_if_invalid!

          collection = writable_collection!(collection_id)
          return preview(collection, arguments, attributes, materials) if dry_run

          resolve_molecules!(materials)
          (reaction, samples), side_effects = with_side_effects(reaction_relations(source_ids(materials))) do
            ActiveRecord::Base.transaction { create_reaction!(collection, attributes, materials) }
          end
          schedule_pubchem_lookups
          changed!(reaction, :created)
          samples.each { |sample| changed!(sample, :created) }
          report_side_effects(side_effects)
          reaction_result(reaction, arguments)
        end

        private

        def preview(collection, arguments, attributes, materials)
          reaction = attributes.except('description', 'observation')
                               .merge(arguments.slice('description', 'observation').transform_values(&:strip))
          {
            dry_run: true,
            collection: Mcp::Serializers.collection(collection),
            reaction: reaction,
            materials: materials.map { |material| preview_material(material) },
          }
        end

        def preview_material(material)
          amount = material[:amount]
          {
            role: material[:role], name: material[:name], equivalent: material[:equivalent],
            reference: material[:reference], coefficient: material[:coefficient],
            amount: amount && { value: amount.value, unit: amount.unit },
            source: material[:sample] ? preview_sample(material) : preview_structure(material[:structure])
          }.compact
        end

        def preview_sample(material)
          sample = material[:sample]
          action = material[:role] == 'product' ? 'new sample with the structure of' : 'split of'
          { action: action, sample_id: sample.id, short_label: sample.short_label, name: sample.name }
        end

        def preview_structure(structure)
          {
            action: 'new sample', sum_formula: structure.formula, molecular_weight: structure.molecular_weight,
            smiles: structure.canonical_smiles, molecule_already_in_database: structure.existing_molecule.present?
          }
        end
      end
    end
  end
end
