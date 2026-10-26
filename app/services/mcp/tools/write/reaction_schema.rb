# frozen_string_literal: true

module Mcp
  module Tools
    module Write
      # Argument schema shared by create_reaction and update_reaction.
      module ReactionSchema
        ROLES = {
          'starting_material' => 'starting_materials', 'reactant' => 'reactants', 'solvent' => 'solvents',
          'product' => 'products'
        }.freeze
        EQUIVALENT_ROLES = %w[starting_material reactant].freeze
        # Cf. statusOptions and purificationOptions in components/staticDropdownOptions/options.js.
        STATUSES = ['Planned', 'Running', 'Done', 'Analyses Pending', 'Successful', 'Not Successful'].freeze
        PURIFICATIONS = %w[
          Flash-Chromatography TLC HPLC Extraction Distillation Dialysis Filtration Sublimation Crystallisation
          Recrystallisation Precipitation
        ].freeze
        TEMPERATURE_UNITS = { 'c' => '°C', 'f' => '°F', 'k' => 'K' }.freeze
        # Cf. DurationUnit in models/Reaction.js; the duration is stored as e.g. "2 Hour(s)".
        DURATION_UNITS = {
          'weeks' => 'Week(s)', 'days' => 'Day(s)', 'hours' => 'Hour(s)', 'minutes' => 'Minute(s)',
          'seconds' => 'Second(s)'
        }.freeze

        REACTION_FIELDS = {
          name: { type: 'string', description: 'Reaction name' },
          description: { type: 'string', description: 'Procedure as plain text; replaces the current description' },
          observation: { type: 'string', description: 'Observations as plain text; replaces the current ones' },
          status: { type: 'string', enum: STATUSES + [''], description: 'Reaction status; "" clears it' },
          temperature: {
            type: 'object',
            properties: {
              value: { type: %w[number string], description: 'e.g. 80, or a range such as "20-25"' },
              unit: { type: 'string', enum: TEMPERATURE_UNITS.values, default: '°C' },
            },
            required: %w[value],
            additionalProperties: false,
          },
          duration: {
            type: 'object',
            properties: {
              value: { type: 'number', minimum: 0 },
              unit: { type: 'string', enum: DURATION_UNITS.keys },
            },
            required: %w[value unit],
            additionalProperties: false,
          },
          purification: { type: 'array', items: { type: 'string', enum: PURIFICATIONS } },
        }.freeze

        MATERIAL_SCHEMA = {
          type: 'object',
          properties: {
            role: { type: 'string', enum: ROLES.keys },
            sample_id: {
              type: 'integer',
              description: 'Existing sample to use; a starting material, reactant or solvent becomes a split of it',
            },
            smiles: { type: 'string', description: 'Structure of a new sample, instead of sample_id' },
            molfile: { type: 'string', description: 'Molfile of a new sample, instead of sample_id' },
            name: { type: 'string', description: 'Name of a new sample (with smiles or molfile)' },
            amount_value: {
              type: 'number', minimum: 0,
              description: 'Planned amount; for a product the amount actually obtained'
            },
            amount_unit: WriteTool::AMOUNT_UNIT_SCHEMA,
            equivalent: { type: 'number', minimum: 0, description: 'Starting materials and reactants only' },
            reference: { type: 'boolean', description: 'The one starting material or reactant amounts relate to' },
            coefficient: { type: 'number', minimum: 0, description: 'Stoichiometric coefficient, default 1' },
          },
          required: %w[role],
          additionalProperties: false,
        }.freeze

        MATERIALS_DESCRIPTION = <<~TEXT.squish
          Each material has a role and either sample_id (an existing sample; starting materials, reactants and
          solvents become a split subsample of it, as when dragging a sample into a reaction in the UI) or smiles or
          molfile (+ name) for a new sample. Products are always new samples, named <reaction short label>-A, -B, ...
          unless a name is given.
          Amounts take a unit (#{WriteTool::AMOUNT_UNITS.keys.join(', ')}). Mark one starting material
          reference: true; the equivalents of other starting materials and reactants given without one are computed
          from the amounts.
        TEXT
      end
    end
  end
end
