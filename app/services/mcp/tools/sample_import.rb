# frozen_string_literal: true

module Mcp
  module Tools
    # Sample import from SDF, CSV or XLSX files: a read-only preview, then the import of the rows the user confirmed.
    module SampleImport
      ALL = [PreviewImport, ImportSamples].freeze
    end
  end
end
