# frozen_string_literal: true

require 'rails_helper'

# Propose-then-apply mode: Mcp::ToolCall stores a write as a proposal, Mcp::ProposalApprover runs it.
RSpec.describe Mcp::ProposalApprover do
  let(:user) { create(:person) }
  let(:collection) { create(:collection, user: user) }
  let(:session) { AgentSession.create!(user: user, client_name: 'Claude Code') }
  let(:config) { { access: 'write', collections: { mode: 'all' }, write_mode: 'propose' } }
  let(:token) { user.api_tokens.create!(name: 'agent', agent_permissions: config) }
  let(:make_tool) do
    Class.new(Mcp::Tool) do
      tool 'make_sample', description: 'Make', read_only: false, input_schema: {}

      def call(arguments)
        raise Mcp::ToolError, 'bad input' if arguments['fail']

        user.update!(counters: user.counters.merge('samples' => '99'))
        Delayed::Job.create!(handler: '--- {}', run_at: Time.current)
        sample = FactoryBot.create(:sample, name: arguments['name'], creator: user,
                                            collections: [Collection.find(arguments['collection_id'])])
        changed!(sample, :created)
        { id: sample.id }
      end
    end
  end
  let(:read_tool) do
    Class.new(Mcp::Tool) do
      tool 'read_it', description: 'Read', input_schema: {}

      def call(_arguments)
        { ok: true }
      end
    end
  end

  before do
    tools = [make_tool, read_tool, Mcp::Tools::Write::CreateSamples]
    allow(Mcp::Tools).to receive(:all).and_return(tools)
    allow(Mcp::Tools).to receive(:find) { |name| tools.find { |tool| tool.tool_name == name } }
  end

  def call_tool(name, arguments = {})
    Mcp::Server.new(user: user, api_token: token, session: session)
               .handle('jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/call',
                       'params' => { 'name' => name, 'arguments' => arguments })[:result]
  end

  def propose(name = 'proposed')
    call_tool('make_sample', 'name' => name, 'collection_id' => collection.id)
    AgentAction.order(:id).last
  end

  def approve(action)
    described_class.new(action, user).call
  end

  describe 'a write call in propose mode' do
    it 'leaves the database unchanged' do
      collection
      expect { propose }
        .not_to(change { [Sample.count, Molecule.count, Delayed::Job.count, user.reload.counters].to_json })
    end

    it 'stores a pending proposal' do
      expect(propose).to have_attributes(status: 'pending', review_state: 'unreviewed', record_changes: [],
                                         expires_at: be_within(1.minute).of(7.days.from_now))
    end

    it 'keeps a preview of the would-be changes' do
      expect(propose.proposal_preview['changes'])
        .to contain_exactly(include('type' => 'Sample', 'action' => 'created', 'label' => be_present))
    end

    it 'tells the agent to wait for approval' do
      result = call_tool('make_sample', 'name' => 'x', 'collection_id' => collection.id)
      expect(result).to include(isError: false, structuredContent: include(
        status: 'pending_approval', action_id: AgentAction.last.id,
        review_url: end_with("/mydb?agent_action=#{AgentAction.last.id}")
      ))
    end

    it 'records a failing preview as a failed action' do
      call_tool('make_sample', 'fail' => true)
      expect(AgentAction.last).to have_attributes(status: 'failed', error: 'bad input', expires_at: nil)
    end

    it 'runs read-only tools directly' do
      call_tool('read_it')
      expect(AgentAction.last).to have_attributes(status: 'succeeded', result_summary: { 'ok' => true })
    end
  end

  describe 'per-tool approval' do
    let(:config) do
      { access: 'write', collections: { mode: 'all' }, write_mode: 'direct',
        approval: { tools: { make_sample: 'ask' } } }
    end

    it 'proposes a tool set to ask although write_mode is direct' do
      expect(propose).to have_attributes(status: 'pending', record_changes: [])
    end

    it 'runs a tool set to auto directly although write_mode is propose' do
      auto = config.merge(write_mode: 'propose', approval: { tools: { make_sample: 'auto' } })
      token.update!(agent_permissions: auto)
      expect { propose }.to change { Sample.where(name: 'proposed').count }.by(1)
      expect(AgentAction.last).to have_attributes(status: 'succeeded', expires_at: nil)
    end

    it 'hides and refuses a tool set to off' do
      token.update!(agent_permissions: config.merge(approval: { tools: { make_sample: 'off' } }))
      tools = Mcp::Server.new(user: user, api_token: token, session: session)
                         .handle('jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/list')[:result][:tools]
      expect(tools.pluck(:name)).to eq %w[read_it create_samples]
      expect(call_tool('make_sample', 'name' => 'x', 'collection_id' => collection.id))
        .to include(isError: true, content: [include(text: include('does not allow'))])
    end
  end

  describe 'approving' do
    let!(:action) { propose('approved') }

    it 'executes the proposed call' do
      expect { approve(action) }.to change { Sample.where(name: 'approved').count }.by(1)
    end

    it 'records the outcome as reviewed' do
      approve(action)
      expect(action.reload).to have_attributes(
        status: 'succeeded', review_state: 'accepted', approved_by: user, approved_at: be_present,
        record_changes: [include('type' => 'Sample', 'action' => 'created')]
      )
    end

    it 'tags the changes with the approval' do
      approve(action)
      sample = Sample.with_log_data.find_by(name: 'approved')
      expect(sample.log_data.versions.first.data['m']).to include(
        '_r' => user.id, 'source' => 'mcp', 'agent_action_id' => action.id, 'approved_by' => user.id,
      )
    end

    it "fails when the token's permissions no longer allow it" do
      token.update!(agent_permissions: config.merge(access: 'read'))
      approve(action)
      expect(action.reload).to have_attributes(status: 'failed', error: include('does not allow'))
    end

    it 'refuses a tool the token has set to off since' do
      token.update!(agent_permissions: config.merge(approval: { tools: { make_sample: 'off' } }))
      expect { approve(action) }.not_to change(Sample, :count)
      expect(action.reload).to have_attributes(
        status: 'failed', error: 'The agent token no longer allows make_sample: its approval is set to Off in the ' \
                                 'token settings'
      )
    end

    it 'fails when the token was revoked' do
      token.revoke!
      expect([approve(action), action.reload.error]).to eq [false, 'The agent token was revoked or has expired']
    end

    it 'refuses an expired proposal' do
      action.update!(expires_at: 1.minute.ago)
      expect { approve(action) }.to raise_error(described_class::NotApprovable, 'The proposal has expired')
    end

    it 'runs a proposal only once' do
      approve(action)
      expect { approve(action) }.to raise_error(described_class::NotApprovable)
    end
  end

  describe 'a proposed create_samples call' do
    let(:arguments) { { 'collection_id' => collection.id, 'samples' => [{ 'name' => 'Ethanol', 'smiles' => 'CCO' }] } }

    def state
      [Sample.count, Molecule.count, Container.count, Delayed::Job.count, user.reload.counters].to_json
    end

    before do
      allow(RdkitExtensionService).to receive(:smiles_to_ctab).and_return(nil)
      allow(Chemotion::PubchemService).to receive(:molfile_from_smiles).and_return(nil)
    end

    it 'writes nothing, not even the molecule or the short label counter' do
      collection
      expect { call_tool('create_samples', arguments) }.not_to(change { state })
    end

    it 'gives the next short label to the sample it creates on approval' do
      call_tool('create_samples', arguments)
      approve(AgentAction.last)
      expect(Sample.find_by(name: 'Ethanol').short_label).to eq "#{user.name_abbreviation}-1"
    end
  end

  it 'expires stale proposals' do
    action = propose
    action.update!(expires_at: 1.minute.ago)
    AgentAction.expire_stale!
    expect(action.reload).to have_attributes(status: 'expired', review_state: 'accepted')
  end
end
