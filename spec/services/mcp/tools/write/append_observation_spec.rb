# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Write::AppendObservation do
  include_context 'with mcp read tools'

  let(:observation) { {} }
  let(:reaction) { create(:reaction, creator: user, collections: [own_collection], observation: observation) }
  let(:arguments) do
    { 'id' => reaction.id, 'text' => 'Solution turned yellow.', 'observed_at' => '2026-10-26T14:32:00+01:00' }
  end
  let(:stamp) { '2026-10-26 14:32 (AI agent): Solution turned yellow.' }

  def stored_ops
    reaction.reload.observation['ops']
  end

  it 'writes the first note of an empty observation as a time-stamped paragraph' do
    tool = described_class.new(user: user)

    result = tool.call(arguments)

    expect(stored_ops).to eq [{ 'insert' => "#{stamp}\n" }]
    expect(result).to include(appended: stamp, observation: stamp,
                              element: include(type: 'reaction', id: reaction.id))
    expect(tool.changes).to eq [{ type: 'Reaction', id: reaction.id, action: 'updated' }]
  end

  it 'treats a blank Quill document as empty' do
    reaction.update!(observation: { 'ops' => [{ 'insert' => "\n" }] })

    described_class.new(user: user).call(arguments)

    expect(stored_ops).to eq [{ 'insert' => "#{stamp}\n" }]
  end

  context 'with an observation that has formatted text' do
    let(:observation) do
      { 'ops' => [{ 'insert' => 'Heated', 'attributes' => { 'bold' => true } }, { 'insert' => " to reflux\n" },
                  { 'insert' => 'step one' }, { 'insert' => "\n", 'attributes' => { 'list' => 'bullet' } }] }
    end

    it 'keeps every existing op and adds the note after it' do
      described_class.new(user: user).call(arguments)

      expect(stored_ops).to eq observation['ops'] + [{ 'insert' => "#{stamp}\n" }]
    end

    it 'keeps the plain-text copy in step once the background job has run' do
      described_class.new(user: user).call(arguments)

      expect(Chemotion::QuillToPlainText.convert(reaction.reload.observation)).to include('Heated to reflux', stamp)
    end
  end

  it 'starts a new paragraph when the last text has no line end' do
    reaction.update!(observation: { 'ops' => [{ 'insert' => 'no newline' }] })

    described_class.new(user: user).call(arguments)

    expect(stored_ops).to eq [{ 'insert' => 'no newline' }, { 'insert' => "\n" }, { 'insert' => "#{stamp}\n" }]
  end

  it 'appends again and again without touching earlier notes' do
    described_class.new(user: user).call(arguments)
    described_class.new(user: user).call(arguments.merge('text' => 'Second',
                                                         'observed_at' => '2026-10-26T15:00:00+01:00'))

    expect(stored_ops.pluck('insert')).to eq ["#{stamp}\n", "2026-10-26 15:00 (AI agent): Second\n"]
  end

  it 'survives the YAML round trip of the text column' do
    described_class.new(user: user).call(arguments.merge('text' => "Colour: \"deep red\"\n- next: 1é"))

    stored = Reaction.connection.select_value("SELECT observation FROM reactions WHERE id = #{reaction.id}")
    expect(YAML.safe_load(stored, permitted_classes: [Symbol, ActiveSupport::HashWithIndifferentAccess]))
      .to eq reaction.reload.observation
    expect(reaction.observation['ops'].last['insert']).to end_with("Colour: \"deep red\"\n- next: 1é\n")
  end

  it 'stamps the current time when observed_at is left out' do
    travel_to(Time.zone.local(2026, 10, 26, 9, 5)) do
      described_class.new(user: user).call(arguments.except('observed_at'))
    end

    expect(stored_ops.last['insert']).to eq "2026-10-26 09:05 (AI agent): Solution turned yellow.\n"
  end

  describe 'arguments' do
    it 'reports every problem and writes nothing' do
      error = tool_error('append_observation',
                         'id' => reaction.id, 'text' => ' ', 'observed_at' => 'yesterday', 'extra' => 1)

      expect(error).to include('text: must not be blank', 'observed_at: must be an ISO 8601', 'extra: unknown field')
      expect(reaction.reload.observation).to eq({})
    end

    it 'accepts 4000 characters and refuses more' do
      expect { described_class.new(user: user).call(arguments.merge('text' => 'a' * 4000)) }.not_to raise_error
      expect(tool_error('append_observation', arguments.merge('text' => 'a' * 4001)))
        .to include('text: must have at most 4000 characters')
    end
  end

  describe 'permissions' do
    let(:foreign_reaction) do
      create(:reaction, creator: other_user, collections: [foreign_collection], observation: {})
    end

    it 'refuses a reaction the user cannot read' do
      expect(tool_error('append_observation', arguments.merge('id' => foreign_reaction.id)))
        .to eq "Reaction #{foreign_reaction.id} not found or not writable"
    end

    it 'refuses a read-only share' do
      share(foreign_collection)

      expect(tool_error('append_observation', arguments.merge('id' => foreign_reaction.id))).to include('not writable')
      expect(foreign_reaction.reload.observation).to eq({})
    end

    it 'allows a share with write permission' do
      share(foreign_collection, permission: 1)

      described_class.new(user: user).call(arguments.merge('id' => foreign_reaction.id))

      expect(foreign_reaction.reload.observation['ops'].last['insert']).to eq "#{stamp}\n"
    end

    it 'refuses a reaction the agent token may not write' do
      allow_any_instance_of(Mcp::Permissions).to receive(:element_writable?).and_return(false) # rubocop:disable RSpec/AnyInstance

      expect(tool_error('append_observation', arguments)).to include('not writable')
      expect(reaction.reload.observation).to eq({})
    end
  end

  describe 'with an agent session' do
    let(:session) { AgentSession.create!(user: user, client_name: 'Claude Code') }
    let(:observation) { { 'ops' => [{ 'insert' => "Original\n" }] } }

    def run(as: Mcp::Server.new(user: user, session: session))
      call_tool('append_observation', arguments, as: as)
      AgentAction.order(:id).last
    end

    it 'logs the reaction as updated' do
      expect(run.record_changes).to eq [{ 'type' => 'Reaction', 'id' => reaction.id, 'action' => 'updated' }]
    end

    it 'restores the previous observation when the action is reverted' do
      action = run
      expect(stored_ops.size).to eq 2

      outcome = Mcp::ActionReverter.new(action, user).call
      expect(outcome.pluck('outcome').uniq).to eq ['reverted']
      expect(stored_ops).to eq [{ 'insert' => "Original\n" }]
    end

    it 'only proposes in propose mode, previews the note, and appends once approved' do
      config = { access: 'write', collections: { mode: 'all' }, write_mode: 'propose' }
      token = user.api_tokens.create!(name: 'agent', agent_permissions: config)
      proposal = tool_data('append_observation', arguments, as: Mcp::Server.new(user: user, api_token: token))

      expect(proposal[:status]).to eq 'pending_approval'
      expect(stored_ops).to eq [{ 'insert' => "Original\n" }]

      Mcp::ProposalApprover.new(AgentAction.find(proposal[:action_id]), user).call
      expect(stored_ops.pluck('insert')).to eq ["Original\n", "#{stamp}\n"]
    end
  end

  it 'is a write tool that asks for approval by default' do
    expect([described_class.annotations[:readOnlyHint], Mcp::ApprovalPolicy.recommended('append_observation')])
      .to eq [false, 'ask']
  end
end
