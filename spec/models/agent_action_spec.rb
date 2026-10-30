# frozen_string_literal: true

require 'rails_helper'

RSpec.describe AgentAction do
  let(:user) { create(:person) }

  def action(**attributes)
    described_class.create!({ user: user, tool_name: 'list_samples', status: 'succeeded' }.merge(attributes))
  end

  it 'rejects an unknown status' do
    expect(described_class.new(user: user, tool_name: 'x', status: 'done')).not_to be_valid
  end

  it 'rejects an unknown review state' do
    expect(described_class.new(user: user, tool_name: 'x', review_state: 'seen')).not_to be_valid
  end

  it 'scopes writes' do
    write = action(write: true)
    action
    expect(described_class.writes).to eq [write]
  end

  it 'scopes unreviewed actions' do
    unreviewed = action
    action(review_state: 'accepted')
    expect(described_class.unreviewed).to eq [unreviewed]
  end

  it 'scopes the actions of a user' do
    own = action
    action(user: create(:person))
    expect(described_class.for_user(user)).to eq [own]
  end

  it 'stays when its session goes' do
    record = action(agent_session: AgentSession.create!(user: user))
    record.agent_session.destroy!
    expect(record.reload.agent_session_id).to be_nil
  end

  it 'belongs to the actions of its user' do
    record = action
    expect(user.agent_actions).to eq [record]
  end

  describe 'a proposal' do
    it 'is pending until it expires' do
      expect(action(status: 'pending', expires_at: 1.minute.from_now))
        .to have_attributes(proposal?: true, expired?: false)
    end

    it 'counts as expired once past expires_at' do
      expect(action(status: 'pending', expires_at: 1.minute.ago)).to be_expired
    end

    it 'is marked expired by expire_stale!' do
      stale = action(status: 'pending', expires_at: 1.minute.ago)
      fresh = action(status: 'pending', expires_at: 1.minute.from_now)
      described_class.expire_stale!
      expect([stale.reload.status, fresh.reload.status]).to eq %w[expired pending]
    end
  end

  describe 'searchable_text' do
    it 'holds the folded tool, client, arguments and error' do
      session = AgentSession.create!(user: user, client_name: 'Claude Code')
      record = action(agent_session: session, arguments: { 'name' => 'Benzaldéhyde B' }, error: 'Not Found')
      expect(record.searchable_text).to eq 'list_samples claude code benzaldehyde b not found'
    end

    it 'follows a later rejection' do
      record = action(write: true, status: 'pending')
      record.update!(status: 'rejected', rejection_reason: 'Wrong flask')
      expect(record.searchable_text).to end_with 'wrong flask'
    end

    it 'stays when only the review changes' do
      record = action
      record.update_column(:searchable_text, 'kept') # rubocop:disable Rails/SkipsModelValidations
      record.update!(review_state: 'accepted')
      expect(record.reload.searchable_text).to eq 'kept'
    end
  end
end
