# frozen_string_literal: true

module Mcp
  module Tools
    module Files
      # Adds an analysis, with one dataset holding its files, to a sample, reaction or research plan, as the analyses
      # tab does on save (cf. analyses/utils.js addNewAnalyses and Usecases::Containers::UpdateDatamodel).
      class CreateAnalysis < FileTool
        STATUSES = %w[Confirmed Unconfirmed].freeze

        tool 'create_analysis',
             description: <<~TEXT.squish,
               Add an analysis (e.g. a 1H NMR, MS or IR measurement) to a sample (default), reaction or research
               plan, with kind, status, description, free text content (e.g. the peak list "1H NMR (400 MHz, CDCl3)
               d 7.26 ..."), instrument, and files in one new dataset. kind is the ELN's CHMO analysis kind: pass it
               as the ELN shows it ("1H NMR", "13C NMR", "MS", "IR", "EA", "GCMS", "HPLC", "TLC") or as a CHMO id;
               an unknown kind is refused with suggestions. Files: for each file call request_upload, upload the
               bytes to the returned upload_url with HTTP (curl), then pass the upload_ids in attachments. If you
               cannot make HTTP requests, pass small text files (CSV, JCAMP-DX, at most 256 KB each) in
               inline_files instead. Raw data such as JCAMP-DX is processed by the ELN as if a user had added it.
               All or nothing: on any invalid input nothing is written and every problem is listed. Use
               attach_files to add files to an existing analysis, and get_analyses to read analyses back.
             TEXT
             input_schema: {
               properties: {
                 element_type: { type: 'string', enum: ELEMENT_MODELS.keys, default: 'sample' },
                 id: { type: 'integer', description: 'Sample, reaction or research plan id' },
                 kind: { type: 'string', description: 'Analysis kind, e.g. "1H NMR", "MS" or "CHMO:0000593"' },
                 name: { type: 'string', description: 'Analysis name; defaults to the kind, e.g. "1H NMR"' },
                 status: { type: 'string', enum: STATUSES },
                 description: { type: 'string', description: 'Short description of the analysis' },
                 content: { type: 'string', description: 'Free text content, e.g. the NMR peak list, as plain text' },
                 instrument: { type: 'string', description: 'Instrument, e.g. "Bruker Avance 400"' },
                 dataset_name: { type: 'string', description: 'Name of the dataset holding the files' },
               }.merge(FILE_FIELDS),
               required: %w[id],
             },
             read_only: false

        def call(arguments)
          check_arguments(arguments)
          type = element_type_at(arguments)
          id = id_at(arguments, 'id', required: true)
          fields = parse_fields(arguments)
          files = parse_files(arguments)
          raise_if_invalid!

          element = find_updatable!(ELEMENT_MODELS.fetch(type), id)
          with_attachments(files) do |attachments|
            ActiveRecord::Base.transaction { create!(element, fields, attachments) }
          end
        end

        private

        def parse_fields(arguments)
          fields = %w[name description content instrument dataset_name].index_with { |key| string_at(arguments, key) }
          fields['kind'] = parse_kind(string_at(arguments, 'kind'))
          fields['status'] = parse_status(arguments['status'])
          fields
        end

        def parse_kind(kind)
          return if kind.blank?

          ChmoKinds.resolve!(kind)
        rescue ToolError => e
          invalid('kind', e.message)
        end

        def parse_status(status)
          return if status.nil?

          STATUSES.find { |option| option.casecmp?(status.to_s.strip) } ||
            invalid('status', "must be one of: #{STATUSES.join(', ')}")
        end

        def create!(element, fields, attachments)
          analysis = create_analysis!(analyses_container!(element), fields)
          entry = analysis_entry(analysis, fields)
          if attachments.any?
            dataset = new_dataset!(analysis, fields['dataset_name'] || analysis.name)
            files = attach_to_dataset!(dataset, element, attachments)
            entry[:dataset] = { id: dataset.id, name: dataset.name,
                                attachments: files.map { |file| attachment_entry(file) } }
          end
          refresh_analyses_tag(element)
          { element: element_entry(element), analysis: entry }
        end

        def analyses_container!(element)
          root = element.container
          raise ToolError, "#{element.class.model_name.human} #{element.id} has no analyses section" if root.nil?

          root.children.find_by(container_type: 'analyses') ||
            changed!(root.children.create!(container_type: 'analyses', name: 'new', description: ''), :created)
        end

        # The UI keeps analyses ordered by extended_metadata index; a new one goes last.
        def create_analysis!(analyses, fields)
          analysis = analyses.children.create!(
            container_type: 'analysis', name: fields['name'] || default_name(fields['kind']),
            description: fields['description'].to_s, extended_metadata: metadata(analyses, fields)
          )
          changed!(analysis, :created)
        end

        def default_name(kind)
          kind ? ChmoKinds.label(kind) : 'new'
        end

        def metadata(analyses, fields)
          {
            'kind' => fields['kind'], 'status' => fields['status'], 'instrument' => fields['instrument'],
            'content' => quill_delta(fields['content'].to_s).to_json, 'report' => 'true',
            'index' => next_index(analyses).to_s
          }.compact
        end

        def next_index(analyses)
          siblings = analyses.children.where(container_type: 'analysis').to_a
          indexes = siblings.filter_map do |sibling|
            Integer(sibling.extended_metadata.to_h['index'].to_s, exception: false)
          end
          indexes.any? ? [indexes.max + 1, siblings.size].max : siblings.size
        end

        def analysis_entry(analysis, fields)
          {
            id: analysis.id, name: analysis.name, kind: fields['kind'] && ChmoKinds.label(fields['kind']),
            kind_id: fields['kind']&.split(' | ')&.first, status: fields['status'], instrument: fields['instrument'],
            description: analysis.description.presence, content: fields['content']
          }.compact
        end
      end
    end
  end
end
