# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::HistoryRevertSync do
  let(:user) { create(:person) }
  let(:collection) { create(:collection, user: user) }
  let(:sample) { create(:sample, name: 'original', description: 'old', creator: user, collections: [collection]) }
  let(:session) { AgentSession.create!(user: user, client_name: 'Claude Code') }
  let(:edit_tool) do
    Class.new(Mcp::Tool) do
      tool 'edit_sample', description: 'Edit', read_only: false, input_schema: {}

      def call(arguments)
        sample = Sample.find(arguments['id'])
        sample.update!(arguments.slice('name', 'description'))
        changed!(sample, :updated)
        {}
      end
    end
  end

  before do
    allow(Mcp::Tools).to receive(:find).and_call_original
    allow(Mcp::Tools).to receive(:find).with('edit_sample').and_return(edit_tool)
  end

  def edit(**values)
    Mcp::Server.new(user: user, session: session)
               .handle('jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/call',
                       'params' => { 'name' => 'edit_sample',
                                     'arguments' => values.stringify_keys.merge('id' => sample.id) })
    AgentAction.order(:id).last
  end

  # What POST /versions/revert does: apply the History revert, then sync.
  def history_revert(**values)
    fields = values.map { |name, value| { 'name' => name.to_s, 'value' => value } }
    changes = [{ 'klass_name' => 'Sample', 'db_id' => sample.id, 'fields' => fields }]
    Versioning::Reverter.call(changes)
    described_class.call(changes, user)
  end

  it 'marks the action reverted once its values are restored' do
    action = edit(name: 'agent')
    history_revert(name: 'original')
    expect(action.reload).to have_attributes(
      review_state: 'reverted', reverted_by_id: user.id, reverted_at: be_present,
      revert_report: [include('via' => 'history', 'user_id' => user.id, 'at' => be_present)]
    )
  end

  it 'marks the action partially reverted when only some of its values are restored' do
    action = edit(name: 'agent', description: 'new')
    history_revert(name: 'original')
    expect(action.reload.review_state).to eq 'partially_reverted'
  end

  it 'turns the action back to unreviewed when a later History revert restores its values' do
    action = edit(name: 'agent')
    history_revert(name: 'original')
    history_revert(name: 'agent')
    expect(action.reload)
      .to have_attributes(review_state: 'unreviewed', reverted_at: nil, revert_report: have_attributes(size: 2))
  end

  it 'turns an accepted action back to accepted' do
    action = edit(name: 'agent')
    action.update!(review_state: 'accepted', reviewed_at: Time.current, reviewed_by: user)
    history_revert(name: 'original')
    history_revert(name: 'agent')
    expect(action.reload.review_state).to eq 'accepted'
  end

  it 'recomputes the state after an agent revert is undone in the History' do
    action = edit(name: 'agent')
    Mcp::ActionReverter.new(action, user).call
    history_revert(name: 'agent')
    expect(action.reload).to have_attributes(
      review_state: 'unreviewed',
      revert_report: [include('outcome' => 'reverted'), include('via' => 'history')],
    )
  end

  it 'leaves an earlier action of the same column alone when a later one is re-applied' do
    first = edit(name: 'first')
    history_revert(name: 'original')
    second = edit(name: 'second')
    history_revert(name: 'original')
    history_revert(name: 'second')
    expect([first.reload.review_state, second.reload.review_state]).to eq %w[reverted unreviewed]
  end

  it 'leaves an action alone when the revert did not reach its columns' do
    action = edit(description: 'new')
    history_revert(name: 'renamed')
    expect(action.reload).to have_attributes(review_state: 'unreviewed', revert_report: nil)
  end

  it 'leaves the actions of other records alone' do
    action = edit(name: 'agent')
    other = create(:sample, name: 'other', creator: user, collections: [collection])
    changes = [{ 'klass_name' => 'Sample', 'db_id' => other.id, 'fields' => [{ 'name' => 'name', 'value' => 'x' }] }]
    described_class.call(changes, user)
    expect(action.reload.review_state).to eq 'unreviewed'
  end

  describe 'an analysis the agent created' do
    let(:analysis_action) do
      Mcp::Server.new(user: user, session: session)
                 .handle('jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/call',
                         'params' => { 'name' => 'create_analysis',
                                       'arguments' => { 'id' => sample.id, 'kind' => '1H NMR',
                                                        'inline_files' => [{ 'filename' => 'a.csv',
                                                                             'content_text' => "1,2\n" }] } })
      AgentAction.order(:id).last
    end

    def container_revert(deleted_at)
      changes = analysis_action.record_changes.select { |change| change['type'] == 'Container' }.map do |change|
        { 'klass_name' => 'Container', 'db_id' => change['id'],
          'fields' => [{ 'name' => 'deleted_at', 'value' => deleted_at }] }
      end
      Versioning::Reverter.call(changes)
      described_class.call(changes, user)
    end

    it 'recomputes the state when the History restores the analysis an agent revert deleted' do
      Mcp::ActionReverter.new(analysis_action, user).call
      expect(analysis_action.reload.review_state).to eq 'reverted'

      container_revert(nil)

      expect(analysis_action.reload).to have_attributes(
        review_state: 'partially_reverted', revert_report: include(include('via' => 'history')),
      )
    end

    it 'marks the action partially reverted when the History deletes its analysis' do
      analysis_action
      container_revert(Time.current.iso8601)

      expect(analysis_action.reload.review_state).to eq 'partially_reverted'
    end
  end
end
