# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Write::AddComment do
  include_context 'with mcp read tools'

  let(:reaction) { create(:reaction, creator: user, collections: [own_collection]) }
  let(:arguments) { { 'element_type' => 'reaction', 'id' => reaction.id, 'content' => 'Please add the yield.' } }

  def comment_count
    Comment.where(commentable: reaction).count
  end

  it 'adds a header comment as the user and reports it as created' do
    tool = described_class.new(user: user)

    result = tool.call(arguments)

    comment = Comment.find(result[:id])
    expect(comment).to have_attributes(
      content: 'Please add the yield.', section: 'reaction_header', created_by: user.id,
      submitter: user.name, commentable: reaction, status: 'Pending'
    )
    expect(tool.changes).to eq [{ type: 'Comment', id: comment.id, action: 'created' }]
  end

  it 'uses the header section of each element type' do
    { 'sample' => create(:sample, creator: user, collections: [own_collection]),
      'research_plan' => create(:research_plan, creator: user, collections: [own_collection]),
      'wellplate' => create(:wellplate, collections: [own_collection]) }.each do |type, element|
      result = described_class.new(user: user).call('element_type' => type, 'id' => element.id, 'content' => 'x')

      expect(Comment.find(result[:id]).section).to eq "#{type}_header"
    end
  end

  it 'accepts another section of the element' do
    result = described_class.new(user: user).call(arguments.merge('section' => 'analyses'))

    expect(Comment.find(result[:id]).section).to eq 'reaction_analyses'
  end

  it 'rejects a section of another element type and writes nothing' do
    expect { described_class.new(user: user).call(arguments.merge('section' => 'designer')) }
      .to raise_error(Mcp::ToolError, /section: must be header or one of/)
      .and(not_change(Comment, :count))
  end

  it 'gives the reaction link in the result' do
    data = tool_data('add_comment', arguments)

    expect(data[:element]).to include(type: 'reaction', id: reaction.id, url: include("/reaction/#{reaction.id}"))
  end

  it 'notifies the other users of the collection' do
    share(own_collection, with: other_user)
    allow(Message).to receive(:create_msg_notification)

    described_class.new(user: user).call(arguments)

    expect(Message).to have_received(:create_msg_notification)
      .with(include(channel_subject: Channel::COMMENT_ON_MY_COLLECTION, message_to: [other_user.id]))
  end

  describe 'permissions' do
    let(:foreign_reaction) { create(:reaction, creator: other_user, collections: [foreign_collection]) }

    it 'refuses an element the user cannot read' do
      expect(tool_error('add_comment', arguments.merge('id' => foreign_reaction.id)))
        .to eq "Reaction #{foreign_reaction.id} not found or not writable"
    end

    it 'refuses a read-only share' do
      share(foreign_collection)

      expect(tool_error('add_comment', arguments.merge('id' => foreign_reaction.id))).to include('not writable')
      expect(Comment.count).to eq 0
    end

    it 'allows a share with write permission' do
      share(foreign_collection, permission: 1)

      expect { tool_data('add_comment', arguments.merge('id' => foreign_reaction.id)) }.to change(Comment, :count).by(1)
    end

    it 'refuses a collection the agent token may not write' do
      allow(Mcp::Permissions).to receive(:for_token).and_return(restricted_to(own_collection.id))
      allow_any_instance_of(Mcp::Permissions).to receive(:element_writable?).and_return(false) # rubocop:disable RSpec/AnyInstance

      expect(tool_error('add_comment', arguments, as: Mcp::Server.new(user: user))).to include('not writable')
    end
  end

  it 'requires content and a known element type' do
    error = tool_error('add_comment', 'element_type' => 'screen', 'id' => reaction.id)

    expect(error).to include('content: is required', 'element_type: must be one of')
  end

  it 'only proposes in propose mode and writes once the user approves' do
    config = { access: 'write', collections: { mode: 'all' }, write_mode: 'propose' }
    token = user.api_tokens.create!(name: 'agent', agent_permissions: config)
    proposal = tool_data('add_comment', arguments, as: Mcp::Server.new(user: user, api_token: token))

    expect([proposal[:status], comment_count]).to eq ['pending_approval', 0]
    Mcp::ProposalApprover.new(AgentAction.find(proposal[:action_id]), user).call
    expect(comment_count).to eq 1
  end

  it 'is a write tool recommended for auto approval' do
    expect([described_class.annotations[:readOnlyHint], Mcp::ApprovalPolicy.recommended('add_comment')])
      .to eq [false, 'auto']
  end
end
