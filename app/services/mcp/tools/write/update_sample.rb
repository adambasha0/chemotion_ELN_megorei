# frozen_string_literal: true

module Mcp
  module Tools
    module Write
      class UpdateSample < WriteTool
        FIELDS = SAMPLE_FIELDS.merge(
          real_amount_value: { type: 'number', minimum: 0, description: 'Amount obtained, in real_amount_unit' },
          real_amount_unit: AMOUNT_UNIT_SCHEMA,
        ).freeze

        tool 'update_sample',
             description: <<~TEXT.squish,
               Change plain fields of one existing sample (name, labels, amounts, purity, density, molarity, location,
               description). This edits a real lab record; only the fields you pass change, and the structure cannot
               be changed here. Amounts take a unit (#{AMOUNT_UNITS.keys.join(', ')}) and are stored in g, l or mol;
               purity is a fraction (0.98 = 98 %), density g/mL, molarity mol/L. Needs write access to the sample.
             TEXT
             input_schema: {
               properties: { id: { type: 'integer', description: 'Sample id' } }.merge(FIELDS),
               required: %w[id],
             },
             read_only: false

        def call(arguments)
          check_arguments(arguments)
          id = id_at(arguments, 'id', required: true)
          raise_if_invalid!

          sample = find_updatable!(Sample, id)
          attributes = sample_attributes(arguments, amount_kinds: %w[target real], metrics: sample.metrics)
          invalid('arguments', "give at least one field to change (#{FIELDS.keys.join(', ')})") if attributes.empty?
          raise_if_invalid!

          _, side_effects = with_side_effects(reaction_relations([sample.id])) { sample.update!(attributes) }
          changed!(sample, :updated)
          report_side_effects(side_effects)
          Mcp::Serializers.sample(sample)
        end
      end
    end
  end
end
