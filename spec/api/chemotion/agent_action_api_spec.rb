# frozen_string_literal: true

require 'rails_helper'

describe Chemotion::AgentActionAPI do
  include_context 'api request authorization context'

  let(:collection) { create(:collection, user: user) }
  let(:sample) { create(:sample, name: 'original', short_label: 'S-1', creator: user, collections: [collection]) }
  let(:session) { AgentSession.create!(user: user, client_name: 'Claude Code', client_version: '2.1') }
  let(:json) { JSON.parse(response.body) }

  let(:rename_tool) do
    Class.new(Mcp::Tool) do
      tool 'rename', description: 'Rename', read_only: false, input_schema: {}

      def call(arguments)
        changed!(Sample.find(arguments['id']).tap { |sample| sample.update!(name: arguments['name']) }, :updated)
        {}
      end
    end
  end

  def action(**attributes)
    AgentAction.create!({ user: user, tool_name: 'list_samples', status: 'succeeded' }.merge(attributes))
  end

  def rename(name, in_session: session)
    Mcp::Server.new(user: user, session: in_session)
               .handle('jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/call',
                       'params' => { 'name' => 'rename', 'arguments' => { 'id' => sample.id, 'name' => name } })
    AgentAction.order(:id).last
  end

  before do
    allow(Mcp::Tools).to receive(:find).with('rename').and_return(rename_tool)
  end

  describe 'GET /api/v1/agent_actions' do
    let!(:read) { action(review_state: 'accepted', agent_session: session) }
    let!(:write) { action(tool_name: 'update_sample', write: true, review_state: 'unreviewed', agent_session: session) }

    before { action(user: create(:person)) }

    it "lists the user's own actions, newest first" do
      get '/api/v1/agent_actions'
      expect(json['agent_actions'].pluck('id')).to eq [write.id, read.id]
    end

    it 'lists the sessions of the listed actions' do
      get '/api/v1/agent_actions'
      expected = {
        'id' => session.id, 'client_name' => 'Claude Code', 'client_version' => '2.1', 'action_count' => 2,
        'write_count' => 1, 'api_token_id' => nil, 'api_token_name' => nil
      }
      expect(json['agent_sessions']).to contain_exactly(include(expected))
    end

    it 'filters writes' do
      get '/api/v1/agent_actions', params: { write_only: true }
      expect(json['agent_actions'].pluck('id')).to eq [write.id]
    end

    it 'filters by review state' do
      get '/api/v1/agent_actions', params: { review_state: 'accepted' }
      expect(json['agent_actions'].pluck('id')).to eq [read.id]
    end

    it 'filters by session' do
      other = action(agent_session: AgentSession.create!(user: user))
      get '/api/v1/agent_actions', params: { agent_session_id: other.agent_session_id }
      expect(json['agent_actions'].pluck('id')).to eq [other.id]
    end

    it 'filters by agent token' do
      token = user.api_tokens.create!(name: 'agent')
      own = action(api_token: token)
      get '/api/v1/agent_actions', params: { api_token_id: token.id }
      expect(json['agent_actions'].map { |entry| entry.values_at('id', 'api_token_id') }).to eq [[own.id, token.id]]
    end

    it 'filters by the whole agent of a token: the tokens it replaced, but not a new token of the same name' do
      old = user.api_tokens.create!(name: 'agent')
      earlier = action(api_token: old)
      current = old.replace!
      later = action(api_token: current)
      action(api_token: user.api_tokens.create!(name: 'agent'))
      get '/api/v1/agent_actions', params: { api_token_id: current.id }
      expect(json['agent_actions'].pluck('id')).to eq [later.id, earlier.id]
    end

    it "lists nothing for another user's token" do
      token = create(:person).api_tokens.create!(name: 'agent')
      action(user: token.user, api_token: token)
      get '/api/v1/agent_actions', params: { api_token_id: token.id }
      expect(json['agent_actions']).to eq []
    end

    it 'rejects a malformed session id' do
      get '/api/v1/agent_actions', params: { agent_session_id: 'nope' }
      expect(response).to have_http_status(:bad_request)
    end

    it 'searches the text of the actions' do
      found = action(tool_name: 'create_samples', arguments: { 'name' => 'Benzaldéhyde' })
      get '/api/v1/agent_actions', params: { q: 'benzaldehyde create' }
      expect([json['agent_actions'].pluck('id'), json['total']]).to eq [[found.id], 1]
    end

    it 'says where a search matched, and only for a search' do
      action(arguments: { 'name' => 'Benzaldehyde batch B' })
      get '/api/v1/agent_actions', params: { q: 'batch', write_only: false }
      first = json['agent_actions'].first['match']
      get '/api/v1/agent_actions', params: { write_only: false }
      expect([first, JSON.parse(response.body)['agent_actions'].first.key?('match')])
        .to eq [{ 'field' => 'arguments', 'snippet' => 'Benzaldehyde [[batch]] B' }, false]
    end

    it 'filters by tool and date' do
      found = action(tool_name: 'get_sample', created_at: Time.zone.parse('2026-01-05 18:00'))
      action(tool_name: 'get_sample', created_at: Time.zone.parse('2026-01-06 08:00'))
      get '/api/v1/agent_actions', params: { tool_name: 'get_sample', from: '2026-01-05', to: '2026-01-05' }
      expect(json['agent_actions'].pluck('id')).to eq [found.id]
    end

    it 'filters by element' do
      changed = action(write: true, record_changes: [{ 'type' => 'Sample', 'id' => sample.id, 'action' => 'updated' }])
      get '/api/v1/agent_actions', params: { element_type: 'sample', element_id: sample.id }
      expect(json['agent_actions'].pluck('id')).to eq [changed.id]
    end

    it 'rejects a malformed date or an element type without id' do
      get '/api/v1/agent_actions', params: { from: 'last week' }
      first = [response.status, json['error']]
      get '/api/v1/agent_actions', params: { element_type: 'sample' }
      expect([first, response.status]).to eq [[400, 'from must be an ISO 8601 date or time'], 400]
    end

    it 'pages with a cursor' do
      get '/api/v1/agent_actions', params: { limit: 1 }
      first_page = json.slice('next_before_id', 'total', 'total_capped')
                       .merge('ids' => json['agent_actions'].pluck('id'))
      get '/api/v1/agent_actions', params: { limit: 1, before_id: first_page['next_before_id'] }
      second_page = JSON.parse(response.body)
      expect([first_page, second_page['agent_actions'].pluck('id'), second_page['next_before_id']]).to eq [
        { 'next_before_id' => write.id, 'total' => 2, 'total_capped' => false, 'ids' => [write.id] }, [read.id], nil
      ]
    end

    it 'caps the total' do
      stub_const('Chemotion::AgentActionAPI::TOTAL_CAP', 1)
      get '/api/v1/agent_actions'
      expect(json.slice('total', 'total_capped')).to eq('total' => 1, 'total_capped' => true)
    end

    it 'rejects a limit over 100' do
      get '/api/v1/agent_actions', params: { limit: 101 }
      expect(response).to have_http_status(:bad_request)
    end

    it 'renders an action' do
      get '/api/v1/agent_actions'
      expect(json['agent_actions'].first).to include(
        'id' => write.id, 'tool_name' => 'update_sample', 'write' => true, 'status' => 'succeeded',
        'review_state' => 'unreviewed', 'agent_session_id' => session.id, 'client_name' => 'Claude Code',
        'arguments' => {}, 'changes' => [], 'reviewed_at' => nil, 'reverted_at' => nil, 'revert_report' => nil,
        'arguments_truncated' => false, 'changes_total' => 0
      )
    end
  end

  describe 'GET /api/v1/agent_actions/filter_options' do
    it 'offers the tools, writes first, and the tokens of the actions of the user' do
      token = user.api_tokens.create!(name: 'Lab agent')
      revoked = user.api_tokens.create!(name: 'ChatGPT', revoked_at: 1.day.ago)
      user.api_tokens.create!(name: 'Unused')
      action(tool_name: 'get_sample', api_token: token)
      action(tool_name: 'update_sample', write: true, api_token: revoked)
      action(tool_name: 'add_comment', write: true)
      action(user: create(:person), tool_name: 'delete_everything')
      get '/api/v1/agent_actions/filter_options'
      expect(json).to eq(
        'tools' => [{ 'name' => 'add_comment', 'write' => true }, { 'name' => 'update_sample', 'write' => true },
                    { 'name' => 'get_sample', 'write' => false }],
        'api_tokens' => [{ 'id' => revoked.id, 'name' => 'ChatGPT', 'revoked' => true },
                         { 'id' => token.id, 'name' => 'Lab agent', 'revoked' => false }],
      )
    end

    it 'offers one entry per agent, under its newest token, even before that token made a call' do
      old = user.api_tokens.create!(name: 'Lab agent')
      action(tool_name: 'get_sample', api_token: old)
      current = old.replace!
      get '/api/v1/agent_actions/filter_options'
      expect(json['api_tokens']).to eq [{ 'id' => current.id, 'name' => 'Lab agent', 'revoked' => false }]
    end
  end

  describe 'list previews' do
    let(:changes) { Array.new(12) { |index| { 'type' => 'Sample', 'id' => index + 1, 'action' => 'created' } } }
    let!(:bulky) do
      action(write: true, arguments: { 'samples' => Array.new(50) { |index| { 'name' => "Sample #{index}" } } },
             record_changes: changes, proposal_preview: { 'result' => {}, 'changes' => changes })
    end

    it 'shorten the arguments and changes of a listed action' do
      get '/api/v1/agent_actions'
      expect(json['agent_actions'].first).to include(
        'arguments' => { 'samples' => [{ 'name' => 'Sample 0' }, { 'name' => 'Sample 1' }, { 'name' => 'Sample 2' },
                                       '… 47 more'] },
        'arguments_truncated' => true, 'changes' => have_attributes(size: 10), 'changes_total' => 12,
        'proposal_preview' => include('changes' => have_attributes(size: 10), 'changes_total' => 12)
      )
    end

    it 'leave the action in full on its own' do
      get "/api/v1/agent_actions/#{bulky.id}"
      expect(json['agent_action']).to include(
        'arguments' => bulky.arguments, 'arguments_truncated' => false, 'changes' => have_attributes(size: 12),
        'proposal_preview' => bulky.proposal_preview
      )
    end
  end

  describe 'change entries' do
    it 'carry a label and a collection the user can open the element in' do
      get "/api/v1/agent_actions/#{rename('renamed').id}"
      expect(json.dig('agent_action', 'changes')).to eq [
        { 'type' => 'Sample', 'id' => sample.id, 'action' => 'updated', 'label' => 'S-1',
          'collection_id' => collection.id },
      ]
    end

    it 'name the collection an element was added to' do
      target = create(:collection, user: user, label: 'Target')
      added = { 'type' => 'Sample', 'id' => sample.id, 'action' => 'added_to_collection', 'collection_id' => target.id }
      get "/api/v1/agent_actions/#{action(record_changes: [added]).id}"
      expect(json.dig('agent_action', 'changes', 0))
        .to include('collection_id' => target.id, 'collection_label' => 'Target')
    end

    it 'fall back to the type and id for records they cannot label' do
      record = action(record_changes: [{ 'type' => 'Container', 'id' => 5, 'action' => 'updated' }])
      get "/api/v1/agent_actions/#{record.id}"
      expect(json.dig('agent_action', 'changes', 0)).to include('label' => 'Container 5', 'collection_id' => nil)
    end
  end

  describe 'GET /api/v1/agent_actions/:id' do
    it 'returns an own action' do
      get "/api/v1/agent_actions/#{action.id}"
      expect(json.dig('agent_action', 'tool_name')).to eq 'list_samples'
    end

    it "hides another user's action" do
      get "/api/v1/agent_actions/#{action(user: create(:person)).id}"
      expect(response).to have_http_status(:not_found)
    end
  end

  it 'counts the unreviewed writes and the pending proposals' do
    action(write: true, review_state: 'unreviewed')
    action(write: true, review_state: 'accepted')
    action(write: true, review_state: 'unreviewed', status: 'pending', expires_at: 1.day.from_now)
    get '/api/v1/agent_actions/unreviewed_count'
    expect(json).to eq('count' => 1, 'pending_count' => 1)
  end

  describe 'POST /api/v1/agent_actions/:id/accept' do
    it 'accepts the action' do
      record = action(write: true, review_state: 'unreviewed')
      post "/api/v1/agent_actions/#{record.id}/accept"
      expect(record.reload).to have_attributes(review_state: 'accepted', reviewed_by: user, reviewed_at: be_present)
    end

    it 'refuses a reverted action' do
      post "/api/v1/agent_actions/#{action(write: true, review_state: 'reverted').id}/accept"
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it "refuses another user's action" do
      post "/api/v1/agent_actions/#{action(user: create(:person)).id}/accept"
      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST /api/v1/agent_actions/:id/revert' do
    it 'reverts the changes and reports them' do
      post "/api/v1/agent_actions/#{rename('renamed').id}/revert"
      expect([json.dig('agent_action', 'review_state'), json['report'].pluck('outcome'), sample.reload.name])
        .to eq ['reverted', %w[reverted], 'original']
    end

    it 'refuses an action that changed nothing' do
      post "/api/v1/agent_actions/#{action.id}/revert"
      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  describe 'POST /api/v1/agent_sessions/:id/revert' do
    it 'reverts all write actions of the session, newest first' do
      first = rename('first')
      second = rename('second')
      post "/api/v1/agent_sessions/#{session.id}/revert"
      expect([json['reports'].map { |report| report.dig('agent_action', 'id') }, sample.reload.name])
        .to eq [[second.id, first.id], 'original']
    end

    it "refuses another user's session" do
      post "/api/v1/agent_sessions/#{AgentSession.create!(user: create(:person)).id}/revert"
      expect(response).to have_http_status(:not_found)
    end
  end

  it 'refuses requests made with an API token' do
    token = user.api_tokens.create!(name: 'agent').plain_token
    get '/api/v1/agent_actions', headers: { 'Authorization' => "Bearer #{token}" }
    expect(response).to have_http_status(:forbidden)
  end

  describe 'proposals' do
    let(:config) { { access: 'write', collections: { mode: 'all' }, write_mode: 'propose' } }
    let(:token) { user.api_tokens.create!(name: 'agent', agent_permissions: config) }

    def propose(name, in_session: session)
      Mcp::Server.new(user: user, api_token: token, session: in_session)
                 .handle('jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/call',
                         'params' => { 'name' => 'rename', 'arguments' => { 'id' => sample.id, 'name' => name } })
      AgentAction.order(:id).last
    end

    it 'leave the sample unchanged until approved' do
      propose('renamed')
      expect(sample.reload.name).to eq 'original'
    end

    it 'render their preview' do
      get "/api/v1/agent_actions/#{propose('renamed').id}"
      expect(json['agent_action']).to include(
        'status' => 'pending', 'expires_at' => be_present, 'approved_by' => nil, 'rejection_reason' => nil,
        'proposal_preview' => include('changes' => [include('id' => sample.id, 'label' => 'S-1')])
      )
    end

    it 'are listed by the pending filter' do
      proposal = propose('renamed')
      action(write: true)
      get '/api/v1/agent_actions', params: { status: 'pending' }
      expect(json['agent_actions'].pluck('id')).to eq [proposal.id]
    end

    describe 'POST /api/v1/agent_actions/:id/approve' do
      it 'executes the proposal' do
        post "/api/v1/agent_actions/#{propose('renamed').id}/approve"
        expect([response.status, json['agent_action'], sample.reload.name]).to match [
          200, include('status' => 'succeeded', 'review_state' => 'accepted', 'approved_by' => user.name,
                       'changes' => [include('id' => sample.id, 'action' => 'updated')]),
          'renamed'
        ]
      end

      it 'tags the change with the approving user' do
        proposal = propose('renamed')
        post "/api/v1/agent_actions/#{proposal.id}/approve"
        expect(Sample.with_log_data.find(sample.id).log_data.current_version.data['m'])
          .to include('agent_action_id' => proposal.id, 'approved_by' => user.id)
      end

      it 'fails when the token may no longer write' do
        proposal = propose('renamed')
        token.update!(agent_permissions: config.merge(access: 'read'))
        post "/api/v1/agent_actions/#{proposal.id}/approve"
        expect([json.dig('agent_action', 'status'), sample.reload.name]).to eq %w[failed original]
      end

      it 'refuses an expired proposal' do
        proposal = propose('renamed')
        proposal.update!(expires_at: 1.minute.ago)
        post "/api/v1/agent_actions/#{proposal.id}/approve"
        expect([response.status, proposal.reload.status]).to eq [422, 'expired']
      end

      it 'refuses an action that is not pending' do
        post "/api/v1/agent_actions/#{action(write: true).id}/approve"
        expect(response).to have_http_status(:unprocessable_entity)
      end

      it "refuses another user's proposal" do
        other = action(user: create(:person), status: 'pending', expires_at: 1.day.from_now)
        post "/api/v1/agent_actions/#{other.id}/approve"
        expect(response).to have_http_status(:not_found)
      end

      it 'refuses requests made with an API token' do
        post "/api/v1/agent_actions/#{propose('renamed').id}/approve",
             headers: { 'Authorization' => "Bearer #{token.plain_token}" }
        expect([response.status, sample.reload.name]).to eq [403, 'original']
      end
    end

    describe 'POST /api/v1/agent_actions/:id/approve with always_allow' do
      before do
        allow(Mcp::ApprovalPolicy).to receive(:write_tool_names).and_return(%w[rename x])
      end

      def approve_always(proposal)
        post "/api/v1/agent_actions/#{proposal.id}/approve", params: { always_allow: true }
      end

      it 'offers it on the pending proposal' do
        get "/api/v1/agent_actions/#{propose('renamed').id}"
        expect(json['agent_action']).to include('tool_title' => 'Rename', 'can_always_allow' => true)
      end

      it 'approves and sets the tool to auto on the token' do
        approve_always(propose('renamed'))
        expect([response.status, json['always_allowed'], sample.reload.name]).to eq [200, true, 'renamed']
        expect(token.reload.agent_permissions).to include('write_mode' => 'propose',
                                                          'approval' => { 'tools' => { 'rename' => 'auto' } })
      end

      it 'lets the next call run without approval' do
        approve_always(propose('renamed'))
        token.reload
        propose('renamed again')
        expect([AgentAction.last.status, sample.reload.name]).to eq ['succeeded', 'renamed again']
      end

      it 'keeps the other tool choices' do
        token.update!(agent_permissions: config.merge(approval: { tools: { 'rename' => 'ask', 'x' => 'off' } }))
        approve_always(propose('renamed'))
        expect(token.reload.agent_permissions.dig('approval', 'tools')).to eq('rename' => 'auto', 'x' => 'off')
      end

      it 'changes nothing when the token may no longer write' do
        proposal = propose('renamed')
        token.update!(agent_permissions: config.merge(access: 'read'))
        approve_always(proposal)
        expect([response.status, proposal.reload.status, token.reload.agent_permissions['approval']])
          .to eq [422, 'pending', nil]
      end

      it 'changes nothing when the token was revoked' do
        proposal = propose('renamed')
        token.revoke!
        approve_always(proposal)
        expect([response.status, json['error']])
          .to eq [422, 'The agent token of this proposal was revoked or has expired']
      end

      it 'leaves the token alone for an expired proposal' do
        proposal = propose('renamed')
        proposal.update!(expires_at: 1.minute.ago)
        approve_always(proposal)
        expect([response.status, token.reload.agent_permissions['approval']]).to eq [422, nil]
      end
    end

    describe 'POST /api/v1/agent_actions/:id/reject' do
      it 'rejects the proposal with a reason' do
        post "/api/v1/agent_actions/#{propose('renamed').id}/reject", params: { reason: 'Wrong sample' }
        expect(json['agent_action']).to include('status' => 'rejected', 'rejection_reason' => 'Wrong sample')
      end

      it 'refuses an approved proposal' do
        proposal = propose('renamed')
        post "/api/v1/agent_actions/#{proposal.id}/approve"
        post "/api/v1/agent_actions/#{proposal.id}/reject"
        expect([response.status, sample.reload.name]).to eq [422, 'renamed']
      end
    end

    describe 'POST /api/v1/agent_sessions/:id/approve_all' do
      def outcomes
        json['results'].map { |result| [result.dig('agent_action', 'id'), result['outcome']] }
      end

      it 'approves the pending proposals oldest first' do
        first = propose('first')
        second = propose('second')
        post "/api/v1/agent_sessions/#{session.id}/approve_all"
        expect([outcomes, sample.reload.name]).to eq [[[first.id, 'approved'], [second.id, 'approved']], 'second']
      end

      it 'stops at the first failure' do
        first = propose('first')
        failing = propose('failing')
        last = propose('last')
        failing.update!(arguments: { 'id' => 0, 'name' => 'x' })
        post "/api/v1/agent_sessions/#{session.id}/approve_all"
        expect(outcomes).to eq [[first.id, 'approved'], [failing.id, 'failed'], [last.id, 'skipped']]
      end

      it 'leaves the skipped proposals pending' do
        failing = propose('failing')
        last = propose('last')
        failing.update!(arguments: { 'id' => 0, 'name' => 'x' })
        post "/api/v1/agent_sessions/#{session.id}/approve_all"
        expect(last.reload.status).to eq 'pending'
      end
    end
  end
end
