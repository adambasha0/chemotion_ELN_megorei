# frozen_string_literal: true

require 'rails_helper'

# The History tab as the audit view of AI agent changes, kept in step with the agent activity log.
describe Chemotion::VersionAPI do
  include_context 'api request authorization context'

  let(:collection) { create(:collection, user: user) }
  let(:sample) { create(:sample, name: 'original', creator: user, collections: [collection]) }
  let(:session) { AgentSession.create!(user: user, client_name: 'Claude Code') }
  let(:rename_tool) do
    Class.new(Mcp::Tool) do
      tool 'rename', description: 'Rename', read_only: false, input_schema: {}

      def call(arguments)
        changed!(Sample.find(arguments['id']).tap { |sample| sample.update!(name: 'agent') }, :updated)
        {}
      end
    end
  end
  let!(:action) do
    allow(Mcp::Tools).to receive(:find).with('rename').and_return(rename_tool)
    Mcp::Server.new(user: user, session: session)
               .handle('jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/call',
                       'params' => { 'name' => 'rename', 'arguments' => { 'id' => sample.id } })
    AgentAction.order(:id).last
  end

  def versions
    get "/api/v1/versions/samples/#{sample.id}"
    JSON.parse(response.body)['versions']
  end

  it 'adds the agent action details to its History entry' do
    action.update!(approved_by: user)
    expect(versions.first).to include(
      'source' => 'mcp', 'agent_action_id' => action.id, 'agent_tool' => 'rename', 'agent_session_id' => session.id,
      'agent_review_state' => 'unreviewed', 'approved_by' => user.name
    )
  end

  it 'leaves the other entries without agent details' do
    expect(versions.last.keys).not_to include('agent_tool', 'agent_review_state')
  end

  it 'names the reverted action on an agent revert entry' do
    Mcp::ActionReverter.new(action, user).call
    expect(versions.first).to include('source' => 'agent_revert', 'agent_action_id' => action.id,
                                      'agent_review_state' => 'reverted')
  end

  describe 'agent_only' do
    before do
      as_request { sample.update!(name: 'by the user') }
      as_request { sample.update!(description: 'also by the user') }
    end

    it 'keeps only the agent entries, across the whole history' do
      get "/api/v1/versions/samples/#{sample.id}", params: { agent_only: true, per_page: 1 }
      expect([JSON.parse(response.body)['versions'].pluck('agent_action_id'), response.headers['X-Total']])
        .to eq [[action.id], '1']
    end

    it 'adds the agent details to the returned page only' do
      allow(Versioning::AgentDetails).to receive(:call).and_call_original
      get "/api/v1/versions/samples/#{sample.id}", params: { per_page: 2 }
      expect(Versioning::AgentDetails).to have_received(:call).with(have_attributes(size: 2))
    end
  end

  it 'marks the action reverted when its change is reverted in the History' do
    changes = [{ db_id: sample.id, klass_name: 'Sample', fields: [{ name: 'name', value: 'original' }] }]
    post '/api/v1/versions/revert', params: { changes: changes.to_json }, as: :json
    expect([response.status, sample.reload.name, action.reload.review_state]).to eq [201, 'original', 'reverted']
  end
end
