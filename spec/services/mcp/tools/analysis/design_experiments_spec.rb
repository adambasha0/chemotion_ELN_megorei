# frozen_string_literal: true

require 'rails_helper'
require_relative '../doe/support/doe_fixtures'

RSpec.describe Mcp::Tools::Analysis::DesignExperiments do
  include_context 'with mcp doe fixtures'

  let(:two_levels) do
    [{ 'parameter' => 'temperature', 'levels' => [25, 60] }, equivalents_factor.merge('levels' => [1.0, 1.5]),
     { 'parameter' => 'duration', 'range' => { 'min' => 2, 'max' => 12 } },
     { 'parameter' => 'volume', 'material_id' => ethanol.id, 'levels' => [3, 8] }]
  end

  # String keys, as the run columns are factor names with units.
  def design(arguments)
    result = call_tool('design_experiments', { 'reaction_id' => aldol.id }.merge(arguments))
    raise result[:content].first[:text] if result[:isError]

    JSON.parse(result[:content].first[:text])
  end

  def error(arguments)
    tool_error('design_experiments', { 'reaction_id' => aldol.id }.merge(arguments))
  end

  describe 'fractional_factorial' do
    let(:plan) { design('design' => 'fractional_factorial', 'factors' => two_levels) }

    it 'takes the smallest fraction of resolution IV and reports its aliases' do
      expect(plan['design']).to include(
        'name' => '2^(4-1)', 'runs' => 8, 'resolution' => 'IV', 'generators' => ['D = ABC'],
        'defining_relation' => 'I = ABCD', 'aliases' => ['AB = CD', 'AC = BD', 'BC = AD']
      )
      expect(plan['design']['letters']).to eq('A' => 'temperature (°C)', 'B' => equivalent_key,
                                              'C' => 'duration (h)', 'D' => "ethanol [#{ethanol.id}] volume (ml)")
    end

    it 'covers every factor balanced and orthogonally' do
      expect(plan['coverage']).to eq('max_abs_correlation' => 0.0, 'balanced' => true)
      expect(plan['runs'].pluck('temperature (°C)').tally).to eq(25.0 => 4, 60.0 => 4)
    end

    it 'takes a smaller fraction when a lower resolution is accepted' do
      three = two_levels.first(3)

      expect(design('design' => 'fractional_factorial', 'factors' => three, 'min_resolution' => 3)['design'])
        .to include('runs' => 4, 'resolution' => 'III', 'aliases' => include('A = BC'))
    end
  end

  it 'randomizes the run order with the seed and keeps the standard order' do
    first = design('design' => 'full_factorial', 'factors' => two_levels.first(3))

    expect([first['runs'].pluck('run'), first['runs'].pluck('std').sort]).to eq [(1..8).to_a, (1..8).to_a]
    expect(design('design' => 'full_factorial', 'factors' => two_levels.first(3))['runs']).to eq first['runs']
    expect(design('design' => 'full_factorial', 'factors' => two_levels.first(3), 'seed' => 2)['runs'].pluck('std'))
      .not_to eq first['runs'].pluck('std')
  end

  it 'adds replicates and center points at the middle of every range' do
    plan = design('design' => 'full_factorial', 'factors' => two_levels.first(2), 'replicates' => 2,
                  'center_points' => 2)
    centers = plan['runs'].select { |run| run['point'] == 'center' }

    expect(plan['design']).to include('runs' => 10, 'base_runs' => 4, 'replicates' => 2, 'center_points' => 2)
    expect(centers.map { |run| run.values_at('temperature (°C)', equivalent_key) }).to eq [[42.5, 1.25]] * 2
  end

  it 'refuses a design with more runs than max_runs' do
    factors = [{ 'parameter' => 'temperature', 'levels' => [20, 40, 60, 80] }, equivalents_factor.merge(
      'range' => { 'min' => 1, 'max' => 2 }, 'n_levels' => 5,
    )]

    expect(error('design' => 'full_factorial', 'factors' => factors))
      .to include('needs 20 runs', 'more than max_runs 16')
  end

  it 'samples the ranges as a seeded latin hypercube' do
    plan = design('design' => 'latin_hypercube', 'runs' => 10, 'factors' => two_levels.first(3))
    strata = plan['runs'].map { |run| ((run['duration (h)'] - 2) / 10 * 10).floor }

    expect(plan['design']).to include('runs' => 10, 'strata' => 10)
    expect(strata).to match_array((0..9).to_a)
    expect(plan['coverage']['min_distance_unit_cube']).to be > 0
  end

  it "varies one factor at a time from the reaction's own values" do
    factors = [{ 'parameter' => 'temperature', 'levels' => [0, 25, 50] }, equivalents_factor.merge('levels' => [1, 2])]
    plan = design('design' => 'one_factor_at_a_time', 'factors' => factors)

    expect(plan['design']['baseline']).to eq('temperature (°C)' => 25.0, equivalent_key => 1.0)
    expect(plan['runs'].sort_by { |run| run['std'] }.map { |run| run.values_at('temperature (°C)', equivalent_key) })
      .to eq [[25.0, 1.0], [0.0, 1.0], [50.0, 1.0], [25.0, 2.0]]
  end

  it 'maps every factor to its variations-table column' do
    factors = design('design' => 'full_factorial', 'factors' => two_levels.first(2))['factors']

    expect(factors.map { |factor| factor.slice('key', 'column', 'current') }).to eq [
      { 'key' => 'temperature (°C)', 'column' => 'properties.temperature', 'current' => 25.0 },
      { 'key' => equivalent_key, 'column' => "reactants.#{acetophenone.id}.equivalent", 'current' => 1.0 },
    ]
  end

  describe 'feasibility' do
    it 'warns about temperatures above the boiling point of the solvent' do
      factors = [{ 'parameter' => 'temperature', 'levels' => [25, 90] }]

      expect(design('design' => 'full_factorial', 'factors' => factors)['warnings']).to eq [
        'temperature (°C): 1 of 2 runs are above the boiling point of ethanol (78.4 °C, literature value at 1 atm); ' \
        'they need reflux or a sealed vessel',
      ]
    end

    it 'takes the boiling point entered for the solvent first' do
      ethanol.update!(boiling_point: 70.0..70.0)
      factors = [{ 'parameter' => 'temperature', 'levels' => [25, 75] }]

      expect(design('design' => 'full_factorial', 'factors' => factors)['warnings'].first)
        .to include('ethanol (70.0 °C, entered for the sample)')
    end

    it 'warns about amounts far from the reaction and refuses negative ones' do
      factors = [{ 'parameter' => 'amount', 'material_id' => benzaldehyde.id, 'levels' => [5, 200] }]

      expect(design('design' => 'full_factorial', 'factors' => factors)['warnings'])
        .to eq ["benzaldehyde [#{benzaldehyde.id}] amount (mmol): 1 of 2 runs differ more than tenfold from the " \
                "reaction's 9.889 mmol"]
      expect(error('design' => 'full_factorial', 'factors' => [equivalents_factor.merge('levels' => [-1, 1])]))
        .to include("#{equivalent_key} -1.0: must not be negative")
    end
  end

  it 'refuses factors the variations table cannot hold' do
    factors = [{ 'parameter' => 'equivalents', 'material_id' => benzaldehyde.id, 'levels' => [1, 2] },
               { 'parameter' => 'amount', 'material_id' => chalcone.id, 'levels' => [1, 2] }]

    expect(error('design' => 'full_factorial', 'factors' => factors))
      .to include('benzaldehyde is the reference material', 'chalcone is a product')
  end

  it 'refuses a reaction whose materials are shared with a restricted detail level' do
    foreign = reaction_with(collection: foreign_collection, creator: other_user,
                            materials: { starting_material: [[sample_for('CCO', collection: foreign_collection,
                                                                                creator: other_user), 1.0]] })
    share(foreign_collection, sample: 5)

    expect(tool_error('design_experiments', 'reaction_id' => foreign.id, 'design' => 'full_factorial',
                                            'factors' => [{ 'parameter' => 'temperature', 'levels' => [1, 2] }]))
      .to include('restricted detail level')
  end
end
