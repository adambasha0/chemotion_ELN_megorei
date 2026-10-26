# frozen_string_literal: true

module Mcp
  module Tools
    module Files
      # PUT or POST /api/v1/mcp/uploads/<signed token>: the raw file as request body, or multipart field "file".
      # Stores it as a staged upload (cf. StagedUpload) under the upload_id the URL was issued for, once.
      class UploadEndpoint < TransferEndpoint
        CHUNK_BYTES = 1.megabyte

        private

        def renew_hint
          'Call request_upload again for a new upload URL.'
        end

        def handle
          authorize!(:upload, RequestUpload, write: true)
          upload_id = payload['upload_id']
          raise Refused.new(409, "This upload URL was already used. #{renew_hint}") if StagedUpload.used?(upload_id)

          with_body_file { |path, size| json(201, store!(upload_id, path, size)) }
        end

        def store!(upload_id, path, size)
          attachment = Logidze.with_responsible(user.id) do
            StagedUpload.create!(user: user, api_token_id: api_token&.id, filename: payload['filename'], path: path,
                                 upload_id: upload_id, content_type: payload['content_type'])
          end
          {
            upload_id: upload_id, filename: attachment.filename, size: size, checksum: attachment.checksum,
            content_type: attachment.content_type,
            next_step: 'Pass upload_id in attachments of create_analysis or attach_files.'
          }
        rescue ActiveRecord::RecordNotUnique
          raise Refused.new(409, "This upload URL was already used. #{renew_hint}")
        rescue ActiveRecord::RecordInvalid, RuntimeError => e
          raise Refused.new(422, "The ELN did not accept the file: #{e.message.squish}")
        end

        # Yields the path of the received file and its size; the body is copied in chunks and refused past the limit.
        def with_body_file
          upload = multipart_file
          return yield(upload[:tempfile].path, check_size!(upload[:tempfile].size)) if upload

          check_size!(@request.content_length.to_i) if @request.content_length
          Tempfile.create(['mcp-upload', File.extname(payload['filename'].to_s)], binmode: true) do |file|
            size = copy_body(file)
            raise Refused.new(400, 'The request body is empty: send the file bytes as the body') if size.zero?

            file.flush
            yield file.path, size
          end
        end

        def multipart_file
          return unless @request.media_type == 'multipart/form-data'

          file = @request.POST['file']
          return file if file.is_a?(Hash) && file[:tempfile]

          raise Refused.new(400, 'Send the file in the multipart field "file"')
        rescue EOFError, Rack::Multipart::MultipartPartLimitError => e
          raise Refused.new(400, "Unreadable multipart body: #{e.message}")
        end

        def copy_body(file)
          input = @request.body
          size = 0
          while (chunk = input.read(CHUNK_BYTES))
            size = check_size!(size + chunk.bytesize)
            file.write(chunk)
          end
          size
        end

        def check_size!(size)
          return size if size <= StagedUpload.max_bytes

          raise Refused.new(413, "The file is larger than the upload limit of #{StagedUpload.max_bytes} bytes")
        end
      end
    end
  end
end
