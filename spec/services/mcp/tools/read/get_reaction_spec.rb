# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Read::GetReaction do
  include_context 'with mcp read tools'

  let(:reaction) do
    create(:reaction, name: 'Esterification', status: 'Successful', solvent: 'THF', creator: user,
                      collections: [own_collection])
  end
  let(:starting_material) { create(:sample, name: 'Acid', creator: user, collections: [own_collection]) }
  let(:product) { create(:sample, name: 'Ester', creator: user, collections: [own_collection]) }

  before do
    create(:reactions_starting_material_sample, reaction: reaction, sample: starting_material, equivalent: 1.0)
    create(:reactions_product_sample, reaction: reaction, sample: product, equivalent: 0.9)
  end

  it 'returns the reaction with its materials and their roles' do
    data = tool_data('get_reaction', 'id' => reaction.id)

    expect(data).to include(id: reaction.id, name: 'Esterification', status: 'Successful', solvent: 'THF',
                            description: 'I am description', observation: 'I am observation',
                            created_at: reaction.created_at.iso8601)
    expect(data[:materials]).to contain_exactly(
      include(id: starting_material.id, role: 'starting_material', equivalent: 1.0),
      include(id: product.id, role: 'product', equivalent: 0.9),
    )
  end

  describe 'permissions' do
    let(:foreign_reaction) { create(:reaction, creator: other_user, collections: [foreign_collection]) }

    it 'refuses a reaction of another user' do
      expect(tool_error('get_reaction', 'id' => foreign_reaction.id)).to include('not found or not readable')
    end

    it 'refuses a reaction shared with a restricted reaction detail level' do
      share(foreign_collection, reaction: 5)

      expect(tool_error('get_reaction', 'id' => foreign_reaction.id)).to include('restricted detail level (5 of 10)')
    end

    it 'withholds the materials when the sample detail level of the share is restricted' do
      create(:reactions_product_sample, reaction: foreign_reaction,
                                        sample: create(:sample, creator: other_user, collections: [foreign_collection]))
      share(foreign_collection, reaction: 10, sample: 5)

      data = tool_data('get_reaction', 'id' => foreign_reaction.id)

      expect(data).not_to have_key(:materials)
      expect(data[:materials_withheld]).to be_present
    end

    it 'refuses a reaction outside the collections a restricted agent token allows' do
      other = create(:collection, user: user)
      tool = described_class.new(user: user, permissions: restricted_to(other.id))

      expect { tool.call('id' => reaction.id) }.to raise_error(Mcp::ToolError, /not found or not readable/)
    end
  end
end
