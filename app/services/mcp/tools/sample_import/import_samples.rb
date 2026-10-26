# frozen_string_literal: true

module Mcp
  module Tools
    module SampleImport
      # Creates the ready rows of a file as samples, through create_samples' own creation path.
      class ImportSamples < ImportTool
        MAX_ROWS = 500
        ON_DUPLICATE = %w[skip skip_anywhere create].freeze
        ROW_RANGE = /\A\s*(\d+)\s*-\s*(\d+)\s*\z/.freeze

        tool 'import_samples',
             description: <<~TEXT.squish,
               Step 2 of importing samples from a file, after preview_import and the user's confirmation: creates
               one sample per ready row in the collection, all in one transaction, exactly as create_samples does
               (short label, molecule, analyses section, the collection and "All"). Pass the same upload_id or
               content_text, collection_id and column_mapping as to preview_import. By default every ready row is
               imported, at most #{MAX_ROWS} per call; for a longer file, or to import only some rows, give rows
               (row numbers as preview_import shows them, or ranges like "2-501"). Rows with errors are never
               imported. on_duplicate: skip (default) leaves out rows whose structure already has a sample in the
               target collection, skip_anywhere also when it is in any collection the user can read, create imports
               them anyway. Returns per row the created sample or why it was skipped.
             TEXT
             input_schema: {
               properties: SOURCE_FIELDS.merge(
                 rows: {
                   type: 'array', items: { type: %w[integer string] },
                   description: 'Row numbers to import (from preview_import), or ranges like "2-40"; default: all'
                 },
                 on_duplicate: {
                   type: 'string', enum: ON_DUPLICATE, default: 'skip',
                   description: 'What to do with a row whose structure already has a sample (see the description)'
                 },
               ),
               required: %w[collection_id],
             },
             read_only: false

        def call(arguments)
          check_arguments(arguments)
          collection_id = id_at(arguments, 'collection_id', required: true)
          decouple = boolean_at(arguments, 'decouple_missing_structures')
          on_duplicate = on_duplicate_at(arguments)
          requested = requested_rows(arguments)
          raise_if_invalid!

          collection = writable_collection!(collection_id)
          _, table, mapping = load_table(arguments)
          rows = check_rows(select_records(table, requested), mapping, collection, decouple)
          import(collection, rows, on_duplicate)
        end

        private

        def on_duplicate_at(arguments)
          value = arguments['on_duplicate'] || 'skip'
          return value if ON_DUPLICATE.include?(value)

          invalid('on_duplicate', "must be one of: #{ON_DUPLICATE.join(', ')}")
        end

        # @return [Array<Integer>, nil] the row numbers asked for, nil for all
        def requested_rows(arguments)
          raw = arguments['rows']
          return if raw.nil?
          return invalid('rows', 'must be a non-empty array of numbers or ranges') unless raw.is_a?(Array) && raw.any?

          numbers = raw.flat_map { |item| row_numbers(item) }.compact.uniq
          return invalid('rows', "at most #{MAX_ROWS} rows per call") if numbers.size > MAX_ROWS

          numbers
        end

        def row_numbers(item)
          return [item] if item.is_a?(Integer) && item.positive?

          number = Integer(item.to_s, exception: false)
          return [number] if number&.positive?

          range = ROW_RANGE.match(item.to_s)
          return (range[1].to_i..range[2].to_i).first(MAX_ROWS + 1) if range && range[1].to_i <= range[2].to_i

          invalid('rows', "#{item.inspect} is not a row number or range like \"2-40\"")
        end

        def select_records(table, requested)
          if requested.nil?
            return table.records if table.records.size <= MAX_ROWS

            raise ToolError, "The file has #{table.records.size} rows; import at most #{MAX_ROWS} per call by " \
                             'giving rows, e.g. ["2-501"], then the next range'
          end
          by_row = table.records.index_by(&:row)
          missing = requested.reject { |number| by_row.key?(number) }
          raise ToolError, "No such rows with content: #{missing.first(20).join(', ')}" if missing.any?

          requested.sort.map { |number| by_row[number] }
        end

        def import(collection, rows, on_duplicate)
          to_create, skipped = rows.partition { |row| skip_reason(row, on_duplicate).nil? }
          created = create_rows!(collection, to_create)
          {
            collection: Mcp::Serializers.collection(collection), created: created.size, skipped: skipped.size,
            rows: (created + skipped.map { |row| skipped_entry(row, on_duplicate) }).sort_by { |entry| entry[:row] }
          }
        end

        # @return [Array<Hash>] the created entries, in the order of +rows+
        def create_rows!(collection, rows)
          return [] if rows.empty?

          samples = create!(collection, rows.map { |row| { attributes: row.attributes, structure: row.structure } })
          samples.each { |sample| changed!(sample, :created) }
          rows.zip(samples).map { |row, sample| created_entry(row, sample) }
        end

        def skip_reason(row, on_duplicate)
          report = row.report
          return "not ready: #{report[:errors].join('; ')}" unless report[:ready]

          duplicate_reason(report[:duplicates], on_duplicate) if report[:duplicates] && on_duplicate != 'create'
        end

        def duplicate_reason(duplicates, on_duplicate)
          labels = ->(scope) { duplicates[scope].pluck(:short_label).join(', ') }
          return "already in the collection as #{labels.call(:in_collection)}" if duplicates[:in_collection]

          "already in the ELN as #{labels.call(:elsewhere)}" if on_duplicate == 'skip_anywhere'
        end

        def created_entry(row, sample)
          { row: row.report[:row], status: 'created',
            sample: { type: 'sample', id: sample.id, short_label: sample.short_label, name: sample.name }.compact }
        end

        def skipped_entry(row, on_duplicate)
          { row: row.report[:row], status: 'skipped', reason: skip_reason(row, on_duplicate),
            duplicates: row.report[:duplicates] }.compact
        end
      end
    end
  end
end
