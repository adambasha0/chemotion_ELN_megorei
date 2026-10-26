# frozen_string_literal: true

# Deletes the read-only AI agent actions older than MCP_READ_LOG_RETENTION_DAYS (0 or unset keeps them). Write
# actions always stay: they back the History links and the revert.
class AgentActionRetentionJob < ApplicationJob
  BATCH_SIZE = 5000

  def self.retention_days
    ENV.fetch('MCP_READ_LOG_RETENTION_DAYS', '0').to_i
  end

  def self.enabled?
    retention_days.positive?
  end

  # @return [Integer] the number of deleted actions
  def perform
    return 0 unless self.class.enabled?

    expired = AgentAction.where(write: false, created_at: ...self.class.retention_days.days.ago)
                         .where("record_changes = '[]'::jsonb")
    expired.in_batches(of: BATCH_SIZE).sum(&:delete_all)
  end
end
