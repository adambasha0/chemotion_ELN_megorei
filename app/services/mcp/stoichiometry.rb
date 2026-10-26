# frozen_string_literal: true

module Mcp
  # The amount arithmetic of the reaction scheme, ported from the ELN frontend so that an agent gets the numbers the
  # UI shows. Amounts are in g, l and mol, the units the ELN stores; spec/fixtures/mcp/stoichiometry.json pins both.
  module Stoichiometry
    # One material and its amount, as the amount getters of models/Sample.js derive it.
    class Material
      PROPERTIES = %i[purity density molarity coefficient].freeze

      attr_reader :value, :unit, :molecular_weight, *PROPERTIES

      # @param unit [String] g, l or mol
      # @param properties [Hash{Symbol => Numeric, nil}] purity, density (g/ml), molarity (mol/l) and coefficient
      def initialize(value:, unit:, molecular_weight:, **properties)
        properties.assert_valid_keys(*PROPERTIES)
        @value = value&.to_f
        @unit = unit
        @molecular_weight = molecular_weight&.to_f
        PROPERTIES.each { |name| instance_variable_set("@#{name}", properties[name]&.to_f) }
      end

      def with_amount(value, unit)
        Material.new(value: value, unit: unit, molecular_weight: molecular_weight,
                     **PROPERTIES.index_with { |name| public_send(name) })
      end

      # Cf. get has_molarity.
      def molarity?
        molarity.to_f.positive? && density.to_f.zero?
      end

      # Cf. get has_density, which also needs the molarity to be 0, not unset.
      def density?
        density.to_f.positive? && !molarity.nil? && molarity.zero?
      end

      # Whether its volume is known: given as one, or derivable from a density or molarity.
      def liquid?
        unit == 'l' || density? || molarity?
      end

      # Cf. `this.purity || 1.0` in convertGramToUnit.
      def purity_factor
        purity.to_f.zero? ? 1.0 : purity
      end

      # Cf. `this.coefficient || 1.0` in calculateMaxAmount.
      def coefficient_factor
        coefficient.to_f.zero? ? 1.0 : coefficient
      end

      def molecular_weight?
        molecular_weight.to_f.positive?
      end

      # Cf. convertToGram.
      def amount_g
        return if value.nil?

        case unit
        when 'l' then liters_to_gram
        when 'mol' then molecular_weight? ? value / purity_factor * molecular_weight : nil
        else value
        end
      end

      # Cf. get amount_l and convertGramToUnit(amount_g, 'l').
      def amount_l
        return value if unit == 'l'
        return if amount_g.nil?
        return (molecular_weight? ? amount_g * purity_factor / (molarity * molecular_weight) : nil) if molarity?
        return amount_g / (density * 1000) if density?

        0.0
      end

      # Cf. get amount_mol and convertGramToUnit(amount_g, 'mol').
      def amount_mol
        if molarity?
          liters = amount_l
          return liters && (liters * molarity)
        end
        return if amount_g.nil? || !molecular_weight?

        amount_g * purity_factor / molecular_weight
      end

      private

      def liters_to_gram
        return (molecular_weight? ? value * molarity * molecular_weight : nil) if molarity?
        return value * density * 1000 if density?

        0.0
      end
    end

    module_function

    # Cf. ReactionDetailsScheme#updatedSamplesForReferenceChange; equivalents do not depend on coefficients.
    def equivalent(material, reference)
      ratio(material.amount_mol, reference.amount_mol)
    end

    # The product amount at full conversion, in g. Cf. Sample#calculateMaxAmount.
    def max_amount(product, reference)
      return unless reference.amount_mol && product.molecular_weight?

      reference.amount_mol * stoichiometric_ratio(product, reference) * product.molecular_weight
    end

    # Uncapped; the UI shows at most 100 % and warns above it. Cf. ReactionDetailsScheme#calculateEquivalentForProduct.
    def product_yield(product, reference)
      maximum = max_amount(product, reference)
      return if maximum.nil? || product.amount_g.nil?

      ratio(product.amount_g, maximum / product.purity_factor)
    end

    # The amount the UI sets from an equivalent: mol relative to the reference, stored in g.
    # Cf. ReactionDetailsScheme#handleEquivalentBasedAmountUpdate and Sample#setAmountAndNormalizeToGram.
    def amount_from_equivalent(material, equivalent, reference)
      return unless reference.amount_mol && material.molecular_weight?

      mol = equivalent * reference.amount_mol
      material.with_amount(mol / material.purity_factor * material.molecular_weight, 'g')
    end

    # The factor that brings the reference to +new_reference+'s amount. With equivalents locked, the UI rescales every
    # other starting material, reactant and solvent by it (cf. ReactionDetailsScheme#updatedSamplesForAmountChange).
    def scale_factor(reference, new_reference)
      return ratio(new_reference.amount_mol, reference.amount_mol) if reference.amount_mol.to_f.positive?
      return ratio(new_reference.value, reference.value) if new_reference.unit == reference.unit

      nil
    end

    # Amounts keep their unit; moles and volumes come out as the UI's rescale gives them.
    def scale(material, factor)
      material.value.nil? ? material : material.with_amount(material.value * factor, material.unit)
    end

    def stoichiometric_ratio(material, reference)
      material.coefficient_factor / reference.coefficient_factor
    end

    def ratio(numerator, denominator)
      return if numerator.nil? || denominator.nil?

      denominator.positive? ? numerator / denominator : 0.0
    end
  end
end
