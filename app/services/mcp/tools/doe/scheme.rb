# frozen_string_literal: true

module Mcp
  module Tools
    module Doe
      # A reaction's materials as its variations table groups them, with the amounts the reaction scheme shows.
      class Scheme
        GROUPS = {
          'ReactionsStartingMaterialSample' => 'startingMaterials', 'ReactionsReactantSample' => 'reactants',
          'ReactionsSolventSample' => 'solvents', 'ReactionsProductSample' => 'products'
        }.freeze
        ROLES = {
          'startingMaterials' => 'starting_material', 'reactants' => 'reactant', 'solvents' => 'solvent',
          'products' => 'product'
        }.freeze

        attr_reader :reaction, :links

        def initialize(reaction)
          @reaction = reaction
          @links = reaction.reactions_samples.where(type: GROUPS.keys).includes(sample: %i[molecule molecule_name])
                           .order(:position, :id).to_a
        end

        def link(sample_id)
          links.find { |link| link.sample_id == sample_id }
        end

        def group(link)
          GROUPS.fetch(link.type)
        end

        def role(link)
          ROLES.fetch(group(link))
        end

        def of(group)
          links.select { |link| self.group(link) == group }
        end

        def reference
          links.find { |link| link.reference && VariationCells::REAGENTS.include?(group(link)) }
        end

        def name(link)
          sample = link.sample
          sample.showed_name.presence || sample.name.presence || sample.molecule_sum_formular.presence ||
            "sample #{sample.id}"
        end

        # The sample's amount as the scheme shows it, in g, l and mol. Cf. Stoichiometry::Entries.
        def material(link)
          @materials ||= {}
          @materials[link.id] ||= begin
            value, unit = Stoichiometry::Entries.active_amount(link.sample)
            Stoichiometry::Entries.material(link.sample, value: value, unit: unit, coefficient: link.coefficient)
          end
        end

        # Why the variations of this reaction cannot be computed here, if they cannot.
        def unsupported
          return 'it is a gas-phase reaction, whose variations table has other columns' if reaction.gaseous
          return 'it has sequence-based macromolecule reactants' if reaction.reactions_reactant_sbmm_samples.exists?

          link = links.find { |candidate| Stoichiometry::Entries.unsupported_reason(candidate.sample) }
          link && "#{name(link)} is #{Stoichiometry::Entries.unsupported_reason(link.sample)}"
        end

        # The volume concentrations refer to, in l. Cf. Reaction#reactionVolumeForConcentration in models/Reaction.js.
        def concentration_volume
          solvents = of('solvents').sum { |link| material(link).amount_l.to_f }
          volume = case reaction.concentration_mode
                   when 'reaction_volume' then reaction.volume.to_f.positive? ? reaction.volume.to_f : solvents
                   when 'combined' then solvents + combined_materials_volume
                   else solvents
                   end
          volume.positive? ? volume : nil
        end

        private

        def combined_materials_volume
          (of('startingMaterials') + of('reactants')).sum do |link|
            volume = material(link).amount_l.to_f
            volume.positive? ? volume : 0
          end
        end
      end
    end
  end
end
