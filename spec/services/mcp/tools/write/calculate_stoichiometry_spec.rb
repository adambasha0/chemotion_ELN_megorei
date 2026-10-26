# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Write::CalculateStoichiometry do
  subject(:tool) { described_class.new(user: user) }

  let(:user) { create(:person) }
  let(:collection) { create(:collection, user: user) }
  let(:reaction) { create(:reaction, creator: user, collections: [collection]) }

  # The numbers of the first case in spec/fixtures/mcp/stoichiometry.json, which the frontend computed.
  def add_material(type, weight, **attributes)
    sample = create(:sample, creator: user, collections: [collection], molarity_value: 0,
                             molecule: create(:molecule, molecular_weight: weight), **attributes)
    create(type, reaction: reaction, sample: sample, reference: type == :reactions_starting_material_sample)
  end

  def row(result, role)
    result[:materials].find { |material| material[:role] == role }
  end

  before do
    add_material(:reactions_starting_material_sample, 106.12194, target_amount_value: 1.06, purity: 0.99)
    add_material(:reactions_reactant_sample, 120.14852, target_amount_value: 0.01, target_amount_unit: 'mol')
    add_material(:reactions_solvent_sample, 46.06844, target_amount_value: 0.005, target_amount_unit: 'l',
                                                      density: 0.789)
    add_material(:reactions_product_sample, 208.2552, target_amount_value: 0, real_amount_value: 1.5,
                                                      real_amount_unit: 'g')
  end

  it 'computes an existing reaction as the reaction scheme does' do
    result = tool.call('reaction_id' => reaction.id)

    expect(row(result, 'reactant')).to include(moles: { value: 10.0, unit: 'mmol' }, equivalent: 1.01126)
    expect(row(result, 'solvent')).to include(volume: { value: 5.0, unit: 'ml' }, mass: { value: 3945.0, unit: 'mg' })
    expect(row(result, 'product')).to include(theoretical_yield: { value: 2059.36, unit: 'mg' },
                                              yield: { value: 0.728383, percent: 72.8383 })
  end

  it 'scales every amount with a new reference amount' do
    result = tool.call('reaction_id' => reaction.id, 'scale' => { 'value' => 20, 'unit' => 'mmol' })

    expect(result[:scale_factor]).to be_within(1e-6).of(2.022526)
    expect(row(result, 'reactant')[:moles][:value]).to be_within(1e-4).of(20.2253)
    expect(row(result, 'product')).not_to have_key(:yield)
  end

  it 'computes given materials, with amounts from equivalents and a warning for what is unknown' do
    result = tool.call('materials' => [
                         { 'role' => 'starting_material', 'smiles' => 'CCO', 'amount_value' => 2,
                           'amount_unit' => 'mmol', 'reference' => true },
                         { 'role' => 'reactant', 'smiles' => 'CC(=O)O', 'equivalent' => 1.5 },
                         { 'role' => 'solvent', 'smiles' => 'O', 'amount_value' => 5, 'amount_unit' => 'ml' },
                       ])

    expect(row(result, 'reactant')).to include(moles: { value: 3.0, unit: 'mmol' }, equivalent: 1.5)
    expect(row(result, 'solvent').slice(:volume, :moles)).to eq(volume: { value: 5.0, unit: 'ml' })
    expect(result[:warnings]).to include(a_string_including('a volume without density or molarity'))
  end

  it 'is read-only and writes nothing' do
    expect { tool.call('reaction_id' => reaction.id) }.not_to change(Sample, :count)
    expect(described_class.annotations[:readOnlyHint]).to be true
  end

  it 'asks for a reference material' do
    expect { tool.call('materials' => [{ 'role' => 'reactant', 'smiles' => 'CCO' }]) }
      .to raise_error(Mcp::ToolError, /mark one material reference: true/)
  end

  it 'refuses a reaction the user cannot read' do
    other = create(:reaction)

    expect { tool.call('reaction_id' => other.id) }.to raise_error(Mcp::ToolError, /not found or not readable/)
  end
end
