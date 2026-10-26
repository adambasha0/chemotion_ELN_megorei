# frozen_string_literal: true

module Mcp
  module Prompts
    # Journal- or thesis-style experimental procedure for one reaction.
    class ExperimentalSection < Prompt
      prompt 'experimental_section',
             description: 'Write the experimental procedure and characterisation data of a reaction from the ELN.',
             arguments: [
               { name: 'reaction_id', description: 'Reaction id', required: true },
               { name: 'style', description: 'ACS | RSC | thesis (default: ACS)', required: false },
             ]

      private

      def text(arguments)
        <<~TEXT
          Write the experimental section for reaction #{arguments['reaction_id']} in #{arguments['style'].presence || 'ACS'} style.

          1. Call get_reaction for it, then get_sample and get_analyses (element_type sample) for each product.
          2. Compose:
             - A heading with the product name as recorded in the ELN.
             - The procedure: every material with its amount (mass or volume), mmol and equivalents as recorded,
               solvent and volume, temperature, duration, workup and purification as recorded, and the yield
               (mass and %).
             - Characterisation: copy the recorded analysis content (NMR, MS, IR, ...) verbatim, in the style's format.
          3. Where data is missing, insert a visible placeholder such as [missing: 13C NMR] and list all gaps at the end.

          Rules: never invent amounts, yields or spectroscopic data; only reformat what the ELN returns.
          Do not write anything to the ELN unless I ask.
        TEXT
      end
    end
  end
end
