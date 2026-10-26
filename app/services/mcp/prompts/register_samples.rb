# frozen_string_literal: true

module Mcp
  module Prompts
    # Bulk sample registration: files and tables through preview_import/import_samples, labels through create_samples.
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

          For a file (SDF, CSV or XLSX) or a table (also one in a PDF or pasted text):
          1. Pass the file to preview_import: upload it (request_upload, then the upload_url) or, for CSV or SDF
             text, give it as content_text. For a table in a PDF or image, extract it yourself as CSV with a header.
          2. Show me the column mapping and a table of the rows: name, structure (formula), amount, purity,
             duplicates, errors and warnings. If columns are mapped wrongly, call preview_import again with
             column_mapping.
          3. Only after I confirm, call import_samples with the same file, collection_id and column_mapping (and the
             rows I chose, at most 500 per call).

          For a photo of labels or a few samples typed out:
          1. Read every entry: name, structure (SMILES), amount and unit, purity, location, external label.
             If only a name or CAS number is given, derive the SMILES and mark it "derived - please check".
          2. Call create_samples with dry_run true (at most 100 per call) and show me the preview and any problems.
          3. Only after I confirm, call create_samples without dry_run.

          Finally report the created short labels and any rows that were skipped, with why.
        TEXT
      end
    end
  end
end
