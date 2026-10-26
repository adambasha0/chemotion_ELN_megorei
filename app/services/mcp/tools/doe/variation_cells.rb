# frozen_string_literal: true

module Mcp
  module Tools
    module Doe
      # The amount arithmetic of the Variations tab on its material cells ({ 'mass' => { 'value', 'unit' }, ...,
      # 'aux' => {...} }, values in g, mol and l). Cf. ReactionVariationsMaterials.js and the EquivalentParser and
      # MaterialParser of ReactionVariationsComponents.js. Like JavaScript, a missing number counts as 0 in products.
      module VariationCells
        module_function

        REAGENTS = %w[startingMaterials reactants].freeze

        # Cf. getMolFromGram, whose molarity branch reduces to the same gram * purity / molecular weight.
        def mol_from_gram(gram, cell)
          aux = cell['aux'] || {}
          return aux['loading'] * gram.to_f / 1e4 if truthy?(aux['loading'])

          gram.to_f * aux['purity'].to_f / aux['molecularWeight'].to_f
        end

        # Cf. getGramFromMol.
        def gram_from_mol(mol, cell)
          aux = cell['aux'] || {}
          return mol / aux['loading'] * 1e4 if truthy?(aux['loading'])

          purity = truthy?(aux['purity']) ? aux['purity'] : 1.0
          mol / purity * aux['molecularWeight'].to_f
        end

        # Cf. getVolumeFromGram.
        def volume_from_gram(gram, cell)
          aux = cell['aux'] || {}
          return gram * aux['purity'].to_f / (aux['molarity'] * aux['molecularWeight'].to_f) if truthy?(aux['molarity'])
          return gram / (aux['density'] * 1000) if truthy?(aux['density'])

          0.0
        end

        # Cf. computeEquivalent.
        def equivalent(cell, reference)
          mol_from_gram(value(cell, 'mass'), cell) / mol_from_gram(value(reference, 'mass'), reference)
        end

        # Cf. EquivalentParser: mass, amount and volume follow from the reference material.
        def set_equivalent!(cell, equivalent, reference)
          reference_mol = mol_from_gram(value(reference, 'mass'), reference)
          mass = gram_from_mol(reference_mol * equivalent, cell)
          store!(cell, 'mass' => mass, 'amount' => mol_from_gram(mass, cell), 'volume' => volume_from_gram(mass, cell),
                       'equivalent' => equivalent)
        end

        # Cf. MaterialParser for the amount entry; a non-reference material's equivalent follows its new mass.
        def set_amount!(cell, mol, reference)
          mass = gram_from_mol(mol, cell)
          store!(cell, 'amount' => mol, 'mass' => mass, 'volume' => volume_from_gram(mass, cell))
          return if reference.nil? || cell.dig('aux', 'isReference') || !cell.key?('equivalent')

          store!(cell, 'equivalent' => equivalent(cell, reference))
        end

        # Cf. updateEquivalents: every other starting material and reactant relative to the reference, by mass.
        def update_equivalents!(row)
          reference = reference(row)
          return unless reference

          reagents(row).each do |cell|
            store!(cell, 'equivalent' => equivalent(cell, reference)) unless cell.dig('aux', 'isReference')
          end
        end

        # Cf. updateYields and computePercentYield, without polymers: capped at 100 %.
        def update_yields!(row)
          reference = reference(row)
          return unless reference

          (row['products'] || {}).each_value do |cell|
            ratio = (cell.dig('aux', 'coefficient') || 1).fdiv(reference.dig('aux', 'coefficient') || 1)
            yield_equivalent = equivalent(cell, reference) / ratio
            store!(cell, 'yield' => [yield_equivalent, 1].min * 100)
          end
        end

        def reference(row)
          reagents(row).find { |cell| cell.dig('aux', 'isReference') }
        end

        def reagents(row)
          REAGENTS.flat_map { |group| (row[group] || {}).values }
        end

        def value(cell, entry)
          cell&.dig(entry, 'value')
        end

        # Non-finite results are stored as null, as JSON.stringify stores NaN.
        def store!(cell, values)
          values.each do |entry, number|
            finite = number.is_a?(Numeric) && number.to_f.finite?
            cell[entry] = (cell[entry] || {}).merge('value' => finite ? number.to_f : nil)
          end
        end

        def truthy?(value)
          value.is_a?(Numeric) && !value.zero? && !value.to_f.nan?
        end
      end
    end
  end
end
