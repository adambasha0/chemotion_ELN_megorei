# frozen_string_literal: true

module Mcp
  module Prompts
    # Pre-experiment hazard review of a planned reaction.
    class SafetyCheck < Prompt
      prompt 'safety_check',
             description: 'Hazard review of a planned reaction from its materials and the ELN safety data.',
             arguments: [{ name: 'reaction_id', description: 'Reaction id', required: true }]

      private

      def text(arguments)
        <<~TEXT
          Do a safety check of reaction #{arguments['reaction_id']} before I run it.

          1. Call get_reaction and get_safety_data (reaction_id) for it.
          2. Table per material: name, role, amount, GHS pictograms and H statements. Mark the source of every
             entry: "ELN" for data returned by get_safety_data, otherwise "general knowledge - verify against the SDS".
          3. Reaction-level hazards: exotherms, gas evolution, pressure, incompatible combinations, temperature versus
             solvent boiling point, and scale.
          4. Required PPE, engineering controls and waste streams.
          5. List the materials without safety data in the ELN and suggest adding their SDS in the Chemicals tab.

          Be conservative. This supports, and does not replace, the formal risk assessment. Do not write to the ELN.
        TEXT
      end
    end
  end
end
