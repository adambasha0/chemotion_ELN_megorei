# frozen_string_literal: true

module Mcp
  module Tools
    module Write
      # Read-only; it sits with the write tools for their material parsing.
      class CalculateStoichiometry < ReactionTool
        MAX_MATERIALS = 50
        OVERRIDES = {
          purity: {
            type: 'number', minimum: 0, maximum: 1, description: "Purity as a fraction; default the sample's, else 1"
          },
          density: { type: 'number', minimum: 0, description: 'Density in g/mL, which gives a liquid its volume' },
          molarity: { type: 'number', minimum: 0, description: 'Concentration in mol/L, for a solution' },
        }.freeze
        INPUT_MATERIAL = MATERIAL_SCHEMA.merge(
          properties: MATERIAL_SCHEMA[:properties].merge(
            sample_id: {
              type: 'integer',
              description: 'Existing sample: its molecular weight, purity, density and molarity are used, and its ' \
                           'amount unless you give one',
            },
            amount_value: { type: 'number', minimum: 0, description: 'For a product, the amount obtained' },
          ).merge(OVERRIDES),
        ).freeze
        SCALE = {
          type: 'object',
          properties: { value: { type: 'number', exclusiveMinimum: 0 }, unit: AMOUNT_UNIT_SCHEMA },
          required: %w[value unit],
          additionalProperties: false,
          description: 'A new amount of the reference material; every other amount scales with it',
        }.freeze

        tool 'calculate_stoichiometry',
             description: <<~TEXT.squish,
               Compute a reaction's amounts with the ELN's own formulas, so you never do chemistry arithmetic
               yourself. Per material: molecular weight, moles (mmol), mass (mg), volume (mL, for liquids via density
               and solutions via molarity), equivalents and the purity applied; per product the theoretical yield
               (mass at full conversion) and, when it has an amount, the yield. Give reaction_id for an existing
               reaction, or materials with one reference: true that has an amount; amounts take a unit
               (#{AMOUNT_UNITS.keys.join(', ')}) and a material may give equivalent instead of an amount. scale sets a
               new amount for the reference and scales every other amount with it. Writes nothing. Warnings say what
               cannot be computed, e.g. a volume without density; mixtures, polymers and gas-phase materials are not
               supported.
             TEXT
             input_schema: {
               properties: {
                 reaction_id: { type: 'integer', description: 'Existing reaction to use; give this or materials' },
                 materials: { type: 'array', maxItems: MAX_MATERIALS, items: INPUT_MATERIAL },
                 scale: SCALE,
               },
             },
             read_only: true

        def call(arguments)
          check_arguments(arguments)
          reaction_id = id_at(arguments, 'reaction_id')
          scale = scale_at(arguments)
          entries = check_source(arguments, reaction_id) ? material_entries(arguments) : []
          raise_if_invalid!

          reaction = find_full_detail_reaction!(reaction_id) if reaction_id
          entries = reaction_entries(reaction) if reaction
          result(reaction, Stoichiometry::Table.new(entries, scale: scale && [scale.value, scale.unit]))
        end

        private

        # @return [Boolean] whether the materials are given
        def check_source(arguments, reaction_id)
          given = arguments.key?('materials')
          invalid('arguments', 'give reaction_id or materials, not both') if reaction_id && given
          invalid('arguments', 'give reaction_id or materials') unless reaction_id || given
          given && !reaction_id
        end

        def scale_at(arguments)
          raw = value_object_at(arguments, 'scale')
          return unless raw

          amount = amount_at(raw, 'value', 'unit', 'scale')
          return amount if amount.nil? || amount.value.positive?

          invalid('scale.value', 'must be > 0')
        end

        def material_keys
          INPUT_MATERIAL[:properties].keys
        end

        def parse_material(raw, path)
          material = super
          invalid(path, 'give an amount or an equivalent, not both') if material[:amount] && material[:equivalent]
          material.merge(overrides: overrides_at(raw, path))
        end

        # Setting one of density and molarity clears the other, as the sample form does (cf. Sample#setDensity).
        def overrides_at(raw, path)
          overrides = {
            purity: number_at(raw, 'purity', path, range: 0..1), density: number_at(raw, 'density', path, range: 0..),
            molarity: number_at(raw, 'molarity', path, range: 0..)
          }.compact
          given = overrides.slice(:density, :molarity).keys
          invalid(path, 'give density or molarity, not both') if given.size > 1
          { density: :molarity, molarity: :density }.slice(*given).each_value { |other| overrides[other] = 0.0 }
          overrides
        end

        def material_entries(arguments)
          materials = parse_materials(arguments, 'materials', max: MAX_MATERIALS)
          if materials.any? && materials.none? { |material| material[:reference] }
            invalid('materials', 'mark one material reference: true')
          end
          return [] if errors.any?

          materials.map { |material| entry_for(material) }
        end

        def entry_for(material)
          entry = material[:sample] ? sample_entry(material) : structure_entry(material)
          entry.reference = material[:reference] || false
          entry.equivalent = material[:equivalent]
          entry
        end

        # A sample without an amount or equivalent brings its own amount, as its split would.
        def sample_entry(material)
          sample = material[:sample]
          amount = material[:amount]
          value, unit = amount ? [amount.value, amount.unit] : sample_amount(sample, material)
          Stoichiometry::Entry.new(
            label: material[:name] || Stoichiometry::Entries.label(sample), role: material[:role],
            material: Stoichiometry::Entries.material(sample, value: value, unit: unit,
                                                              coefficient: material[:coefficient],
                                                              overrides: material[:overrides]),
            unsupported: Stoichiometry::Entries.unsupported_reason(sample), info: { sample_id: sample.id }
          )
        end

        def sample_amount(sample, material)
          material[:equivalent] ? [nil, 'g'] : Stoichiometry::Entries.active_amount(sample)
        end

        # The molecular weight the ELN would store: an existing molecule's, else OpenBabel's.
        def structure_entry(material)
          structure = material[:structure]
          amount = material[:amount]
          overrides = material[:overrides]
          weight = structure.existing_molecule&.molecular_weight || structure.babel_info[:mol_wt]
          Stoichiometry::Entry.new(
            label: material[:name] || structure.canonical_smiles, role: material[:role],
            material: Stoichiometry::Material.new(
              value: amount&.value, unit: amount&.unit || 'g', molecular_weight: weight,
              purity: overrides[:purity], density: overrides.fetch(:density, 0.0),
              molarity: overrides.fetch(:molarity, 0.0), coefficient: material[:coefficient]
            ),
            info: { smiles: structure.canonical_smiles, sum_formula: structure.formula }
          )
        end

        def reaction_entries(reaction)
          warn!('It uses weight percentages, which this calculation leaves out.') if reaction.weight_percentage
          warn!('Its protein (SBMM) reactants are left out.') if reaction.reactions_reactant_sbmm_samples.exists?
          material_links(reaction).map { |link| Stoichiometry::Entries.from_link(link) }
        end

        def result(reaction, table)
          rows = table.rows
          {
            reaction: reaction && { id: reaction.id, short_label: reaction.short_label, name: reaction.name },
            reference: table.reference&.label,
            scale_factor: table.factor&.round(6),
            materials: rows,
            warnings: notes + table.warnings,
          }.compact
        end

        def warn!(message)
          notes << message
        end

        def notes
          @notes ||= []
        end
      end
    end
  end
end
