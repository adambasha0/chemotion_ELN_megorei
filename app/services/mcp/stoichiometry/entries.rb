# frozen_string_literal: true

module Mcp
  module Stoichiometry
    # Entries for samples, read the way the reaction scheme reads them.
    module Entries
      ROLES = {
        'ReactionsStartingMaterialSample' => 'starting_material', 'ReactionsReactantSample' => 'reactant',
        'ReactionsSolventSample' => 'solvent', 'ReactionsProductSample' => 'product'
      }.freeze

      module_function

      # @param link [ReactionsSample] a material row of a reaction
      def from_link(link)
        sample = link.sample
        value, unit = active_amount(sample)
        Entry.new(
          label: label(sample), role: ROLES.fetch(link.type), reference: link.reference || false,
          material: material(sample, value: value, unit: unit, coefficient: link.coefficient),
          unsupported: unsupported_reason(sample, link.gas_type), info: { sample_id: sample.id }
        )
      end

      # @param overrides [Hash{Symbol => Float}] purity, density or molarity to use instead of the sample's
      def material(sample, value:, unit:, coefficient: nil, overrides: {})
        Material.new(
          value: value, unit: unit || 'g', molecular_weight: molecular_weight(sample), coefficient: coefficient,
          purity: overrides.fetch(:purity, sample.purity), density: overrides.fetch(:density, sample.density),
          molarity: overrides.fetch(:molarity, sample.molarity_value)
        )
      end

      # The amount the scheme shows: the target amount unless a real one is set. Cf. Sample#defaultAmountType.
      def active_amount(sample)
        if sample.target_amount_value.to_f.nonzero? && sample.real_amount_value.to_f.zero?
          [sample.target_amount_value, sample.target_amount_unit]
        else
          [sample.real_amount_value, sample.real_amount_unit]
        end
      end

      # Cf. get molecule_molecular_weight in models/Sample.js.
      def molecular_weight(sample)
        sample.decoupled ? sample.molecular_mass : sample.molecule&.molecular_weight
      end

      def unsupported_reason(sample, gas_type = 'off')
        return 'a mixture' if sample.sample_type == Sample::SAMPLE_TYPE_MIXTURE
        return 'a polymer, whose amounts depend on its loading' if sample.contains_residues
        return "a gas-phase material (#{gas_type})" unless gas_type.to_s == 'off'

        nil
      end

      def label(sample)
        [sample.short_label, sample.name.presence].compact.join(' ')
      end
    end
  end
end
