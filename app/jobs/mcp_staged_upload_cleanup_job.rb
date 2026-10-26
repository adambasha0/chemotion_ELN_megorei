# frozen_string_literal: true

# Deletes files agents uploaded for analyses (Mcp::Tools::Files::StagedUpload) that no tool linked within 8 days,
# rows and stored files.
class McpStagedUploadCleanupJob < ApplicationJob
  # @return [Integer] the number of deleted uploads
  def perform
    Mcp::Tools::Files::StagedUpload.expired.find_each.count(&:really_destroy!)
  end
end
