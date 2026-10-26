# frozen_string_literal: true

module Mcp
  module Tools
    module Analysis
      # The materials of a set of reactions, loaded in bulk, with the per-material facts the analysis
      # tools report: names, amounts, equivalents, yields and analyses.
      class ReactionMaterials
        ROLES = {
          'ReactionsStartingMaterialSample' => 'starting_material',
          'ReactionsReactantSample' => 'reactant',
          'ReactionsSolventSample' => 'solvent',
          'ReactionsProductSample' => 'product',
        }.freeze

        # Temperature in °C, duration in h and the free-text conditions of +reaction+.
        def self.conditions(reaction)
          {
            temperature: Units.reaction_temperature(reaction.temperature),
            duration: Units.reaction_duration(reaction.duration),
            conditions: reaction.conditions.presence,
          }
        end

        # @param reaction_ids [Array<Integer>]
        # @param analyses [Boolean] whether to count the analyses of the products
        def initialize(reaction_ids, analyses: true)
          @by_reaction = ReactionsSample.where(reaction_id: reaction_ids, type: ROLES.keys)
                                        .includes(sample: %i[molecule molecule_name])
                                        .order(:position, :id)
                                        .select(&:sample)
                                        .group_by(&:reaction_id)
          product_ids = products_of(@by_reaction.values.flatten).map(&:sample_id)
          @analyses = analyses ? AnalysisKinds.by_sample(product_ids) : {}
          @interactions = Reaction.where(id: reaction_ids).interaction.pluck(:id).to_set
        end

        # @return [Array<ReactionsSample>] in the order of the reaction scheme
        def of(reaction_id)
          @by_reaction.fetch(reaction_id, [])
        end

        def products(reaction_id)
          products_of(of(reaction_id))
        end

        def reference(reaction_id)
          of(reaction_id).find(&:reference)
        end

        def role(reactions_sample)
          ROLES.fetch(reactions_sample.type)
        end

        def analyses(sample_id)
          @analyses.fetch(sample_id, {})
        end

        # @return [Array(Float, Float)] cf. Yields.percent
        def yield_of(product)
          return [nil, nil] unless yield_expected?(product.reaction_id)

          Yields.percent(product, reference(product.reaction_id))
        end

        # The ELN shows no yield for interaction reactions.
        def yield_expected?(reaction_id)
          @interactions.exclude?(reaction_id)
        end

        # The molecule name the ELN shows, else the sample name, sum formula or id.
        def name(sample)
          sample.showed_name.presence || sample.name.presence || sample.molecule_sum_formular.presence ||
            "sample #{sample.id}"
        end

        def smiles(sample)
          sample.molecule&.cano_smiles unless sample.decoupled
        end

        # The amount the ELN calculates with: the real amount when entered, else the target amount.
        def amount(sample)
          detected = sample.detect_amount_type
          Units.amount(detected['value'], detected['unit'])
        end

        def isolated(sample)
          Units.amount(sample.real_amount_value, sample.real_amount_unit)
        end

        def mmol(sample)
          mol = sample.amount_mol
          mol&.positive? ? Units.round_sig(mol * 1000) : nil
        end

        def equivalent(reactions_sample)
          value = reactions_sample.equivalent
          value.nil? || value.nan? ? nil : Units.round_sig(value)
        end

        # Nested entries for one reaction, for tools that list reactions of different chemistry.
        # @return [Hash] materials:, products:, solvents:
        def entries(reaction_id)
          grouped = of(reaction_id).group_by { |item| role(item) }
          grouped.default = []
          {
            materials: (grouped['starting_material'] + grouped['reactant']).map { |item| material_entry(item) },
            solvents: grouped['solvent'].map { |item| { name: name(item.sample), amount: amount(item.sample) } },
            products: grouped['product'].map { |item| product_entry(item) },
          }
        end

        def material_entry(item)
          sample = item.sample
          {
            role: role(item), sample_id: sample.id, name: name(sample), smiles: smiles(sample),
            reference: item.reference || nil, equivalent: equivalent(item), amount: amount(sample), mmol: mmol(sample)
          }
        end

        def product_entry(item)
          sample = item.sample
          shown, uncapped = yield_of(item)
          {
            sample_id: sample.id, short_label: sample.short_label, name: name(sample), smiles: smiles(sample),
            yield_percent: shown, yield_uncapped_percent: uncapped, isolated: isolated(sample),
            analyses: analyses(sample.id)
          }
        end

        private

        def products_of(items)
          items.select { |item| item.type == 'ReactionsProductSample' }
        end
      end
    end
  end
end
