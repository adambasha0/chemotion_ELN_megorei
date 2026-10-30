# frozen_string_literal: true

require 'rails_helper'
require 'csv'

describe Chemotion::AgentActionExportAPI do
  include_context 'api request authorization context'

  let(:token) { user.api_tokens.create!(name: 'Claude Desktop') }
  let(:session) do
    AgentSession.create!(user: user, api_token: token, client_name: 'Claude Code', client_version: '2.1')
  end
  let(:approver) { create(:person, first_name: 'Ada', last_name: 'Approver') }
  let(:csv) { CSV.parse(response.body, headers: true) }

  def action(created_at: Time.current, **attributes)
    AgentAction.create!({ user: user, tool_name: 'list_samples', status: 'succeeded', created_at: created_at }
                        .merge(attributes))
  end

  def export(**query)
    get '/api/v1/agent_actions/export', params: query
  end

  describe 'CSV' do
    let!(:write) do
      action(
        agent_session: session, api_token: token, tool_name: 'update_sample', write: true,
        arguments: { 'id' => 5, 'name' => 'X' }, review_state: 'reverted', approved_by: approver,
        reverted_at: Time.zone.parse('2026-10-26 12:00'), created_at: Time.zone.parse('2026-10-26 11:00'),
        record_changes: [{ 'type' => 'Sample', 'id' => 5, 'action' => 'updated' },
                         { 'type' => 'Sample', 'id' => 6, 'action' => 'created' }]
      )
    end

    before { action(status: 'failed', error: 'Not found: Sample 9', created_at: Time.zone.parse('2026-10-25 09:00')) }

    it 'is an attachment' do
      export
      expect(response.headers.to_h).to include(
        'Content-Type' => start_with('text/csv'), 'X-Export-Truncated' => 'false',
        'Content-Disposition' => match(/\Aattachment; filename="agent-actions-\d{8}T\d{6}Z\.csv"\z/)
      )
    end

    it 'has the audit columns, newest first' do
      export
      expect(csv.headers).to eq %w[id time session_id client token_name tool write status review_state changes
                                   arguments error approved_by reverted_at]
      expect(csv['tool']).to eq %w[update_sample list_samples]
    end

    it 'writes one row per action' do
      export
      expect(csv.first.to_h).to eq(
        'id' => write.id.to_s, 'time' => '2026-10-26T11:00:00Z', 'session_id' => session.id,
        'client' => 'Claude Code 2.1', 'token_name' => 'Claude Desktop', 'tool' => 'update_sample',
        'write' => 'true', 'status' => 'succeeded', 'review_state' => 'reverted',
        'changes' => 'Sample:5:updated;Sample:6:created', 'arguments' => '{"id":5,"name":"X"}', 'error' => nil,
        'approved_by' => 'Ada Approver', 'reverted_at' => '2026-10-26T12:00:00Z'
      )
      expect(csv[1]['error']).to eq 'Not found: Sample 9'
    end

    it 'neutralises cells a spreadsheet would run as a formula' do
      action(error: '=HYPERLINK("http://evil")')
      export
      expect(csv.first['error']).to eq %q('=HYPERLINK("http://evil"))
    end
  end

  describe 'filters' do
    let!(:oldest) { action(created_at: Time.zone.parse('2026-10-24 23:59')) }
    let!(:day) { action(created_at: Time.zone.parse('2026-10-25 18:00'), agent_session: session) }
    let!(:newest) { action(created_at: Time.zone.parse('2026-10-26 08:00')) }

    def exported_ids(**query)
      export(format: 'json', **query)
      JSON.parse(response.body)['agent_actions'].pluck('id')
    end

    it 'takes whole days for dates' do
      expect(exported_ids(from: '2026-10-25', to: '2026-10-25')).to eq [day.id]
    end

    it 'takes times' do
      expect(exported_ids(from: '2026-10-25T18:00:00Z')).to eq [newest.id, day.id]
    end

    it 'takes a session' do
      expect(exported_ids(agent_session_id: session.id)).to eq [day.id]
    end

    it 'takes the search and the other filters of the list' do
      found = action(tool_name: 'create_samples', write: true, arguments: { 'name' => 'Aspirin' })
      action(tool_name: 'create_samples', write: true, arguments: { 'name' => 'Caffeine' })
      action(tool_name: 'create_samples', arguments: { 'name' => 'Aspirin' })
      expect(exported_ids(q: 'aspirin', tool_name: 'create_samples', write_only: true)).to eq [found.id]
    end

    it 'refuses a malformed time' do
      export(from: 'yesterday')
      expect(response).to have_http_status(:bad_request)
    end

    it "leaves out other users' actions" do
      AgentAction.create!(user: create(:person), tool_name: 'list_samples', status: 'succeeded')
      expect(exported_ids).to eq [newest.id, day.id, oldest.id]
    end
  end

  it 'exports JSON with structured changes and arguments' do
    action(tool_name: 'create_sample', write: true, arguments: { 'name' => 'A' },
           record_changes: [{ 'type' => 'Sample', 'id' => 1, 'action' => 'created' }])
    export(format: 'json')
    expect(response.headers['Content-Disposition']).to end_with('.json"')
    expect(JSON.parse(response.body)).to include(
      'truncated' => false,
      'agent_actions' => [include('tool' => 'create_sample', 'arguments' => { 'name' => 'A' },
                                  'changes' => [{ 'type' => 'Sample', 'id' => 1, 'action' => 'created' }])],
    )
  end

  it 'caps the export and says so' do
    stub_const("#{Mcp::ActionLogExport}::MAX_ROWS", 2) # loads the class first; a bare name would stub a module
    3.times { |i| action(tool_name: "tool_#{i}") }
    export
    expect(response.headers['X-Export-Truncated']).to eq 'true'
    expect(csv['tool']).to eq %w[tool_2 tool_1]
  end

  it 'shows a pending proposal past its expiry as expired' do
    action(status: 'pending', expires_at: 1.minute.ago)
    export
    expect(csv.first['status']).to eq 'expired'
  end

  it 'refuses a chemtoken_ API token' do
    get '/api/v1/agent_actions/export', headers: { 'Authorization' => "Bearer #{token.plain_token}" }
    expect(response).to have_http_status(:forbidden)
  end
end
