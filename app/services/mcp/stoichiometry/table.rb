# frozen_string_literal: true

module Mcp
  module Stoichiometry
    # A reaction's materials relative to its reference, with the numbers the reaction scheme shows. Every quantity
    # carries its unit: moles in mmol, masses in mg, volumes in mL.
    class Table
      attr_reader :warnings, :factor

      # @param entries [Array<Entry>]
      # @param scale [Array(Float, String), nil] a new amount of the reference (in g, l or mol) the others follow
      # @param factor [Float, nil] scales every amount, instead of +scale+
      def initialize(entries, scale: nil, factor: nil)
        @entries = entries
        @scale = scale
        @factor = factor
        @warnings = []
      end

      def rows
        @rows ||= compute
      end

      def reference
        @entries.find(&:reference)
      end

      private

      def compute
        @materials = @entries.index_with(&:material)
        @entries.select(&:unsupported).each { |entry| warn!("#{entry.label} is #{entry.unsupported}; not computed.") }
        reference_material = check_reference
        derive_from_equivalents(reference_material)
        equivalents = @entries.index_with { |entry| equivalent_for(entry, reference_material) }
        reference_material = rescale(reference_material)
        @entries.map { |entry| row(entry, equivalents[entry], reference_material) }
      end

      # @return [Material, nil] the reference's material when amounts can relate to it
      def check_reference
        entry = reference
        return warn!('No reference material, so no equivalents or yields.') if entry.nil?
        return if entry.unsupported

        material = @materials[entry]
        return material if material.amount_mol.to_f.positive?

        warn!("The reference #{entry.label} has no amount in mol (amount or molecular weight missing), " \
              'so no equivalents or yields.')
      end

      def derive_from_equivalents(reference_material)
        @entries.each do |entry|
          next if entry.equivalent.nil? || entry.unsupported

          derived = reference_material &&
                    Stoichiometry.amount_from_equivalent(@materials[entry], entry.equivalent, reference_material)
          next @materials[entry] = derived if derived

          warn!("#{entry.label}: an amount from equivalents needs a reference amount and a molecular weight.")
        end
      end

      # Solvents get none; the UI only uses theirs to rescale.
      def equivalent_for(entry, reference_material)
        return if reference_material.nil? || entry.unsupported || %w[product solvent].include?(entry.role)
        return 1.0 if entry.reference

        Stoichiometry.equivalent(@materials[entry], reference_material)
      end

      # @return [Material, nil] the reference as scaled
      def rescale(reference_material)
        return reference_material unless @scale || @factor

        @factor ||= reference_factor(reference_material)
        return reference_material unless @factor

        @materials = @materials.to_h { |entry, material| [entry, scaled(entry, material)] }
        reference_material && @materials[reference]
      end

      def reference_factor(reference_material)
        factor = reference_material &&
                 Stoichiometry.scale_factor(reference_material, reference_material.with_amount(*@scale))
        factor || warn!('The reference has no amount to scale from, so nothing is scaled.')
      end

      # A scaled product has not been made yet, so it has no amount.
      def scaled(entry, material)
        return if material.nil?

        entry.product? ? material.with_amount(nil, 'g') : Stoichiometry.scale(material, @factor)
      end

      def row(entry, equivalent, reference_material)
        base = { role: entry.role, label: entry.label, reference: entry.reference }.merge(entry.info || {})
        return base.merge(computed: false, reason: entry.unsupported) if entry.unsupported

        material = @materials[entry]
        base.merge(properties(material), amounts(entry, material), equivalent: round(equivalent))
            .merge(entry.product? ? product_values(entry, material, reference_material) : {})
            .compact
      end

      def properties(material)
        {
          molecular_weight: quantity(material.molecular_weight, 'g/mol'),
          purity: material.purity_factor,
          density: material.density? ? quantity(material.density, 'g/ml') : nil,
          molarity: material.molarity? ? quantity(material.molarity, 'mol/l') : nil,
          coefficient: material.coefficient_factor,
        }
      end

      def amounts(entry, material)
        return {} if material.value.nil?
        return volume_only(entry, material) if material.unit == 'l' && !material.density? && !material.molarity?

        warn!("#{entry.label}: no molecular weight, so no moles.") unless material.molecular_weight?
        {
          moles: milli(material.amount_mol, 'mmol'), mass: milli(material.amount_g, 'mg'),
          volume: volume(entry, material)
        }
      end

      def volume(entry, material)
        return milli(material.amount_l, 'ml') if material.liquid?

        warn!("#{entry.label}: no density, so no volume.") if entry.role == 'solvent'
      end

      # The ELN shows 0 g and 0 mol for such a volume.
      def volume_only(entry, material)
        warn!("#{entry.label}: a volume without density or molarity gives no mass or moles.")
        { volume: milli(material.amount_l, 'ml') }
      end

      def product_values(entry, material, reference_material)
        return {} unless reference_material

        values = { theoretical_yield: milli(Stoichiometry.max_amount(material, reference_material), 'mg') }
        produced = material.value.to_f.positive? ? Stoichiometry.product_yield(material, reference_material) : nil
        return values if produced.nil?

        if produced > 1
          warn!("#{entry.label}: #{round(produced * 100)} % is more than full conversion allows; the ELN shows 100 %.")
        end
        capped = [produced, 1.0].min
        values.merge(yield: { value: round(capped), percent: round(capped * 100) })
      end

      def milli(value, unit)
        quantity(value && (value * 1000), unit)
      end

      def quantity(value, unit)
        value.nil? ? nil : { value: round(value), unit: unit }
      end

      # Six significant digits.
      def round(value)
        return if value.nil?
        return 0.0 if value.zero?

        value.round(5 - Math.log10(value.abs).floor).to_f
      end

      def warn!(message)
        @warnings << message
        nil
      end
    end
  end
end
