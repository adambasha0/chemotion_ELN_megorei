# frozen_string_literal: true

module Mcp
  module Tools
    module Files
      # A file an agent brought in that is not part of the ELN yet: an Attachment without attachable (so no view
      # lists it), created by the user and bound to the agent token through its key, until create_analysis or
      # attach_files links it to a dataset. Its identifier is the upload_id the agent passes on.
      module StagedUpload
        KEY_PREFIX = 'mcp-upload'
        DEFAULT_MAX_BYTES = 50.megabytes
        # Outlives a proposal (7 days), which links the file only when the user approves it.
        LIFETIME = 8.days
        UPLOAD_ID = /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/.freeze

        class << self
          # MCP_UPLOAD_MAX_BYTES (default 50 MB), never more than the ELN's own attachment limit.
          def max_bytes
            configured = Integer(ENV.fetch('MCP_UPLOAD_MAX_BYTES', ''), exception: false)
            limit = configured&.positive? ? configured : DEFAULT_MAX_BYTES
            [limit, AttachmentUploader::MAX_SIZE].min
          end

          # Stores the file at +path+ as the ELN stores any upload (cf. Usecases::Attachments::UploadChunkComplete).
          # @param api_token_id [Integer, nil] nil for a browser session or JWT
          # @param options [Hash] upload_id (default: a new one) and content_type (default: from the file name)
          # @return [Attachment]
          def create!(user:, api_token_id:, filename:, path:, **options)
            Attachment.create!(
              identifier: options[:upload_id] || SecureRandom.uuid,
              key: "#{key_scope(api_token_id)}#{SecureRandom.hex(16)}",
              filename: filename, file_path: path.to_s, created_by: user.id, created_for: user.id,
              content_type: options[:content_type].presence || MIME::Types.type_for(filename).first.to_s
            )
          end

          # Inline text an agent passed in a tool call, staged like an upload.
          def create_from_text!(user:, api_token_id:, filename:, text:)
            Tempfile.create(['mcp-inline', File.extname(filename)], binmode: true) do |file|
              file.write(text)
              file.flush
              create!(user: user, api_token_id: api_token_id, filename: filename, path: file.path)
            end
          end

          # @return [Attachment, nil] the user's unlinked upload made with this token
          def find(user:, api_token_id:, upload_id:)
            return unless UPLOAD_ID.match?(upload_id.to_s)

            staged.where(created_by: user.id, identifier: upload_id.downcase)
                  .where('key LIKE ?', "#{key_scope(api_token_id)}%").first
          end

          # Whether an upload_id was ever used, also by a file linked or deleted since.
          def used?(upload_id)
            Attachment.with_deleted.exists?(identifier: upload_id)
          end

          def staged
            Attachment.where(attachable_id: nil, attachable_type: nil).where('key LIKE ?', "#{KEY_PREFIX}/%")
          end

          def expired
            staged.where(created_at: ...LIFETIME.ago)
          end

          # The file name as the ELN's uploads store it, or nil when nothing usable is left.
          def sanitized_filename(filename)
            name = ActiveStorage::Filename.new(filename.to_s.strip).sanitized
            name if name.present? && name.length <= 255 && !name.start_with?('.')
          end

          private

          def key_scope(api_token_id)
            "#{KEY_PREFIX}/#{api_token_id.to_i}/"
          end
        end
      end
    end
  end
end
