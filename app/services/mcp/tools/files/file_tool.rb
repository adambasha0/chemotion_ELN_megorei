# frozen_string_literal: true

module Mcp
  module Tools
    module Files
      # Base of the tools that put files into analyses. Files come as upload ids (request_upload, then an HTTP upload)
      # or as inline text; either way they end up as Attachments of a dataset container, linked the way the ELN's
      # element save links uploaded files (cf. Usecases::Containers::UpdateDatamodel#create_or_update_attachments).
      class FileTool < Write::WriteTool
        MAX_FILES = 20
        MAX_INLINE_BYTES = 256.kilobytes
        ELEMENT_MODELS = { 'sample' => Sample, 'reaction' => Reaction, 'research_plan' => ResearchPlan }.freeze

        FILE_FIELDS = {
          attachments: {
            type: 'array', maxItems: MAX_FILES, items: { type: 'string' },
            description: 'upload_id values from request_upload, each after its file was uploaded to the upload_url'
          },
          inline_files: {
            type: 'array', maxItems: MAX_FILES,
            items: {
              type: 'object',
              properties: {
                filename: { type: 'string', description: 'File name with extension, e.g. spectrum.jdx or data.csv' },
                content_text: { type: 'string', description: 'The whole file as UTF-8 text, at most 256 KB' },
              },
              required: %w[filename content_text],
              additionalProperties: false,
            },
            description: 'Small text files (CSV, JCAMP-DX, peak lists) given inline, for clients that cannot make ' \
                         'HTTP requests; use attachments for anything binary or larger'
          },
        }.freeze

        private

        def api_token_id
          permissions.api_token&.id
        end

        # @return [Array<Hash>] { upload: Attachment } or { filename:, text: } per file, in the order given
        def parse_files(arguments, required: false)
          files = parse_uploads(arguments) + parse_inline_files(arguments)
          invalid('attachments', "at most #{MAX_FILES} files per call") if files.size > MAX_FILES
          invalid('attachments', 'give at least one upload_id or inline file') if required && files.empty?
          files
        end

        def parse_uploads(arguments)
          ids = arguments['attachments']
          return [] if ids.nil?
          return invalid('attachments', 'must be an array of upload_id strings') || [] unless ids.is_a?(Array)

          ids.each_with_index.filter_map do |upload_id, index|
            path = "attachments[#{index}]"
            next invalid(path, 'is listed twice') if ids.index(upload_id) != index

            upload = StagedUpload.find(user: user, api_token_id: api_token_id, upload_id: upload_id)
            upload ? { upload: upload } : invalid(path, missing_upload_message(upload_id))
          end
        end

        def missing_upload_message(upload_id)
          return 'is not an upload_id from request_upload' unless StagedUpload::UPLOAD_ID.match?(upload_id.to_s)

          "#{upload_id} has no uploaded file: upload it to the upload_url first (the URL works once), or it was " \
            'already attached, or it was requested with another agent token'
        end

        def parse_inline_files(arguments)
          files = arguments['inline_files']
          return [] if files.nil?
          return invalid('inline_files', 'must be an array of objects') || [] unless files.is_a?(Array)

          files.each_with_index.filter_map do |raw, index|
            path = "inline_files[#{index}]"
            next invalid(path, 'must be an object') unless raw.is_a?(Hash)

            check_keys(raw, %w[filename content_text], path)
            parse_inline_file(raw, path)
          end
        end

        def parse_inline_file(raw, path)
          name = string_at(raw, 'filename', path, required: true)
          text = string_at(raw, 'content_text', path, required: true, strip: false)
          filename = name && (StagedUpload.sanitized_filename(name) || invalid("#{path}.filename", 'is not usable'))
          return unless filename && text
          return invalid("#{path}.content_text", 'must be at most 256 KB') if text.bytesize > MAX_INLINE_BYTES
          return invalid("#{path}.content_text", 'must be UTF-8 text') unless utf8?(text)

          { filename: filename, text: text }
        end

        def utf8?(text)
          text.dup.force_encoding(Encoding::UTF_8).valid_encoding?
        end

        def element_type_at(arguments)
          type = arguments['element_type'] || 'sample'
          return type if ELEMENT_MODELS.key?(type)

          invalid('element_type', "must be one of: #{ELEMENT_MODELS.keys.join(', ')}")
        end

        # Inline files become staged uploads first, so both kinds are linked the same way. In a preview their stored
        # files are removed again, and so are they when the write fails: the rolled-back rows no longer point to them.
        def with_attachments(files)
          @inline_attachments = []
          committed = false
          result = yield(files.map { |file| file[:upload] || stage_inline!(file) })
          committed = !previewing?
          result
        ensure
          @inline_attachments.each { |attachment| discard_file(attachment) } unless committed
        end

        def stage_inline!(file)
          attachment = StagedUpload.create_from_text!(user: user, api_token_id: api_token_id,
                                                      filename: file[:filename], text: file[:text])
          @inline_attachments << attachment
          attachment
        end

        def discard_file(attachment)
          attachment.attachment_attacher.destroy
        rescue StandardError => e
          Rails.logger.warn("[MCP] could not remove the file of attachment #{attachment.id}: #{e.message}")
        end

        # Links the files to +dataset+ and reports them, and every file the ELN derived from them there (e.g. the
        # peak JCAMP and image its spectra processing writes), as created, so a revert removes them all.
        def attach_to_dataset!(dataset, element, attachments)
          before = Attachment.where_container(dataset.id).pluck(:id)
          links = attachments.filter_map do |attachment|
            link!(attachment, dataset)
            dataset.variation_link_for(attachment)
          end
          assign_variations!(element, links)
          attachments.each { |attachment| changed!(attachment, :created) }
          report_derived(dataset, before + attachments.map(&:id))
          Attachment.where_container(dataset.id).where.not(id: before).order(:id).to_a
        end

        def report_derived(dataset, known_ids)
          Attachment.where_container(dataset.id).where.not(id: known_ids).order(:id)
                    .each { |attachment| changed!(attachment, :created) }
        end

        # As the element save does; its callbacks run the ELN's spectra processing and file conversion. A preview
        # skips those callbacks, as they call outside services and write files.
        def link!(attachment, dataset)
          if previewing?
            attachment.update_columns(attachable_id: dataset.id, attachable_type: 'Container') # rubocop:disable Rails/SkipsModelValidations
          else
            attachment.update!(attachable_id: dataset.id, attachable_type: 'Container')
          end
        end

        # A file named like "<label>-v2.jdx" in a reaction's dataset is linked to that variation, as on save.
        def assign_variations!(element, links)
          return if links.empty? || !element.respond_to?(:assign_attachments_to_variations)

          _, records = with_side_effects([element.class.where(id: element.id)]) do
            element.assign_attachments_to_variations(links)
          end
          report_side_effects(records)
        end

        def new_dataset!(analysis, name)
          dataset = analysis.children.create!(
            container_type: 'dataset', name: name.presence || 'new', description: '',
            extended_metadata: { 'report' => 'true' }
          )
          changed!(dataset, :created)
        end

        # The sample list shows analysis counts from the element tag, which the element save refreshes.
        def refresh_analyses_tag(element)
          element.update_tag!(analyses_tag: true) if element.is_a?(Sample)
        end

        def element_entry(element)
          type = ELEMENT_MODELS.key(element.class)
          { type: type, id: element.id, short_label: element.try(:short_label), name: element.name }.compact
        end

        def attachment_entry(attachment)
          { id: attachment.id, filename: attachment.filename, content_type: attachment.content_type,
            size: attachment.filesize, state: attachment.aasm_state }.compact
        end
      end
    end
  end
end
