# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Write::AddElementsToCollection do
  subject(:tool) { described_class.new(user: user) }

  let(:user) { create(:person) }
  let(:source) { create(:collection, user: user) }
  let(:target) { create(:collection, user: user) }
  let!(:samples) { create_list(:sample, 2, creator: user, collections: [source]) }

  def call_tool(arguments)
    Mcp::Server.new(user: user).handle(
      'jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/call',
      'params' => { 'name' => 'add_elements_to_collection', 'arguments' => arguments }
    )[:result]
  end

  it 'adds the samples and keeps them in their collection' do
    result = call_tool('collection_id' => target.id, 'element_type' => 'sample', 'ids' => samples.map(&:id))

    expect(result).to include(isError: false, structuredContent: include(added_ids: match_array(samples.map(&:id))))
    expect(samples.map { |sample| sample.reload.collections.ids.sort }).to all(eq [source.id, target.id].sort)
  end

  it 'reports only elements that were not in the collection yet' do
    CollectionsSample.create!(sample: samples.first, collection: target)
    result = tool.call('collection_id' => target.id, 'element_type' => 'sample', 'ids' => samples.map(&:id))

    expect(result).to include(added_ids: [samples.last.id], already_present_ids: [samples.first.id])
    expect(tool.changes).to eq [
      { type: 'Sample', id: samples.last.id, action: 'added_to_collection', collection_id: target.id },
    ]
  end

  it 'adds a reaction together with its samples and reports both' do
    reaction = create(:reaction, creator: user, collections: [source])
    create(:reactions_product_sample, reaction: reaction, sample: samples.first)
    tool.call('collection_id' => target.id, 'element_type' => 'reaction', 'ids' => [reaction.id])

    expect(target.reload.reactions).to eq [reaction]
    expect(tool.changes).to contain_exactly(
      { type: 'Reaction', id: reaction.id, action: 'added_to_collection', collection_id: target.id },
      { type: 'Sample', id: samples.first.id, action: 'added_to_collection', collection_id: target.id },
    )
  end

  it 'leaves out reaction samples that were already in the collection' do
    reaction = create(:reaction, creator: user, collections: [source])
    samples.each { |sample| create(:reactions_product_sample, reaction: reaction, sample: sample) }
    CollectionsSample.create!(sample: samples.first, collection: target)
    tool.call('collection_id' => target.id, 'element_type' => 'reaction', 'ids' => [reaction.id])

    expect(tool.changes.map { |change| [change[:type], change[:id]] })
      .to contain_exactly(['Reaction', reaction.id], ['Sample', samples.last.id])
  end

  describe 'permissions' do
    it 'refuses a target collection shared without add permission' do
      shared = create(:collection, user: create(:person))
      create(:collection_share, collection: shared, shared_with: user,
                                permission_level: CollectionShare.permission_level(:edit_elements))

      expect { tool.call('collection_id' => shared.id, 'element_type' => 'sample', 'ids' => samples.map(&:id)) }
        .to raise_error(Mcp::ToolError, /not found or not writable/)
        .and(not_change(CollectionsSample, :count))
    end

    it 'refuses elements the user cannot read and adds none of the batch' do
      ids = [samples.first.id, create(:sample).id]

      expect { tool.call('collection_id' => target.id, 'element_type' => 'sample', 'ids' => ids) }
        .to raise_error(Mcp::ToolError, /Sample #{ids.last} not found or not readable/)
        .and(not_change(CollectionsSample, :count))
    end

    it 'refuses elements the agent token may not read' do
      permissions = Class.new(Mcp::Permissions) do
        def element_readable?(_element)
          false
        end
      end.new(nil)
      restricted = described_class.new(user: user, permissions: permissions)

      expect { restricted.call('collection_id' => target.id, 'element_type' => 'sample', 'ids' => samples.map(&:id)) }
        .to raise_error(Mcp::ToolError, /not readable/)
    end
  end
end
