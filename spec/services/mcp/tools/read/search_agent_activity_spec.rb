# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Read::SearchAgentActivity do
  include_context 'with mcp read tools'

  let(:sample) { create(:sample, name: 'Aspirin', short_label: 'S-1', creator: user, collections: [own_collection]) }

  def action(**attributes)
    AgentAction.create!({ user: user, tool_name: 'get_sample', status: 'succeeded' }.merge(attributes))
  end

  def update(record, **attributes)
    action(tool_name: 'update_sample', write: true, arguments: { 'id' => record.id },
           record_changes: [{ 'type' => 'Sample', 'id' => record.id, 'action' => 'updated' }], **attributes)
  end

  def search(arguments = {}, as: server)
    tool_data('search_agent_activity', arguments, as: as)
  end

  it 'finds calls by the words of their arguments, newest first, and shows where they matched' do
    older = action(arguments: { 'query' => 'Benzaldéhyde in flask B' })
    newer = action(tool_name: 'search_text', arguments: { 'query' => 'benzaldehyde' })
    action(arguments: { 'query' => 'toluene' })
    result = search('query' => 'BENZALDEHYDE')
    expect(result[:hits])
      .to match [include(action_id: newer.id, tool_name: 'search_text'), include(action_id: older.id)]
    expect(result[:hits].last[:match]).to eq(field: 'arguments', snippet: '[[Benzaldéhyde]] in flask B')
  end

  it 'pages with before_id' do
    first, second = Array.new(2) { action }
    page = search('limit' => 1)
    expect([page[:hits].pluck(:action_id), page[:next_before_id]]).to eq [[second.id], second.id]
    expect(search('before_id' => page[:next_before_id])[:hits].pluck(:action_id)).to eq [first.id]
  end

  it 'leaves out running calls and calls that read the log, its own included' do
    kept = action
    action(status: 'running')
    action(tool_name: 'get_action_status')
    search
    expect(search[:hits].pluck(:action_id)).to eq [kept.id]
  end

  it 'gives a write its changes, labelled and linked, and a review url' do
    write = update(sample)
    action(tool_name: 'update_sample', write: true)
    change = include(type: 'sample', id: sample.id, action: 'updated', label: 'S-1',
                     url: end_with("/sample/#{sample.id}"))
    expect(search('element_type' => 'sample', 'element_id' => sample.id)[:hits]).to contain_exactly(
      include(action_id: write.id, changes_total: 1, review_url: end_with("agent_action=#{write.id}"),
              changes: [change]),
    )
  end

  it 'shortens long errors' do
    action(status: 'failed', error: 'x' * 400)
    expect(search[:hits].first[:error].length).to eq 300
  end

  it 'rejects a malformed date and an element without id' do
    expect([tool_error('search_agent_activity', 'from' => 'soon'),
            tool_error('search_agent_activity', 'element_type' => 'sample')])
      .to eq ['from must be an ISO 8601 date or time', 'Missing required argument: element_id']
  end

  describe 'with an agent token' do
    let(:config) do
      { access: 'write', collections: { mode: 'selected', items: [{ id: own_collection.id, access: 'write' }] } }
    end
    let(:token) { user.api_tokens.create!(name: 'agent', agent_permissions: config) }
    let(:agent) { Mcp::Server.new(user: user, api_token: token) }

    it 'sees only the calls made with the token' do
      own = action(api_token: token)
      action(api_token: user.api_tokens.create!(name: 'other', agent_permissions: config))
      action
      expect(search({}, as: agent)[:hits].pluck(:action_id)).to eq [own.id]
    end

    it 'does not label a created record that is gone' do
      gone = create(:sample, short_label: 'S-2', creator: user, collections: [own_collection])
      action(api_token: token, tool_name: 'create_samples', write: true,
             record_changes: [{ 'type' => 'Sample', 'id' => gone.id, 'action' => 'created' }])
      gone.destroy
      expect(search({}, as: agent)[:hits].first[:changes]).to eq [{ type: 'sample', id: gone.id, action: 'created' }]
    end
  end
end
