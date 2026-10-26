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
end
