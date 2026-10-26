# frozen_string_literal: true

module Mcp
  module Tools
    module Write
      # Follows the UI's reaction copy (Reaction.copyFromReactionAndCollectionId, keeping amounts) and scales them.
      class ScaleReaction < ReactionTool
        include ReactionCreation

        # Cf. Reaction#buildCopy: a copy keeps these and starts over on status, role, timestamps and Rf value.
        COPIED_ATTRIBUTES = %w[
          description observation purification dangerous_products tlc_solvents tlc_description temperature solvent
          duration rxno conditions vessel_size reaction_type ph_operator ph_value concentration_mode
          use_reaction_volume lock_reaction_volume
        ].freeze
        TARGET = {
          type: 'object',
          properties: { value: { type: 'number', exclusiveMinimum: 0 }, unit: AMOUNT_UNIT_SCHEMA },
          required: %w[value unit],
          additionalProperties: false,
          description: 'New amount of the reference material, instead of factor',
        }.freeze

        tool 'scale_reaction',
             description: <<~TEXT.squish,
               Create a scaled copy of an existing reaction, as copying a reaction in the UI does, with every amount
               multiplied by one factor: give factor (2 doubles it) or target, the new amount of the reference
               material. The copy is a new reaction named "<name> (scaled ×factor)" with the original's conditions,
               description and observation. Starting materials, reactants and solvents become new splits of the same
               source samples (a material that was not split from one is copied); products become new samples without
               amounts. Amounts keep their units and equivalents stay the same; the original reaction is not changed.
               This writes real records: call with dry_run: true first to see every scaled amount in mmol, mg and mL.
               Gas-phase, polymer, mixture, weight-percentage and protein (SBMM) reactions are not supported.
             TEXT
             input_schema: {
               properties: {
                 reaction_id: { type: 'integer', description: 'Reaction to scale; it stays as it is' },
                 collection_id: { type: 'integer', description: 'Collection to create the scaled reaction in' },
                 factor: { type: 'number', exclusiveMinimum: 0, description: 'Multiplies every amount' },
                 target: TARGET,
                 dry_run: { type: 'boolean', default: false, description: 'Preview the scaled amounts only' },
               },
               required: %w[reaction_id collection_id],
             },
             read_only: false

        def call(arguments)
          check_arguments(arguments)
          reaction_id = id_at(arguments, 'reaction_id', required: true)
          collection_id = id_at(arguments, 'collection_id', required: true)
          factor, target = scaling_at(arguments)
          dry_run = boolean_at(arguments, 'dry_run')
          raise_if_invalid!

          original = find_full_detail_reaction!(reaction_id)
          links = material_links(original)
          check_supported!(original, links)
          collection = writable_collection!(collection_id)
          plan = plan(original, links, factor || factor_for(links, target))
          dry_run ? preview(collection, plan) : scale!(collection, plan)
        end

        private

        Plan = Struct.new(:original, :links, :factor, :materials, :table, keyword_init: true)

        # @return [Array(Float, Amount)] the factor or the target amount, whichever is given
        def scaling_at(arguments)
          factor = number_at(arguments, 'factor', range: 0..)
          invalid('factor', 'must be > 0') if factor&.zero?
          target = target_at(arguments)
          given = [arguments['factor'], arguments['target']].compact.size
          invalid('arguments', 'give factor or target') if given.zero?
          invalid('arguments', 'give factor or target, not both') if given > 1
          [factor, target]
        end

        def target_at(arguments)
          raw = value_object_at(arguments, 'target')
          return unless raw

          amount = amount_at(raw, 'value', 'unit', 'target')
          return amount if amount.nil? || amount.value.positive?

          invalid('target.value', 'must be > 0')
        end

        def check_supported!(reaction, links)
          problems = []
          problems << 'it is a gas-phase reaction' if reaction.gaseous
          problems << 'it uses weight percentages' if reaction.weight_percentage
          problems << 'it has protein (SBMM) reactants' if reaction.reactions_reactant_sbmm_samples.exists?
          links.each do |link|
            reason = Stoichiometry::Entries.unsupported_reason(link.sample, link.gas_type)
            problems << "#{Stoichiometry::Entries.label(link.sample)} is #{reason}" if reason
          end
          return if problems.empty?

          raise ToolError, "Reaction #{reaction.id} cannot be scaled here: #{problems.join('; ')}"
        end

        def factor_for(links, target)
          link = links.find(&:reference)
          raise ToolError, 'The reaction has no reference material; give factor instead of target' unless link

          material = Stoichiometry::Entries.from_link(link).material
          factor = Stoichiometry.scale_factor(material, material.with_amount(target.value, target.unit))
          return factor if factor&.positive?

          raise ToolError, 'The reference material has no amount to scale from; give factor instead of target'
        end

        def plan(original, links, factor)
          materials = links.each_with_index.map { |link, index| scaled_material(link, factor, "materials[#{index}]") }
          raise_if_invalid!

          entries = links.map { |link| Stoichiometry::Entries.from_link(link) }
          Plan.new(original: original, links: links, factor: factor, materials: materials,
                   table: Stoichiometry::Table.new(entries, factor: factor))
        end

        # Cf. Reaction#buildCopy: a split material is split again from its source, any other material copied.
        def scaled_material(link, factor, path)
          sample = link.sample
          material = {
            role: Stoichiometry::Entries::ROLES.fetch(link.type), reference: link.reference || false,
            equivalent: link.equivalent, coefficient: link.coefficient,
            link: link.attributes.slice('waste', 'show_label', 'conversion_rate')
          }
          return material.merge(copy_of: sample, sample_attributes: no_amounts(sample)) if material[:role] == 'product'

          attributes = scaled_amounts(sample, factor)
          source = split_source(sample, path)
          material.merge(sample_attributes: attributes).merge(source ? { sample: source } : { copy_of: sample })
        end

        def split_source(sample, path)
          sample.parent_id && find_full_detail!(Sample, sample.parent_id)
        rescue ToolError => e
          invalid(path, "the source of #{Stoichiometry::Entries.label(sample)}: #{e.message}")
        end

        # The amount the scheme shows becomes the target amount, in the same unit.
        def scaled_amounts(sample, factor)
          value, unit = Stoichiometry::Entries.active_amount(sample)
          {
            'target_amount_value' => value && (value * factor), 'target_amount_unit' => unit || 'g',
            'real_amount_value' => nil, 'real_amount_unit' => nil, 'metrics' => sample.metrics,
            'dry_solvent' => sample.dry_solvent
          }
        end

        def no_amounts(sample)
          {
            'target_amount_value' => nil, 'target_amount_unit' => sample.target_amount_unit,
            'real_amount_value' => nil, 'real_amount_unit' => sample.real_amount_unit
          }
        end

        def copy_attributes(plan)
          original = plan.original
          original.attributes.slice(*COPIED_ATTRIBUTES).merge(
            'name' => "#{original.name.presence || original.short_label} (scaled ×#{factor_text(plan.factor)})",
            'volume' => original.volume && (original.volume * plan.factor),
            'origin' => { 'id' => original.id, 'short_label' => original.short_label },
          )
        end

        def factor_text(factor)
          format('%g', factor.round(4))
        end

        def scale!(collection, plan)
          tracked = source_ids(plan.materials) + plan.links.map(&:sample_id)
          (reaction, samples), side_effects = with_side_effects(reaction_relations(tracked)) do
            ActiveRecord::Base.transaction { create_reaction!(collection, copy_attributes(plan), plan.materials) }
          end
          changed!(reaction, :created)
          samples.each { |sample| changed!(sample, :created) }
          report_side_effects(side_effects)
          result(reaction, plan)
        end

        # The stored plain-text description and observation are filled in by a background job.
        def result(reaction, plan)
          original = plan.original
          texts = { 'description' => original.plain_text_description, 'observation' => original.plain_text_observation }
          reaction_result(reaction, texts.compact).merge(
            scaled_from: { id: original.id, short_label: original.short_label }, factor: plan.factor.round(6),
            warnings: plan.table.tap(&:rows).warnings
          )
        end

        def preview(collection, plan)
          rows = plan.table.rows
          {
            dry_run: true,
            factor: plan.factor.round(6),
            collection: Mcp::Serializers.collection(collection),
            scaled_from: { id: plan.original.id, short_label: plan.original.short_label, name: plan.original.name },
            reaction: { name: copy_attributes(plan)['name'] },
            materials: rows.zip(plan.materials).map { |row, material| row.merge(source: preview_source(material)) },
            warnings: plan.table.warnings,
          }
        end

        def preview_source(material)
          sample = material[:sample] || material[:copy_of]
          action = if material[:sample] then 'split of'
                   elsif material[:role] == 'product' then 'new product like'
                   else 'copy of'
                   end
          { action: action, sample_id: sample.id, short_label: sample.short_label }
        end
      end
    end
  end
end
