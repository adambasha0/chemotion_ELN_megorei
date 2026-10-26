# frozen_string_literal: true

require 'rails_helper'
require_relative 'support/doe_fixtures'

RSpec.describe Mcp::Tools::Doe::CreateVariationScreen do
  include_context 'with mcp doe fixtures'

  let(:factors) { [{ 'parameter' => 'temperature' }, equivalents_factor] }
  let(:runs) do
    [{ 'run' => 2, 'std' => 1, 'temperature (°C)' => 25, equivalent_key => 1.0 },
     { 'run' => 1, 'std' => 2, 'temperature (°C)' => 60, equivalent_key => 1.5 }]
  end

  def arguments(extra = {})
    { 'reaction_id' => aldol.id, 'name' => 'Screen A', 'factors' => factors, 'runs' => runs }.merge(extra)
  end

  def screen(extra = {})
    tool_data('create_variation_screen', arguments(extra))
  end

  def stored
    aldol.reload.variations
  end

  it 'appends one row per run in run order, with the run in its notes' do
    screen

    expect(stored.map { |row| [row['id'], row.dig('metadata', 'notes'), row.dig('properties', 'temperature')] })
      .to eq [[1, 'Screen A: run 1 of 2, std 2', { 'value' => 60.0, 'unit' => '°C' }],
              [2, 'Screen A: run 2 of 2, std 1', { 'value' => 25.0, 'unit' => '°C' }]]
    expect(stored.pluck('uuid')).to all(be_present)
  end

  it 'sets mass, amount and volume from the equivalent as the Variations tab does' do
    screen
    row = stored.first
    reference = row.dig('startingMaterials', benzaldehyde.id.to_s)
    cell = row.dig('reactants', acetophenone.id.to_s)

    expect(cell_mol(reference)).to be_within(1e-12).of(1.06 * 0.99 / benzaldehyde.molecule.molecular_weight)
    expect(cell_mol(cell)).to be_within(1e-12).of(1.5 * cell_mol(reference))
    expect([cell.dig('amount', 'value'), cell.dig('equivalent', 'value')])
      .to match([a_value_within(1e-12).of(cell_mol(cell)), 1.5])
  end

  it "starts from the reaction's own duration and solvent and leaves the product empty" do
    screen
    row = stored.first

    expect(row.dig('properties', 'duration')).to eq('value' => 43_200.0, 'unit' => 'Second(s)')
    expect(row.dig('solvents', ethanol.id.to_s, 'volume', 'value')).to eq 0.005
    expect(row.dig('products', chalcone.id.to_s).except('aux').values.pluck('value')).to all(be_nil)
  end

  it 'returns the rows as stored, read back through the factor columns' do
    data = screen

    expect(data[:rows].first.transform_keys(&:to_s)).to include(
      'variation_id' => 1, 'label' => "#{aldol.short_label}-1", 'temperature (°C)' => 60.0, equivalent_key => 1.5,
    )
    expect(data[:factors].pluck(:column)).to eq ['properties.temperature', "reactants.#{acetophenone.id}.equivalent"]
  end

  it 'keeps existing rows and adds the columns the screen needs to them' do
    aldol.update!(variations: [{ 'id' => 1, 'properties' => { 'temperature' => { 'value' => 30, 'unit' => '°C' } },
                                 'metadata' => {}, 'segments' => {}, 'startingMaterials' => {}, 'reactants' => {},
                                 'solvents' => {}, 'products' => {} }])
    uuid = aldol.reload.variations.first['uuid']
    data = screen
    existing = stored.first

    expect([stored.pluck('id'), existing['uuid'], existing['metadata']]).to eq [[1, 2, 3], uuid, { 'notes' => '' }]
    # The reaction's own ratio of acetophenone (10 mmol) to benzaldehyde (1.06 g at 99 %).
    expect(existing.dig('reactants', acetophenone.id.to_s, 'equivalent', 'value')).to be_within(1e-6).of(1.011263)
    expect(data[:columns_added_to_existing_rows]).to include("reactants.#{acetophenone.id}", 'metadata.notes')
  end

  it 'previews the rows without writing them' do
    data = screen('dry_run' => true)

    expect([data[:dry_run], data[:rows_added], stored]).to eq [true, 2, []]
  end

  it 'reports the reaction as updated, so the action can be reverted' do
    tool = described_class.new(user: user)
    tool.call(arguments)

    expect(tool.changes).to eq [{ type: 'Reaction', id: aldol.id, action: 'updated' }]
  end

  it 'only proposes in propose mode and writes once the user approves' do
    config = { access: 'write', collections: { mode: 'all' }, write_mode: 'propose' }
    token = user.api_tokens.create!(name: 'agent', agent_permissions: config)
    proposal = tool_data('create_variation_screen', arguments, as: Mcp::Server.new(user: user, api_token: token))

    expect([proposal[:status], stored]).to eq ['pending_approval', []]
    Mcp::ProposalApprover.new(AgentAction.find(proposal[:action_id]), user).call
    expect(stored.size).to eq 2
  end

  it 'refuses runs with a missing, unknown or negative value and writes nothing' do
    bad = [{ 'run' => 1, 'temperature (°C)' => 25 }, { 'run' => 2, 'temperature (°C)' => 25, equivalent_key => -1,
                                                       'pressure' => 2 }]

    expect(tool_error('create_variation_screen', arguments('runs' => bad))).to include(
      "runs[0].#{equivalent_key}: is required", "runs[1].#{equivalent_key}: must not be negative",
      'runs[1].pressure: unknown field'
    )
    expect(stored).to be_empty
  end

  it 'needs write access to the reaction' do
    foreign = reaction_with(collection: foreign_collection, creator: other_user)
    share(foreign_collection)

    expect(tool_error('create_variation_screen', arguments('reaction_id' => foreign.id, 'factors' => factors.first(1),
                                                           'runs' => [{ 'temperature (°C)' => 20 }])))
      .to include('No write access')
  end
end
