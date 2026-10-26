# frozen_string_literal: true

require 'charlock_holmes'

module Mcp
  module Tools
    module SampleImport
      # The file a sample import reads: the bytes of a staged upload (request_upload) or inline text, and its format.
      class SourceFile
        FORMATS = %w[sdf csv xlsx].freeze
        MAX_BYTES = 20.megabytes
        EXTENSIONS = {
          'sdf' => 'sdf', 'sd' => 'sdf', 'mol' => 'sdf', 'csv' => 'csv', 'tsv' => 'csv', 'xlsx' => 'xlsx'
        }.freeze
        ZIP_MAGIC = "PK\x03\x04".b.freeze
        BOM = [0xFEFF].pack('U').freeze

        attr_reader :filename, :bytes, :format

        # @param format [String] auto, sdf, csv or xlsx
        # @raise [ToolError] when the format cannot be read
        def initialize(filename:, bytes:, format: 'auto')
          @filename = filename
          @bytes = bytes.to_s.b
          raise ToolError, "The file is larger than #{MAX_BYTES / 1.megabyte} MB" if @bytes.bytesize > MAX_BYTES
          raise ToolError, 'The file is empty' if @bytes.empty?

          @format = format == 'auto' || format.nil? ? detect_format : format
        end

        # The content as UTF-8, converted from the encoding it was saved in as the ELN's SDF import does.
        # Cf. Import::ImportSdf#read_data.
        def text
          @text ||= begin
            utf8 = bytes.dup.force_encoding(Encoding::UTF_8)
            utf8 = convert(bytes) unless utf8.valid_encoding?
            utf8.delete_prefix(BOM)
          end
        end

        private

        def detect_format
          extension = File.extname(filename.to_s).delete_prefix('.').downcase
          from_extension = EXTENSIONS[extension]
          return 'xlsx' if bytes.start_with?(ZIP_MAGIC)
          return from_extension if from_extension && from_extension != 'xlsx'
          raise ToolError, 'Legacy .xls files are not supported: save the sheet as .xlsx or .csv' if extension == 'xls'

          sdf_like? ? 'sdf' : 'csv'
        end

        def sdf_like?
          sample = text[0, 64.kilobytes]
          sample.include?('$$$$') || sample.match?(/^M  END\s*$/)
        end

        def convert(raw)
          detection = CharlockHolmes::EncodingDetector.detect(raw)
          encoding = detection && detection[:encoding]
          raise ToolError, 'The file is not text in a known encoding' unless encoding

          CharlockHolmes::Converter.convert(raw, encoding, 'UTF-8').force_encoding(Encoding::UTF_8)
        end
      end
    end
  end
end
