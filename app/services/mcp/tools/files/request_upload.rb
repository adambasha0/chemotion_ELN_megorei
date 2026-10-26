# frozen_string_literal: true

module Mcp
  module Tools
    module Files
      # Issues a one-time upload URL. The upload itself stays invisible in the ELN until create_analysis or
      # attach_files links it, which is the write the user reviews.
      class RequestUpload < FileTool
        PREVIEW_MESSAGE = 'No upload URL yet: this token needs the user to approve uploads. Once approved, ' \
                          'get_action_status returns upload_id and upload_url (valid for 15 minutes from then).'

        tool 'request_upload',
             description: <<~TEXT.squish,
               Step 1 of putting a file (NMR, MS or IR raw data, PDF, image...) into an analysis, or of importing
               a sample list (SDF, CSV, XLSX) with preview_import and import_samples. Returns an
               upload_id and a one-time upload_url valid for 15 minutes. Step 2: send the file bytes with HTTP PUT to
               upload_url as the raw request body (curl example in the result; no Authorization header needed, the
               URL is the credential), or as multipart form field "file" with POST. Step 3: pass the upload_id in
               attachments of create_analysis or attach_files, or as upload_id of preview_import and
               import_samples. Until then the file is not visible anywhere in the
               ELN; unused uploads are deleted after 8 days. Clients that cannot make HTTP requests can instead pass
               small text files (at most 256 KB) as inline_files to those tools. One call per file.
             TEXT
             input_schema: {
               properties: {
                 filename: { type: 'string', description: 'File name with extension, e.g. AB-12_1H.jdx' },
                 content_type: { type: 'string', description: 'MIME type, if known' },
                 byte_size: { type: 'integer', minimum: 1, description: 'File size in bytes, if known' },
               },
               required: %w[filename],
             },
             read_only: false

        def call(arguments)
          check_arguments(arguments)
          filename = parse_filename(arguments)
          content_type = string_at(arguments, 'content_type')
          check_size(arguments)
          raise_if_invalid!

          return { status: 'pending_approval', filename: filename, message: PREVIEW_MESSAGE } if previewing?

          issue(filename, content_type)
        end

        private

        def parse_filename(arguments)
          name = string_at(arguments, 'filename', required: true)
          name && (StagedUpload.sanitized_filename(name) || invalid('filename', 'is not a usable file name'))
        end

        def check_size(arguments)
          size = number_at(arguments, 'byte_size', range: 1..)
          return if size.nil? || size <= StagedUpload.max_bytes

          invalid('byte_size', "the file is larger than the upload limit of #{StagedUpload.max_bytes} bytes")
        end

        def issue(filename, content_type)
          upload_id = SecureRandom.uuid
          url, expires_at = SignedUrl.generate(:upload, {
            'user_id' => user.id, 'api_token_id' => api_token_id, 'upload_id' => upload_id,
            'filename' => filename, 'content_type' => content_type
          }.compact)
          {
            upload_id: upload_id, upload_url: url, method: 'PUT', max_bytes: StagedUpload.max_bytes,
            expires_at: expires_at.iso8601, filename: filename,
            curl: "curl -sS -X PUT -H 'Content-Type: application/octet-stream' " \
                  "--data-binary @#{Shellwords.escape(filename)} '#{url}'",
            next_step: 'Upload the file once, then pass upload_id in attachments of create_analysis or attach_files, ' \
                       'or to preview_import and import_samples.'
          }
        end
      end
    end
  end
end
