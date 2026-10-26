# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::ActionLogPresenter do
  include_context 'with mcp read tools'

  let(:reaction) { create(:reaction, creator: user, collections: [own_collection]) }

  def change_entries(changes)
    described_class.new(user).change_entries(changes)
  end

  it 'labels a comment by the element it is on and links to that element' do
    comment = create(:comment, user: user, commentable: reaction, section: 'reaction_header', content: 'x')

    entry = change_entries([{ 'type' => 'Comment', 'id' => comment.id, 'action' => 'created' }]).first

    expect(entry).to include(
      type: 'Comment', label: "on reaction #{reaction.short_label}", collection_id: own_collection.id,
      target_type: 'Reaction', target_id: reaction.id
    )
  end

  it 'gives no link for a comment on an element the user cannot read' do
    foreign = create(:reaction, collections: [foreign_collection])
    comment = create(:comment, user: other_user, commentable: foreign, section: 'reaction_header', content: 'x')

    entry = change_entries([{ 'type' => 'Comment', 'id' => comment.id, 'action' => 'created' }]).first

    expect(entry[:collection_id]).to be_nil
  end

  it 'falls back to the id for a comment that no longer exists' do
    entry = change_entries([{ 'type' => 'Comment', 'id' => 0, 'action' => 'created' }]).first

    expect(entry).to include(label: 'Comment 0', collection_id: nil)
    expect(entry).not_to have_key(:target_type)
  end
end
