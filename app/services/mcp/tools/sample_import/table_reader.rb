# frozen_string_literal: true

require 'csv'
require 'roo'

module Mcp
  module Tools
    module SampleImport
      # Reads a SourceFile into columns and records, without touching the database. CSV/XLSX rows are numbered and
      # filtered as in Import::ImportSamples; SDF records are split and their tags read by Import::ImportSdf itself.
      class TableReader
        Table = Struct.new(:columns, :records, keyword_init: true)
        # @!attribute cells [Hash{String => String}] cell or data-tag text by column
        # @!attribute molfile [String, nil] the record's CTAB (SDF only)
        # @!attribute title [String, nil] the molfile's title line (SDF only)
        Record = Struct.new(:row, :cells, :molfile, :title, keyword_init: true)
        MAX_RECORDS = 20_000
        SEPARATORS = [',', ';', "\t"].freeze

        def self.read(source)
          new(source).read
        end

        def initialize(source)
          @source = source
        end

        # @return [Table]
        # @raise [ToolError] when the file cannot be read as its format
        def read
          table = case @source.format
                  when 'sdf' then read_sdf
                  when 'xlsx' then read_xlsx
                  else read_csv
                  end
          raise ToolError, "No rows found in the #{@source.format.upcase} file" if table.records.empty?
          raise ToolError, "The file has more than #{MAX_RECORDS} rows; split it" if table.records.size > MAX_RECORDS

          table
        end

        private

        def read_csv
          text = @source.text
          rows = CSV.parse(text, col_sep: separator(text), liberal_parsing: true)
          tabulate(rows.each_with_index.map { |cells, index| [index + 1, cells] })
        rescue CSV::MalformedCSVError => e
          raise ToolError, "The CSV could not be read: #{e.message}"
        end

        # The separator that splits the first line into the most cells, as spreadsheets export ',' or ';'.
        def separator(text)
          first_line = text.each_line.find { |line| line.strip.present? }.to_s
          SEPARATORS.max_by { |sep| first_line.count(sep) }
        end

        def read_xlsx
          Tempfile.create(['mcp-import', '.xlsx'], binmode: true) do |file|
            file.write(@source.bytes)
            file.flush
            sheet = main_sheet(Roo::Excelx.new(file.path))
            first = sheet.first_row
            rows = first ? (first..sheet.last_row).map { |number| [number, sheet.row(number).map { |c| cell(c) }] } : []
            tabulate(rows)
          end
        rescue Zip::Error, ArgumentError, IOError => e
          raise ToolError, "The XLSX file could not be read: #{e.message}"
        end

        # Cf. Import::ImportSamples#set_main_sheet.
        def main_sheet(xlsx)
          name = (%w[sample sample_chemicals] & xlsx.sheets).first || xlsx.sheets.first
          xlsx.sheet(name)
        end

        def cell(value)
          case value
          when Float then value.finite? && value == value.to_i ? value.to_i.to_s : value.to_s
          when Date, Time then value.iso8601
          when nil then nil
          else value.to_s
          end
        end

        # @param rows [Array(Integer, Array)] sheet row number and cells
        def tabulate(rows)
          rows = rows.reject { |_, cells| blank_row?(cells) }
          return Table.new(columns: [], records: []) if rows.empty?

          columns = header(rows.first.last)
          records = rows.drop(1).map do |number, cells|
            values = columns.each_with_index.to_h { |column, index| [column, cell_text(cells[index])] }
            Record.new(row: number, cells: values.compact)
          end
          Table.new(columns: columns, records: records)
        end

        # rstrip only: a molfile cell's title line may be blank. Cf. Import::ImportSamples#get_data_from_molfile.
        def cell_text(value)
          text = value.to_s
          text.rstrip unless text.strip.empty?
        end

        def blank_row?(cells)
          Array(cells).all? { |value| value.to_s.strip.empty? }
        end

        # Blank headers get a name and repeated ones a number, so every column can be mapped.
        def header(cells)
          seen = Hash.new(0)
          cells.each_with_index.map do |value, index|
            name = value.to_s.strip.presence || "column #{index + 1}"
            seen[name] += 1
            seen[name] > 1 ? "#{name} (#{seen[name]})" : name
          end
        end

        def read_sdf
          sdf = ::Import::ImportSdf.new(raw_data: [])
          records = sdf.split_into_records(@source.text).reject { |record| record.strip.empty? }
          columns = []
          entries = records.each_with_index.map do |record, index|
            tags = sdf.process_molfile_opt_data(record).compact_blank
            columns |= tags.keys
            Record.new(row: index + 1, cells: tags, molfile: sdf.sanitize_molfile(record), title: title(record))
          end
          Table.new(columns: columns, records: entries)
        end

        def title(record)
          record.lines.first.to_s.strip.presence
        end
      end
    end
  end
end
