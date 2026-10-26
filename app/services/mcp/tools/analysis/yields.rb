# frozen_string_literal: true

module Mcp
  module Tools
    module Analysis
      # Product yields as the ELN stores and shows them. Cf. Reactable#update_equivalent (the stored value) and
      # Material.js#calculateYield (the display, capped at 100 % and n.a. for decoupled samples).
      module Yields
        module_function

        SOURCE = <<~TEXT.squish.freeze
          Yields are read from the ELN, not computed here: the product's equivalent as stored by the ELN (isolated
          mmol of the product / mmol of the reference material, scaled by the stoichiometric coefficients) x 100,
          capped at 100 % as the ELN reaction scheme shows it. An uncapped value is added when the stored one exceeds
          100 %. No yield means none is recorded: no equivalent, a decoupled sample, 0 with no real (isolated)
          amount entered, or an interaction reaction. Variation yields are the values the ELN variations table
          stored.
        TEXT

        # @param product [ReactionsProductSample]
        # @param reference [ReactionsSample, nil] the reaction's reference material
        # @return [Array(Float, Float)] the yield in % as the ELN shows it, and the uncapped value when above 100;
        #   [nil, nil] when no yield is recorded
        def percent(product, reference)
          equivalent = product.equivalent
          return [nil, nil] if equivalent.nil? || equivalent.nan? || decoupled?(product, reference)
          return [nil, nil] if equivalent.zero? && !isolated?(product.sample)

          shown = ([equivalent, 1.0].min * 100).round(1)
          [shown, equivalent > 1 ? (equivalent * 100).round(1) : nil]
        end

        def decoupled?(product, reference)
          return false if product.gas_type == 'gas'

          product.sample&.decoupled || reference&.sample&.decoupled || false
        end

        def isolated?(sample)
          sample&.real_amount_value.to_f.positive?
        end
      end
    end
  end
end
