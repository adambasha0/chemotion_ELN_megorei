# frozen_string_literal: true

require 'rails_helper'

# An agent sees an earlier call only while it may read every record the call names (Mcp::Tools::Read::LogVisibility),
# through both tools that read the log.
RSpec.describe Mcp::Tools::Read::LogVisibility do
  include_context 'with mcp read tools'

  let(:other_collection) { create(:collection, user: user, label: 'Other project') }
  let(:in_scope) { create(:sample, short_label: 'S-1', creator: user, collections: [own_collection]) }
  let(:out_of_scope) { create(:sample, short_label: 'S-2', creator: user, collections: [other_collection]) }
  let(:config) do
    { access: 'write', collections: { mode: 'selected', items: [{ id: own_collection.id, access: 'write' }] } }
  end
  let(:token) { user.api_tokens.create!(name: 'agent', agent_permissions: config) }
  let(:agent) { Mcp::Server.new(user: user, api_token: token) }

  def action(**attributes)
    defaults = { user: user, api_token: token, tool_name: 'get_sample', status: 'succeeded' }
    AgentAction.create!(defaults.merge(attributes))
  end

  def changed(type, id, change = 'updated')
    action(tool_name: 'update_sample', write: true,
           record_changes: [{ 'type' => type, 'id' => id, 'action' => change }])
  end

  def scoped_to(*collections)
    items = collections.map { |collection| { id: collection.id, access: 'write' } }
    token.update!(agent_permissions: config.merge(collections: { mode: 'selected', items: items }))
    Mcp::Server.new(user: user, api_token: token.reload)
  end

  # An empty result leaves out hits.
  def visible(as: agent)
    tool_data('search_agent_activity', {}, as: as).fetch(:hits, []).pluck(:action_id)
  end

  def analysis_on(sample)
    create(:analysis_container, parent: sample.container.children.find_by(container_type: 'analyses'))
  end

  it 'hides calls that changed or named records outside the current scope, and keeps calls naming none' do
    kept = [action(arguments: { 'id' => in_scope.id }), changed('Sample', in_scope.id),
            action(tool_name: 'search_text', arguments: { 'query' => 'aspirin' }),
            action(tool_name: 'list_elements', arguments: { 'collection_id' => own_collection.id })]
    action(arguments: { 'id' => out_of_scope.id })
    changed('Sample', out_of_scope.id)
    action(tool_name: 'list_elements', arguments: { 'collection_id' => other_collection.id })
    action(status: 'failed', error: 'No read access', arguments: { 'id' => out_of_scope.id })
    expect(visible).to match_array(kept.map(&:id))
  end

  it 'places a molecule by the samples that use it, as get_structure_image does' do
    image_of = ->(sample) { { 'element_type' => 'molecule', 'id' => sample.molecule_id } }
    kept = action(tool_name: 'get_structure_image', arguments: image_of.call(in_scope))
    action(tool_name: 'get_structure_image', arguments: image_of.call(out_of_scope))
    expect(visible).to eq [kept.id]
  end

  it 'places analyses, files and comments by the element they are on' do
    kept = changed('Container', analysis_on(in_scope).id)
    dataset = create(:container, container_type: 'dataset', parent: analysis_on(out_of_scope))
    changed('Attachment', create(:attachment, attachable: dataset).id)
    comment = create(:comment, user: user, commentable: out_of_scope, section: 'sample_properties', content: 'ok')
    changed('Comment', comment.id)
    expect(visible).to eq [kept.id]
  end

  it 'places a material row by its reaction and its sample' do
    reaction = create(:reaction, creator: user, collections: [own_collection])
    row = create(:reactions_starting_material_sample, reaction: reaction, sample: in_scope, reference: true)
    kept = action(tool_name: 'update_sample', write: true, arguments: { 'id' => in_scope.id },
                  record_changes: [{ 'type' => 'Sample', 'id' => in_scope.id, 'action' => 'updated' },
                                   { 'type' => 'ReactionsSample', 'id' => row.id, 'action' => 'updated' }])
    foreign = create(:reactions_reactant_sample, reaction: reaction, sample: out_of_scope)
    # Linking a material adds its sample to the reaction's collections.
    CollectionsSample.where(sample: out_of_scope, collection: own_collection).delete_all
    changed('ReactionsSample', foreign.id)
    expect(visible).to eq [kept.id]
  end

  it 'lets get_action_status follow a proposal that recomputes a material row' do
    reaction = create(:reaction, creator: user, collections: [own_collection])
    row = create(:reactions_starting_material_sample, reaction: reaction, sample: in_scope, reference: true)
    preview = { 'changes' => [{ 'type' => 'ReactionsSample', 'id' => row.id, 'action' => 'updated' }] }
    proposal = action(tool_name: 'update_sample', write: true, status: 'pending', expires_at: 1.day.from_now,
                      arguments: { 'id' => in_scope.id }, proposal_preview: preview)
    expect(tool_data('get_action_status', { 'action_id' => proposal.id }, as: agent)).to include(status: 'pending')
  end

  it 'keeps a call whose created record is gone, but not a call that changed a record that is gone' do
    created = action(tool_name: 'create_samples', write: true, arguments: { 'collection_id' => own_collection.id },
                     record_changes: [{ 'type' => 'Sample', 'id' => 0x7fffffff, 'action' => 'created' }])
    changed('Sample', 0x7ffffffe)
    proposed = { 'type' => 'Sample', 'id' => 0x7ffffffd, 'action' => 'created', 'collection_id' => own_collection.id }
    rejected = action(tool_name: 'create_samples', write: true, status: 'rejected',
                      proposal_preview: { 'changes' => [proposed] })
    expect(visible).to contain_exactly(created.id, rejected.id)
  end

  it 'hides a call naming something it cannot place' do
    action(arguments: { 'wellplate_id' => 1 })
    action(tool_name: 'add_comment', arguments: { 'element_type' => 'screen', 'id' => 1 })
    expect(visible).to eq []
  end

  it 'hides a record shared at a restricted detail level, as the read tools do' do
    calls = [0, 10].map do |level|
      shared = create(:collection, user: other_user)
      share(shared, sample: level)
      action(arguments: { 'id' => create(:sample, creator: other_user, collections: [shared]).id })
    end
    expect(visible(as: server)).to eq [calls.last.id]
  end

  it 'follows a narrowed token: calls made before lose the collections it no longer has' do
    call = changed('Sample', out_of_scope.id)
    status = { 'action_id' => call.id }
    expect(tool_data('get_action_status', status, as: scoped_to(own_collection, other_collection)))
      .to include(action_id: call.id)
    expect(tool_error('get_action_status', status, as: scoped_to(own_collection))).to eq "Action #{call.id} not found"
  end

  it 'pages past hidden calls' do
    first = action
    changed('Sample', out_of_scope.id)
    second = action
    changed('Sample', out_of_scope.id)
    page = tool_data('search_agent_activity', { 'limit' => 1 }, as: agent)
    expect([page[:hits].pluck(:action_id), page[:next_before_id]]).to eq [[second.id], second.id]
    expect(tool_data('search_agent_activity', { 'before_id' => second.id }, as: agent)[:hits].pluck(:action_id))
      .to eq [first.id]
  end
end
