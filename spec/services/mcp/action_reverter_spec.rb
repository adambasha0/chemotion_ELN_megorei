# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::ActionReverter do
  let(:user) { create(:person) }
  let(:collection) { create(:collection, user: user) }
  let(:session) { AgentSession.create!(user: user, client_name: 'Claude Code') }
  let(:sample) { create(:sample, name: 'original', xref: { 'cas' => '50-00-0' }, creator: user) }

  let(:update_tool) do
    Class.new(Mcp::Tool) do
      tool 'update_sample', description: 'Update', read_only: false, input_schema: {}

      def call(arguments)
        sample = Sample.find(arguments['id'])
        sample.update!(arguments.except('id'))
        changed!(sample, :updated)
        {}
      end
    end
  end
  let(:create_tool) do
    Class.new(Mcp::Tool) do
      tool 'create_sample', description: 'Create', read_only: false, input_schema: {}

      def call(arguments)
        sample = FactoryBot.create(:sample, name: 'by agent', creator: user,
                                            collections: [Collection.find(arguments['collection_id'])])
        changed!(sample, :created)
        {}
      end
    end
  end
  let(:collection_tool) do
    Class.new(Mcp::Tool) do
      tool 'create_collection', description: 'Create', read_only: false, input_schema: {}

      def call(_arguments)
        changed!(Collection.create!(label: 'by agent', user: user), :created)
        {}
      end
    end
  end
  let(:add_tool) do
    Class.new(Mcp::Tool) do
      tool 'add_to_collection', description: 'Add', read_only: false, input_schema: {}

      def call(arguments)
        CollectionsSample.insert_in_collection([arguments['id']], [arguments['collection_id']])
        changed!(Sample.find(arguments['id']), :added_to_collection, collection_id: arguments['collection_id'])
        {}
      end
    end
  end

  before do
    comment_tool = Class.new(Mcp::Tool) do
      tool 'add_comment', description: 'Comment', read_only: false, input_schema: {}

      def call(arguments)
        comment = Comment.create!(commentable: Sample.find(arguments['id']), section: 'sample_header',
                                  content: 'check this', created_by: user.id)
        changed!(comment, :created)
        {}
      end
    end
    tools = [update_tool, create_tool, collection_tool, add_tool, comment_tool]
    allow(Mcp::Tools).to receive(:find) { |name| tools.find { |tool| tool.tool_name == name } }
  end

  def call_tool(name, arguments = {})
    Mcp::Server.new(user: user, session: session)
               .handle('jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/call',
                       'params' => { 'name' => name, 'arguments' => arguments })
    AgentAction.order(:id).last
  end

  def revert(action)
    described_class.new(action, user).call
  end

  def user_edit(record, attributes)
    Logidze.with_responsible!(user.id)
    record.class.find(record.id).update!(attributes)
  ensure
    Logidze.clear_responsible!
  end

  describe 'an updated record' do
    let(:action) { call_tool('update_sample', 'id' => sample.id, 'name' => 'by agent', 'xref' => { 'cas' => '1-1-1' }) }

    it 'restores the version before the action' do
      revert(action)
      expect(sample.reload).to have_attributes(name: 'original', xref: { 'cas' => '50-00-0' })
    end

    it 'reports the record as reverted' do
      expect(revert(action)).to eq [
        { 'type' => 'Sample', 'id' => sample.id, 'action' => 'updated', 'outcome' => 'reverted', 'message' => nil },
      ]
    end

    it 'marks the action reverted' do
      revert(action)
      expect(action.reload).to have_attributes(review_state: 'reverted', reverted_by_id: user.id,
                                               reverted_at: be_present, revert_report: be_present)
    end

    it 'records the revert in the history' do
      revert(action)
      meta = Sample.with_log_data.find(sample.id).log_data.current_version.data['m']
      expect(meta).to include('_r' => user.id, 'source' => 'agent_revert', 'agent_action_id' => action.id)
    end

    it 'skips a record it already reverted' do
      revert(action)
      expect(revert(action).first).to include('outcome' => 'skipped', 'message' => 'Already reverted')
    end

    context 'when the user changed it after the agent' do
      before do
        action
        user_edit(sample, name: 'by user')
      end

      it 'reports a conflict naming the user' do
        expect(revert(action).first).to include('outcome' => 'conflict', 'message' => include(user.name))
      end

      it 'changes nothing' do
        revert(action)
        expect(sample.reload).to have_attributes(name: 'by user', xref: { 'cas' => '1-1-1' })
      end

      it 'keeps the review state and stores the report' do
        revert(action)
        expect(action.reload).to have_attributes(review_state: 'unreviewed',
                                                 revert_report: [include('outcome' => 'conflict')])
      end
    end

    context 'when a later action of the session changed it too' do
      let!(:later) do
        action
        call_tool('update_sample', 'id' => sample.id, 'name' => 'later')
      end

      it 'restores the version before the earlier action' do
        revert(action)
        expect(sample.reload.name).to eq 'original'
      end

      it 'says it undid the later action' do
        expect(revert(action).first['message']).to eq "Also undid the later changes of action ##{later.id}"
      end

      it 'reverts newest first like a session revert' do
        [later, action].each { |each_action| revert(each_action) }
        expect([sample.reload.name, later.reload.review_state, action.reload.review_state])
          .to eq %w[original reverted reverted]
      end
    end

    context 'when the client keeps no session' do
      let(:token) { user.api_tokens.create!(name: 'agent') }

      def call_without_session(arguments, as: token)
        Mcp::Server.new(user: user, api_token: as)
                   .handle('jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/call',
                           'params' => { 'name' => 'update_sample', 'arguments' => arguments })
        AgentAction.order(:id).last
      end

      it 'reverts newest first across the actions of the same token' do
        first = call_without_session('id' => sample.id, 'name' => 'first')
        second = call_without_session('id' => sample.id, 'name' => 'second')

        [second, first].each { |each_action| revert(each_action) }

        expect([sample.reload.name, second.reload.review_state, first.reload.review_state])
          .to eq %w[original reverted reverted]
      end

      it 'treats a change through another token as a conflict' do
        first = call_without_session('id' => sample.id, 'name' => 'first')
        call_without_session({ 'id' => sample.id, 'name' => 'other' }, as: user.api_tokens.create!(name: 'other'))

        expect(revert(first).first).to include('outcome' => 'conflict')
      end
    end

    it 'treats a change by an agent of another session as a conflict' do
      action
      Mcp::Server.new(user: user, session: AgentSession.create!(user: user))
                 .handle('jsonrpc' => '2.0', 'id' => 2, 'method' => 'tools/call',
                         'params' => { 'name' => 'update_sample', 'arguments' => { 'id' => sample.id, 'name' => 'x' } })
      expect(revert(action).first).to include('outcome' => 'conflict', 'message' => include('another session'))
    end
  end

  describe 'a created element' do
    let(:action) { call_tool('create_sample', 'collection_id' => collection.id) }
    let(:created) { Sample.with_deleted.find(action.record_changes.first['id']) }

    it 'soft-deletes it' do
      revert(action)
      expect(created.deleted_at).to be_present
    end

    it 'removes it from the collection' do
      revert(action)
      expect(collection.samples).not_to include(created)
    end

    it 'reports a conflict when the user changed it since' do
      user_edit(created, name: 'kept by user')
      expect(revert(action).first).to include('outcome' => 'conflict')
    end

    it 'keeps an element the user changed' do
      user_edit(created, name: 'kept by user')
      revert(action)
      expect(created.reload.deleted_at).to be_nil
    end

    it 'keeps a sample used in a reaction' do
      create(:reaction, collections: [collection]).reactions_samples
                                                  .create!(sample: created, type: 'ReactionsReactantSample')
      expect(revert(action).first).to include('outcome' => 'conflict', 'message' => 'It is used in a reaction')
    end
  end

  describe 'a created comment' do
    let(:action) { call_tool('add_comment', 'id' => sample.id) }
    let(:comment) { Comment.find(action.record_changes.first['id']) }

    it 'deletes it' do
      comment
      expect(revert(action)).to eq [
        { 'type' => 'Comment', 'id' => comment.id, 'action' => 'created', 'outcome' => 'reverted', 'message' => nil },
      ]
      expect(Comment.exists?(comment.id)).to be false
    end

    it 'keeps a comment edited since, as a conflict' do
      comment.update!(content: 'edited', updated_at: 1.hour.from_now)

      expect(revert(action).first).to include('outcome' => 'conflict', 'message' => include('changed after'))
      expect(Comment.exists?(comment.id)).to be true
    end

    it 'skips a comment that is already gone' do
      comment.destroy!

      expect(revert(action).first).to include('outcome' => 'skipped', 'message' => 'The comment no longer exists')
    end
  end

  describe 'an element added to a collection' do
    let(:target) { create(:collection, user: user) }
    let(:action) { call_tool('add_to_collection', 'id' => sample.id, 'collection_id' => target.id) }

    it 'removes it from that collection' do
      revert(action)
      expect(target.samples).not_to include(sample)
    end

    it 'keeps its other memberships' do
      memberships = sample.collection_ids
      revert(action)
      expect(sample.reload.collection_ids).to match_array memberships
    end

    it 'skips it when it is no longer there' do
      action
      CollectionsSample.delete_in_collection([sample.id], [target.id])
      expect(revert(action).first).to include('outcome' => 'skipped', 'message' => 'It is no longer in the collection')
    end

    context 'when the user may not remove from that collection' do
      let(:target) { create(:collection, user: create(:person)) }

      it 'reports a conflict and keeps it there' do
        expect([revert(action).first['outcome'], target.samples.include?(sample)]).to eq ['conflict', true]
      end
    end
  end

  describe 'a created collection' do
    let(:action) { call_tool('create_collection') }
    let(:created) { Collection.with_deleted.find(action.record_changes.first['id']) }

    it 'deletes it when empty' do
      revert(action)
      expect(created.deleted_at).to be_present
    end

    it 'keeps it when it holds elements' do
      create(:sample, creator: user, collections: [created])
      expect(revert(action).first).to include('outcome' => 'conflict', 'message' => 'The collection is not empty')
    end
  end

  it 'deletes a created collection after the elements created in it' do
    both = Class.new(Mcp::Tool) do
      tool 'both', description: 'Both', read_only: false, input_schema: {}

      def call(_arguments)
        collection = changed!(Collection.create!(label: 'by agent', user: user), :created)
        changed!(FactoryBot.create(:sample, creator: user, collections: [collection]), :created)
        {}
      end
    end
    allow(Mcp::Tools).to receive(:find).with('both').and_return(both)
    action = call_tool('both')
    expect(revert(action).pluck('outcome')).to eq %w[reverted reverted]
  end

  it 'skips record types it cannot revert' do
    action = AgentAction.create!(user: user, tool_name: 'x', write: true, status: 'succeeded',
                                 record_changes: [{ 'type' => 'Attachment', 'id' => 1, 'action' => 'created' }])
    expect(revert(action).first).to include('outcome' => 'skipped')
  end
end
