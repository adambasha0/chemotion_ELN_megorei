# frozen_string_literal: true

require 'rails_helper'

RSpec.describe AgentActionRetentionJob do
  let(:user) { create(:person) }
  let!(:old_read) { action(created_at: 40.days.ago) }
  let!(:recent_read) { action(created_at: 10.days.ago) }
  let!(:old_write) { action(created_at: 40.days.ago, write: true) }

  def action(**attributes)
    AgentAction.create!({ user: user, tool_name: 'list_elements', status: 'succeeded' }.merge(attributes))
  end

  def with_retention(days)
    previous = ENV.fetch('MCP_READ_LOG_RETENTION_DAYS', nil)
    ENV['MCP_READ_LOG_RETENTION_DAYS'] = days
    yield
  ensure
    ENV['MCP_READ_LOG_RETENTION_DAYS'] = previous
  end

  it 'deletes read-only actions older than the retention period' do
    with_retention('30') { described_class.perform_now }
    expect(AgentAction.where(id: [old_read, recent_read, old_write].map(&:id)))
      .to contain_exactly(recent_read, old_write)
  end

  it 'keeps a read-only action that recorded changes' do
    entry = { 'type' => 'Sample', 'id' => 1, 'action' => 'updated' }
    changed = action(created_at: 40.days.ago, record_changes: [entry])
    with_retention('30') { described_class.perform_now }
    expect(AgentAction.exists?(changed.id)).to be true
  end

  it 'deletes in batches' do
    stub_const("#{described_class}::BATCH_SIZE", 1)
    action(created_at: 50.days.ago)
    expect(with_retention('30') { described_class.perform_now }).to eq 2
  end

  it 'keeps everything without a retention period' do
    with_retention(nil) { described_class.perform_now }
    expect(AgentAction.exists?(old_read.id)).to be true
  end

  it 'is enabled only with a positive number of days' do
    expect(%w[0 30].map { |days| with_retention(days) { described_class.enabled? } }).to eq [false, true]
  end
end
