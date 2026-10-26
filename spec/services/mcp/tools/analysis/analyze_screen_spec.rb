# frozen_string_literal: true

require 'rails_helper'
require_relative '../doe/support/doe_fixtures'

RSpec.describe Mcp::Tools::Analysis::AnalyzeScreen do
  include_context 'with mcp doe fixtures'

  let(:factors) do
    [{ 'parameter' => 'temperature', 'levels' => [25, 60] }, equivalents_factor.merge('levels' => [1.0, 1.5]),
     { 'parameter' => 'duration', 'levels' => [2, 12] }]
  end
  let(:noise) { [0.8, -1.1, 0.4, -0.3, 1.2, -0.9, 0.2, -0.5, 0.6, -0.2, 0.1] }

  # A 2^3 screen with three center points, run with yields of 60 + 12 T + 5 E + 3 D - 4 T E (coded) plus noise.
  before do
    plan = JSON.parse(tool_data('design_experiments', 'reaction_id' => aldol.id, 'design' => 'full_factorial',
                                                      'factors' => factors, 'center_points' => 3).to_json)
    tool_data('create_variation_screen', 'reaction_id' => aldol.id, 'name' => 'S1', 'factors' => plan['factors'],
                                         'runs' => plan['runs'])
    aldol.update!(variations: aldol.reload.variations.each_with_index.map { |row, index| run!(row, noise[index]) })
  end

  def run!(row, noise)
    product = row.dig('products', chalcone.id.to_s)
    product['yield'] = { 'value' => true_yield(row) + noise, 'unit' => '%' }
    product['mass'] = { 'value' => 0.5, 'unit' => 'g' }
    row
  end

  def true_yield(row)
    t = (row.dig('properties', 'temperature', 'value') - 42.5) / 17.5
    e = (row.dig('reactants', acetophenone.id.to_s, 'equivalent', 'value') - 1.25) / 0.25
    d = ((row.dig('properties', 'duration', 'value') / 3600.0) - 7) / 5
    60 + (12 * t) + (5 * e) + (3 * d) - (4 * t * e)
  end

  def analysis(arguments = {})
    JSON.parse(tool_data('analyze_screen', { 'reaction_id' => aldol.id }.merge(arguments)).to_json)
  end

  def effect(model, term)
    model['effects'].find { |entry| entry['term'] == term }
  end

  def factorial_ids
    aldol.reload.variations.reject { |row| row.dig('metadata', 'notes').include?('center') }.pluck('id')
  end

  it 'estimates the effects with standard errors, interactions included with enough runs' do
    model = analysis['model']

    expect(model).to include('terms' => 'main effects + two-factor interactions', 'n' => 11, 'residual_df' => 4,
                             'r_squared' => be > 0.99)
    expect(effect(model, 'temperature (°C)')).to include('coefficient' => be_within(0.6).of(12),
                                                         'effect' => be_within(1.2).of(24), 'p_value' => '<0.0001')
    expect(effect(model, "temperature (°C) x #{equivalent_key}")['coefficient']).to be_within(0.6).of(-4)
  end

  it 'finds the predicted optimum within the tested ranges and flags its edges' do
    optimum = analysis['predicted_optimum']

    expect(optimum['settings']).to eq('temperature (°C)' => 60.0, 'duration (h)' => 12.0, equivalent_key => 1.5)
    expect(optimum).to include('predicted_yield' => be_within(1.5).of(76), 'extrapolation' => false,
                               'at_range_edge' => contain_exactly('temperature (°C)', 'duration (h)', equivalent_key))
  end

  it 'tests lack of fit against the replicated center points' do
    expect(analysis['model']['diagnostics']['lack_of_fit']).to include('df' => [2, 2])
  end

  it 'fits main effects only when the runs allow no more' do
    model = analysis('variation_ids' => factorial_ids)['model']

    expect(model).to include('terms' => 'main effects', 'n' => 8, 'parameters' => 4)
  end

  it 'refuses to fit with too few runs and says why' do
    data = analysis('variation_ids' => factorial_ids.first(4))

    expect(data['model']).to eq('fitted' => false, 'reason' => '4 run(s) with a yield; a main-effects model of 3 ' \
                                                               'factor(s) has 4 parameters and needs at least 6 runs ' \
                                                               '(2 residual degrees of freedom) to estimate effects ' \
                                                               'with standard errors')
    expect(data['best_observed']).to include('yield_percent')
  end

  it 'refuses interactions the runs cannot support' do
    model = analysis('variation_ids' => factorial_ids, 'model' => 'interactions')['model']

    expect(model['reason']).to include('needs at least 10 runs with a yield; there are 8')
  end

  it 'counts rows without a yield as not yet run' do
    rows = aldol.variations
    rows.first(2).each { |row| row['products'][chalcone.id.to_s].merge!('yield' => { 'value' => 0 }, 'mass' => {}) }
    aldol.update!(variations: rows)

    expect(analysis['runs']).to include('rows' => 11, 'with_yield' => 9, 'without_yield' => rows.first(2).pluck('id'))
  end

  it 'proposes the next design around the optimum with half the tested width' do
    plan = analysis('next_design' => 'full_factorial')['next_design']

    expect(plan['factors'].to_h { |factor| [factor['key'], factor['range'].values] }).to eq(
      'temperature (°C)' => [51.25, 68.75], equivalent_key => [1.375, 1.625], 'duration (h)' => [9.5, 14.5],
    )
    expect(plan['design']).to include('runs' => 11, 'center_points' => 3)
  end

  it 'analyzes only the factors given' do
    data = analysis('factors' => [{ 'parameter' => 'temperature' }], 'model' => 'main_effects')

    expect(data['model']['effects'].pluck('term')).to eq ['temperature (°C)']
    expect(data['factors']).to eq [{ 'key' => 'temperature (°C)', 'tested_min' => 25.0, 'tested_max' => 60.0 }]
  end
end
