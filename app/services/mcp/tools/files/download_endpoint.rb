# frozen_string_literal: true

module Mcp
  module Tools
    module Files
      # GET /api/v1/mcp/files/<signed token>: the file of the attachment the URL was issued for, as long as the
      # token may still read it (cf. GetFile#find_readable_attachment!). Always served as a download.
      class DownloadEndpoint < TransferEndpoint
        CHUNK_BYTES = 64.kilobytes

        # Streams the stored file without loading it into memory.
        class FileBody
          def initialize(uploaded_file)
            @uploaded_file = uploaded_file
          end

          def each
            @uploaded_file.open do |io|
              while (chunk = io.read(CHUNK_BYTES))
                yield chunk
              end
            end
          end
        end

        private

        def renew_hint
          'Call get_file again for a new download URL.'
        end

        def handle
          authorize!(:download, GetFile, write: false)
          attachment = readable_attachment
          file = attachment.attachment
          raise Refused.new(404, 'The file of this attachment is missing') unless file&.exists?

          [200, headers(attachment, file), FileBody.new(file)]
        end

        def readable_attachment
          GetFile.new(user: user, permissions: permissions).find_readable_attachment!(payload['attachment_id'])
        rescue ToolError => e
          raise Refused.new(404, e.message)
        end

        # Never rendered by a browser on the ELN's origin: attachment disposition, no sniffing, sandboxed.
        def headers(attachment, file)
          {
            'Content-Type' => 'application/octet-stream',
            'Content-Length' => file.size.to_s,
            'Content-Disposition' => ActionDispatch::Http::ContentDisposition.format(disposition: 'attachment',
                                                                                     filename: attachment.filename),
            'X-Content-Type-Options' => 'nosniff',
            'Content-Security-Policy' => "sandbox; default-src 'none'",
            'Cache-Control' => 'private, no-cache, no-store',
          }
        end
      end
    end
  end
end
