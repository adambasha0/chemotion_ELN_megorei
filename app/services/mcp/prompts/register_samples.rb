# frozen_string_literal: true

module Mcp
  module Prompts
    # Bulk sample registration from a file, a pasted table or a photo of labels.
    class RegisterSamples < Prompt
      prompt 'register_samples',
             description: 'Register many samples at once from a file, a pasted table or a photo of labels.',
             arguments: [
               { name: 'collection_id', description: 'Target collection (asked if missing)', required: false },
             ],
             requires_write: true

      private

      def text(arguments)
        target = arguments['collection_id'].presence
        <<~TEXT
          I want to register samples in my ELN from the list, file or photo I provide next.
          Target: #{target ? "collection #{target}" : 'ask me which collection (call list_collections)'}.

          1. Read every row: name, structure (SMILES), amount and unit, purity, location, external label.
             If only a name or CAS number is given, derive the SMILES and mark it "derived - please check".
          2. Show me the mapped table and flag ambiguous rows.
          3. Call create_samples with dry_run true (at most 100 per call) and show me the preview and any problems.
          4. Only after I confirm, call create_samples without dry_run.
          5. Report the created short labels.
        TEXT
      end
    end
  end
end
