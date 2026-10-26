# frozen_string_literal: true

module Mcp
  module Tools
    module Write
      # Turns parsed materials into the payload the reaction editor posts to Usecases::Reactions::UpdateMaterials:
      # what Sample#buildChild, Sample.buildNew and Reaction#materialPolicy in the JS models put on a dropped sample.
      class MaterialsPayload
        include ReactionSchema

        # What Sample#serialize sends of a sample the reaction copy duplicates.
        COPIED_ATTRIBUTES = %w[
          name external_label molecule_id molecule_name_id molfile stereo purity density molarity_value molarity_unit
          description location solvent dry_solvent is_top_secret imported_readout decoupled molecular_mass sum_formula
          sample_type sample_details metrics
        ].freeze

        # @param materials [Array<Hash>] parsed by ReactionTool#parse_material, with :molecule resolved. Optional keys:
        #   :copy_of (a sample to duplicate), :sample_attributes (to use as given, e.g. amounts) and :link (row
        #   attributes such as waste)
        def initialize(reaction, materials)
          @reaction = reaction
          @materials = materials
        end

        # Sets :position on every material, which ReactionTool#compute_equivalents matches the saved rows by.
        # @return [ActiveSupport::HashWithIndifferentAccess] material groups as the reaction editor posts them
        def to_h
          product_count = @reaction.reactions_product_samples.count
          @materials.group_by { |material| ROLES.fetch(material[:role]) }.to_h do |group, group_materials|
            offset = next_position(group)
            payloads = group_materials.each_with_index.map do |material, index|
              material[:position] = offset + index
              if material[:role] == 'product'
                material[:product_name] = product_name(product_count)
                product_count += 1
              end
              material_payload(material)
            end
            [group, payloads]
          end.with_indifferent_access
        end

        private

        def next_position(group)
          type = "Reactions#{group.singularize.camelize}Sample"
          (@reaction.reactions_samples.where(type: type).maximum(:position) || -1) + 1
        end

        # Cf. rebuildProductName in models/Reaction.js.
        def product_name(index)
          "#{@reaction.short_label}-#{('A'.ord + index).chr}"
        end

        def material_payload(material)
          sample_payload(material).merge(
            'position' => material[:position], 'reference' => material[:reference] || false,
            'equivalent' => initial_equivalent(material), 'coefficient' => coefficient(material),
            'show_label' => false, 'waste' => false, 'gas_type' => 'off', 'gas_phase_data' => nil,
            'conversion_rate' => nil, 'weight_percentage_reference' => false, 'weight_percentage' => nil
          ).merge(material[:link] || {})
        end

        def sample_payload(material)
          return copy_payload(material) if material[:copy_of]
          return split_payload(material) if material[:sample] && material[:role] != 'product'

          new_sample_payload(material)
        end

        # Cf. Reaction#buildCopy: a new sample with the original's data, a product named as a new one.
        def copy_payload(material)
          source = material[:copy_of]
          new_sample_defaults
            .merge(source.attributes.slice(*COPIED_ATTRIBUTES))
            .merge('stereo' => (source.stereo || Sample::STEREO_DEF).dup, 'xref' => source.xref.to_h)
            .merge(material[:sample_attributes] || {})
            .merge(material[:product_name] ? { 'name' => material[:product_name] } : {})
        end

        def coefficient(material)
          material[:coefficient].to_f.positive? ? material[:coefficient] : 1.0
        end

        # Cf. materialPolicy and _setAsReferenceMaterial in models/Reaction.js.
        def initial_equivalent(material)
          return 0 if material[:role] == 'product'
          return material[:equivalent] unless material[:equivalent].nil?

          1.0 if material[:reference]
        end

        # The source's amounts unless new ones are given, as the split carries them in the UI.
        def split_payload(material)
          source = material[:sample]
          amount = material[:amount]
          return split_defaults(source).merge(material[:sample_attributes]) if material[:sample_attributes]

          split_defaults(source).merge(
            'target_amount_value' => amount ? amount.value : source.target_amount_value,
            'target_amount_unit' => amount ? amount.unit : source.target_amount_unit,
            'real_amount_value' => amount ? nil : source.real_amount_value,
            'real_amount_unit' => amount ? nil : source.real_amount_unit,
            'metrics' => WriteTool.metrics_with([amount], source.metrics),
          )
        end

        # A product without a name gets the one the UI gives it on drop.
        def split_defaults(source)
          { 'is_new' => true, 'is_split' => true, 'parent_id' => source.id, 'dry_solvent' => source.dry_solvent }
        end

        def new_sample_payload(material)
          name = material[:name].to_s
          new_sample_defaults
            .merge(structure_attributes(material), amount_attributes(material))
            .merge('name' => name.presence || material[:product_name] || '',
                   'external_label' => material[:role] == 'solvent' ? name : '')
        end

        # A product dropped from an existing sample takes that sample's structure.
        def structure_attributes(material)
          source = material[:sample]
          molecule = material[:molecule] || source.molecule
          {
            'molecule_id' => molecule.id, 'molfile' => source ? source.molfile : molecule.molfile,
            'stereo' => (source ? source.stereo : Sample::STEREO_DEF).dup,
            'density' => (source ? source.density : molecule.density) || 0
          }
        end

        # A product's amount is the amount obtained, as the product row of the UI takes it.
        def amount_attributes(material)
          amount = material[:amount]
          return { 'metrics' => WriteTool::DEFAULT_METRICS } unless amount

          kind = material[:role] == 'product' ? 'real' : 'target'
          {
            "#{kind}_amount_value" => amount.value, "#{kind}_amount_unit" => amount.unit,
            'metrics' => WriteTool.metrics_with([amount])
          }
        end

        def new_sample_defaults
          {
            'is_new' => true, 'is_split' => false, 'target_amount_value' => 0, 'target_amount_unit' => 'g',
            'real_amount_value' => nil, 'real_amount_unit' => nil, 'molarity_value' => 0, 'molarity_unit' => 'M',
            'description' => '', 'purity' => 1, 'solvent' => [], 'location' => '', 'is_top_secret' => false,
            'dry_solvent' => false, 'residues' => [], 'imported_readout' => '', 'xref' => {}, 'decoupled' => false,
            'elemental_compositions' => [{ 'composition_type' => 'found', 'data' => {} }],
            'inventory_sample' => false, 'sample_type' => Sample::SAMPLE_TYPE_MICROMOLECULE,
            'container' => WriteTool.ui_root_container
          }
        end
      end
    end
  end
end
