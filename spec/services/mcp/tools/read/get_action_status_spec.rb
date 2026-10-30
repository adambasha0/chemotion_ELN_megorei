# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Read::GetActionStatus do
  include_context 'with mcp read tools'

  def action(**attributes)
    AgentAction.create!({ user: user, tool_name: 'create_sample', write: true, status: 'succeeded' }.merge(attributes))
  end

  it 'returns the outcome of a succeeded action' do
    created = { 'type' => 'Sample', 'id' => 7, 'action' => 'created' }
    record = action(result_summary: { 'id' => 7 }, record_changes: [created], approved_at: Time.current)
    expect(tool_data('get_action_status', 'action_id' => record.id)).to include(
      action_id: record.id, tool_name: 'create_sample', status: 'succeeded', review_state: 'unreviewed',
      result: { id: 7 }, changes: [{ type: 'Sample', id: 7, action: 'created' }], approved_at: be_present
    )
  end

  it 'returns no result for a read, since it may name records the agent can no longer read' do
    record = action(tool_name: 'list_collections', write: false, result_summary: { 'own' => [{ 'label' => 'B' }] })
    data = tool_data('get_action_status', 'action_id' => record.id)
    expect(data.slice(:status, :result, :changes)).to eq(status: 'succeeded')
  end

  it 'hides the calls of the log tools, like search_agent_activity does' do
    record = action(tool_name: 'search_agent_activity', write: false, result_summary: { 'hits' => [] })
    expect(tool_error('get_action_status', 'action_id' => record.id)).to eq "Action #{record.id} not found"
  end

  it 'reports a pending proposal without a result' do
    record = action(status: 'pending', expires_at: 1.day.from_now, result_summary: { 'id' => 7 })
    data = tool_data('get_action_status', 'action_id' => record.id)
    expect(data.slice(:status, :result, :changes)).to eq(status: 'pending')
  end

  it 'reports the reason of a rejection' do
    record = action(status: 'rejected', rejection_reason: 'Wrong sample', review_state: 'accepted')
    expect(tool_data('get_action_status', 'action_id' => record.id))
      .to include(status: 'rejected', rejection_reason: 'Wrong sample')
  end

  it 'expires a stale proposal' do
    record = action(status: 'pending', expires_at: 1.minute.ago)
    expect(tool_data('get_action_status', 'action_id' => record.id)).to include(status: 'expired')
  end

  it "hides another user's action" do
    record = action(user: other_user)
    expect(tool_error('get_action_status', 'action_id' => record.id)).to eq "Action #{record.id} not found"
  end

  describe 'with an agent token' do
    let(:config) { { access: 'read', collections: { mode: 'all' } } }
    let(:token) { user.api_tokens.create!(name: 'agent', agent_permissions: config) }
    let(:other_token) { user.api_tokens.create!(name: 'other agent', agent_permissions: config) }
    let(:agent) { Mcp::Server.new(user: user, api_token: token) }

    it 'returns an action of the same token' do
      record = action(api_token: token)
      expect(tool_data('get_action_status', { 'action_id' => record.id }, as: agent)).to include(action_id: record.id)
    end

    it 'hides the actions of other tokens and of the browser session' do
      [action(api_token: other_token), action].each do |record|
        expect(tool_error('get_action_status', { 'action_id' => record.id }, as: agent))
          .to eq "Action #{record.id} not found"
      end
    end
  end
end
