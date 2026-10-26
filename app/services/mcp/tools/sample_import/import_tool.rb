# frozen_string_literal: true

module Mcp
  module Tools
    module SampleImport
      # Base of preview_import and import_samples: reads the file, maps its columns and checks every row the way
      # create_samples checks an entry, so a row the preview calls ready is one import_samples creates.
      class ImportTool < Write::CreateSamples
        FORMAT_SCHEMA = {
          type: 'string', enum: %w[auto] + SourceFile::FORMATS, default: 'auto',
          description: 'File format; auto detects it from the file name and content'
        }.freeze
        SOURCE_FIELDS = {
          upload_id: {
            type: 'string',
            description: 'upload_id from request_upload, once the SDF, CSV or XLSX file is uploaded to its upload_url',
          },
          content_text: {
            type: 'string',
            description: 'The whole file as text instead of an upload: CSV with a header row, or SDF; at most 256 KB',
          },
          filename: { type: 'string', description: 'File name of content_text (e.g. vendor.sdf), for its format' },
          format: FORMAT_SCHEMA,
          collection_id: { type: 'integer', description: 'Target collection of the samples' },
          column_mapping: {
            type: 'object', additionalProperties: { type: %w[string null] },
            description: "Source header (CSV/XLSX column or SDF data tag) => sample field, or 'ignore'. Overrides " \
                         "the suggested mapping for the headers given. Fields: #{ColumnMapping::FIELDS.join(', ')}"
          },
          decouple_missing_structures: {
            type: 'boolean', default: false,
            description: 'Rows with no structure at all (no molfile, SMILES or CAS) become samples without a ' \
                         'structure instead of errors'
          },
        }.freeze
        LISTED_DUPLICATES = 5

        # One checked row: what the tool reports, and what create_samples needs to create it.
        Row = Struct.new(:report, :attributes, :structure, :inchikey, keyword_init: true)

        private

        # @return [Array(SourceFile, TableReader::Table, ColumnMapping)]
        def load_table(arguments)
          source = source_file(arguments)
          table = TableReader.read(source)
          [source, table, ColumnMapping.new(table.columns, arguments['column_mapping'], format: source.format)]
        end

        def source_file(arguments)
          upload_id = string_at(arguments, 'upload_id')
          text = string_at(arguments, 'content_text', strip: false)
          format = format_at(arguments)
          raise_if_invalid!
          raise ToolError, 'Give upload_id or content_text, not both' if upload_id && text
          return inline_source(text, string_at(arguments, 'filename'), format) if text

          upload_source(upload_id, format)
        end

        def format_at(arguments)
          format = arguments['format'] || 'auto'
          return format if FORMAT_SCHEMA[:enum].include?(format)

          invalid('format', "must be one of: #{FORMAT_SCHEMA[:enum].join(', ')}")
        end

        def upload_source(upload_id, format)
          raise ToolError, 'Give upload_id (from request_upload) or content_text' unless upload_id

          upload = Files::StagedUpload.find(user: user, api_token_id: permissions.api_token&.id, upload_id: upload_id)
          raise ToolError, "#{upload_id} has no uploaded file: upload it to the upload_url first" unless upload

          SourceFile.new(filename: upload.filename, bytes: upload.read_file, format: format)
        end

        def inline_source(text, filename, format)
          raise ToolError, 'An XLSX file has to come as upload_id, not as content_text' if format == 'xlsx'
          raise ToolError, 'content_text must be at most 256 KB; upload larger files' if
            text.bytesize > Files::FileTool::MAX_INLINE_BYTES

          SourceFile.new(filename: filename || 'import.txt', bytes: text, format: format)
        end

        # @return [Array<Row>]
        def check_rows(records, mapping, collection, decouple)
          @resolver = StructureResolver.new
          @decouple = decouple
          rows = records.map { |record| check_row(record, mapping) }
          mark_repeats(rows)
          mark_duplicates(rows, collection)
          rows.each { |row| row.report[:ready] = row.report[:errors].empty? }
        end

        def check_row(record, mapping)
          cells = mapped_cells(record, mapping)
          values = RowValues.new(cells)
          report = { row: record.row, fields: values.fields, errors: values.errors.dup, warnings: values.warnings.dup }
          name_row(report, record)
          structure = check_structure(report, record, cells, values.cas)
          Row.new(report: report, attributes: row_attributes(values, report), structure: structure,
                  inchikey: structure&.inchikey)
        end

        def mapped_cells(record, mapping)
          mapping.mapping.each_with_object({}) do |(column, field), cells|
            value = record.cells[column]
            cells[field] = field == 'molfile' ? value : value.strip if value
          end
        end

        # An SDF record without a name tag is named by its molfile title, when that reads like a name.
        def name_row(report, record)
          fields = report[:fields]
          fields['name'] ||= record.title if record.title.to_s.match?(/[[:alpha:]]/)
          report[:warnings] << 'no name' unless fields['name']
        end

        def row_attributes(values, report)
          attributes, problems = validated_attributes(values.sample_entry.merge('name' => report[:fields]['name']))
          report[:errors].concat(problems)
          attributes['xref'] = { 'cas' => values.cas } if values.cas
          attributes
        end

        def check_structure(report, record, cells, cas)
          molfile = record.molfile || cells['molfile']
          molfile = nil unless molfile && StructureResolver.atoms?(molfile)
          result = @resolver.resolve(molfile: molfile && molfile_ctab(molfile), smiles: cells['smiles'], cas: cas)
          report[:structure] = structure_report(result)
          structure_notes(report, result)
          result.structure
        end

        def molfile_ctab(molfile)
          return molfile if Chemotion::MolfilePolymerSupport.has_polymer_content?(molfile)

          Chemotion::MolfilePolymerSupport.keep_only_ctab(molfile)
        end

        def structure_report(result)
          structure = result.structure
          return { status: 'none' } if structure.nil? && result.problems.empty?
          return { status: 'failed', problem: result.problems.join('; ') } unless structure

          { status: 'resolved', source: result.source, formula: structure.formula, inchikey: structure.inchikey,
            smiles: structure.canonical_smiles, molecular_weight: structure.molecular_weight,
            molecule_in_eln: structure.existing_molecule.present? }
        end

        def structure_notes(report, result)
          problems = result.problems.join('; ')
          if result.structure
            report[:warnings] << "structure taken from the #{result.source}; #{problems}" if problems.present?
            if result.source == 'cas'
              report[:warnings] << "structure looked up online from CAS #{report[:fields]['cas']} " \
                                   "(#{result.cas_smiles}): please check"
            end
          elsif problems.present?
            report[:errors] << "structure: #{problems}"
          elsif @decouple
            report[:warnings] << 'no structure: will be created without one'
          else
            report[:errors] << 'no structure: map a smiles, molfile or cas column (or set decouple_missing_structures)'
          end
        end

        # Checked as create_samples checks an entry; its problems become the row's errors.
        def validated_attributes(entry)
          outer = @errors
          @errors = []
          [sample_attributes(entry, nil, amount_kinds: %w[target real]), @errors]
        ensure
          @errors = outer
        end

        def mark_duplicates(rows, collection)
          readable = sample_collection_ids
          target = readable.include?(collection.id) ? [collection.id] : []
          found = Duplicates.new(target_ids: target, elsewhere_ids: readable).find(rows.map(&:inchikey))
          rows.each do |row|
            row.report[:duplicates] = duplicates_report(found[row.inchikey]) if found[row.inchikey]
          end
        end

        def mark_repeats(rows)
          first_row = {}
          rows.select(&:inchikey).each do |row|
            earlier = first_row[row.inchikey] ||= row.report[:row]
            row.report[:warnings] << "same structure as row #{earlier}" if earlier != row.report[:row]
          end
        end

        def duplicates_report(found)
          found.each_with_object({}) do |(scope, samples), report|
            next if samples.empty?

            report[scope] = samples.first(LISTED_DUPLICATES)
            report[:"#{scope}_count"] = samples.size if samples.size > LISTED_DUPLICATES
          end
        end

        # Collections whose samples the user reads at full detail, within the token's restrictions.
        # Cf. Read::ReadTool#full_detail_collection_ids.
        def sample_collection_ids
          shared = CollectionShare.shared_with(user).group(:collection_id)
                                  .having('MAX(sample_detail_level) >= ?', FULL_DETAIL).select(:collection_id)
          permissions.readable_collection_ids(
            Collection.where(user_id: user.id).or(Collection.where(id: shared)).pluck(:id),
          )
        end

        def summary(rows)
          reports = rows.map(&:report)
          {
            rows: reports.size, ready: reports.count { |r| r[:ready] },
            with_errors: reports.count { |r| r[:errors].any? }, with_warnings: reports.count { |r| r[:warnings].any? },
            duplicates_in_collection: reports.count { |r| r.dig(:duplicates, :in_collection) },
            duplicates_elsewhere: reports.count { |r| r.dig(:duplicates, :elsewhere) }
          }
        end
      end
    end
  end
end
