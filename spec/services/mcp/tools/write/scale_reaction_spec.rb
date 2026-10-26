# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Write::ScaleReaction do
  subject(:tool) { described_class.new(user: user) }

  let(:user) { create(:person) }
  let(:collection) { create(:collection, user: user) }
  let(:stock) { sample(1.0, 'g', name: 'Stock', molecule: create(:molecule, molecular_weight: 100.0)) }
  let!(:original) do
    create(:reaction, creator: user, collections: [collection], name: 'Aldol').tap do |reaction|
      link(:reactions_starting_material_sample, reaction, sample(1.0, 'g', parent: stock), reference: true)
      link(:reactions_reactant_sample, reaction, sample(0.02, 'mol'), equivalent: 2.0)
      link(:reactions_product_sample, reaction, sample(0, 'g', real_amount_value: 0.5, real_amount_unit: 'g'))
    end
  end

  def sample(value, unit, **attributes)
    create(:sample, creator: user, collections: [collection], molarity_value: 0, target_amount_value: value,
                    target_amount_unit: unit, **attributes)
  end

  def link(type, reaction, sample, **attributes)
    create(type, reaction: reaction, sample: sample, **attributes)
  end

  def material(reaction, type)
    reaction.reactions_samples.find_by!(type: "Reactions#{type}Sample")
  end

  it 'previews the scaled amounts and writes nothing' do
    arguments = { 'reaction_id' => original.id, 'collection_id' => collection.id, 'factor' => 2, 'dry_run' => true }
    result = nil
    expect { result = tool.call(arguments) }.to not_change(Reaction, :count).and(not_change(Sample, :count))

    expect(result[:materials].first).to include(mass: { value: 2000.0, unit: 'mg' },
                                                source: include(action: 'split of', sample_id: stock.id))
    expect(tool.changes).to be_empty
  end

  it 'creates a scaled copy with new splits of the same sources and leaves the original as it is' do
    scaled = Reaction.find(tool.call('reaction_id' => original.id, 'collection_id' => collection.id,
                                     'factor' => 2)[:id])

    expect(scaled).to have_attributes(name: 'Aldol (scaled ×2)', origin: include('id' => original.id))
    expect(material(scaled, 'StartingMaterial').sample)
      .to have_attributes(parent_id: stock.id, target_amount_value: 2.0, target_amount_unit: 'g')
    expect(material(original, 'StartingMaterial').sample.target_amount_value).to eq 1.0
  end

  it 'copies a material without a source, keeps equivalents and leaves products without amounts' do
    scaled = Reaction.find(tool.call('reaction_id' => original.id, 'collection_id' => collection.id,
                                     'factor' => 2)[:id])

    expect(material(scaled, 'Reactant')).to have_attributes(
      equivalent: 2.0, sample: have_attributes(parent_id: nil, target_amount_value: 0.04, target_amount_unit: 'mol'),
    )
    expect(material(scaled, 'Product').sample)
      .to have_attributes(name: "#{scaled.short_label}-A", target_amount_value: nil, real_amount_value: nil)
  end

  it 'reports the new reaction and its samples, and nothing of the original' do
    result = tool.call('reaction_id' => original.id, 'collection_id' => collection.id, 'factor' => 2)

    sample_ids = Reaction.find(result[:id]).reactions_samples.pluck(:sample_id)
    expect(tool.changes).to match_array(
      [{ type: 'Reaction', id: result[:id], action: 'created' }] +
      sample_ids.map { |id| { type: 'Sample', id: id, action: 'created' } },
    )
  end

  it 'takes the factor from a target amount of the reference' do
    result = tool.call('reaction_id' => original.id, 'collection_id' => collection.id,
                       'target' => { 'value' => 500, 'unit' => 'mg' })

    expect(result).to include(factor: 0.5, name: 'Aldol (scaled ×0.5)')
  end

  it 'leaves nothing behind when its transaction is rolled back, as a proposal preview does' do
    result = nil
    expect do
      ActiveRecord::Base.transaction(requires_new: true) do
        result = tool.call('reaction_id' => original.id, 'collection_id' => collection.id, 'factor' => 3)
        raise ActiveRecord::Rollback
      end
    end.to not_change(Reaction, :count).and(not_change(Sample, :count))
    expect(result).to include(name: 'Aldol (scaled ×3)')
  end

  it 'refuses a reaction with a gas-phase material' do
    material(original, 'Reactant').update!(gas_type: 'feedstock')

    expect { tool.call('reaction_id' => original.id, 'collection_id' => collection.id, 'factor' => 2) }
      .to raise_error(Mcp::ToolError, /cannot be scaled here: .* is a gas-phase material/)
  end

  describe 'permissions' do
    it 'refuses a collection the user cannot write to and writes nothing' do
      foreign = create(:collection)

      expect { tool.call('reaction_id' => original.id, 'collection_id' => foreign.id, 'factor' => 2) }
        .to raise_error(Mcp::ToolError, /not found or not writable/)
        .and(not_change(Reaction, :count))
    end

    it 'refuses a collection the agent token may not write to' do
      permissions = Class.new(Mcp::Permissions) do
        def collection_writable?(_collection)
          false
        end
      end.new(nil)
      restricted = described_class.new(user: user, permissions: permissions)

      expect { restricted.call('reaction_id' => original.id, 'collection_id' => collection.id, 'factor' => 2) }
        .to raise_error(Mcp::ToolError, /not writable/)
        .and(not_change(Reaction, :count))
    end
  end
end
