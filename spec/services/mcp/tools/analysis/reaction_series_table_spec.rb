# frozen_string_literal: true

require 'rails_helper'
require_relative 'support/analysis_fixtures'

RSpec.describe Mcp::Tools::Analysis::ReactionSeriesTable do
  include_context 'with mcp analysis fixtures'

  def suzuki(celsius, equivalent, collection: own_collection, creator: user)
    bromide = sample_for('Brc1ccccc1', name: 'bromobenzene', collection: collection, creator: creator)
    acid = sample_for('OB(O)c1ccccc1', name: 'phenylboronic acid', collection: collection, creator: creator)
    toluene = sample_for('Cc1ccccc1', name: 'toluene', collection: collection, creator: creator,
                                      target_amount_value: 0.005, target_amount_unit: 'l')
    product = sample_for('c1ccc(-c2ccccc2)cc1', name: 'biphenyl', collection: collection, creator: creator,
                                                real_amount_value: 0.5, real_amount_unit: 'g')
    reaction_with(name: "Suzuki #{celsius}", collection: collection, creator: creator,
                  temperature: temperature(celsius.to_s), duration: '12 Hour(s)',
                  materials: { starting_material: [[bromide, 1.0]], reactant: [[acid, 1.2]],
                               solvent: [[toluene, nil]], product: [[product, equivalent]] })
  end

  let!(:cold) { suzuki(25, 0.4) }
  let!(:warm) { suzuki(60, 0.7) }
  let!(:hot) { suzuki(80, 0.9) }

  # String keys, as the column names carry units.
  def table(arguments)
    result = call_tool('reaction_series_table', arguments)
    raise result[:content].first[:text] if result[:isError]

    JSON.parse(result[:content].first[:text])
  end

  it 'returns one row per reaction with the varied parameter and the yield' do
    rows = table('reaction_ids' => [cold.id, warm.id, hot.id])['rows']

    expect(rows.pluck('id')).to eq [cold.id, warm.id, hot.id]
    expect(rows.pluck('temperature (°C)')).to eq [25.0, 60.0, 80.0]
    expect(rows.pluck('P1 yield (%)')).to eq [40.0, 70.0, 90.0]
  end

  it 'gives the isolated amount and the analyses of each product' do
    row = table('reaction_ids' => [cold.id])['rows'].first

    expect(row).to include('P1 isolated (mg)' => 500, 'P1 analyses' => { '13C NMR' => 1 })
  end

  it 'names the columns that vary and gives the constant ones once' do
    data = table('reaction_ids' => [cold.id, warm.id, hot.id])

    expect(data['varying_columns']).to eq ['temperature (°C)']
    expect(data['constant_columns']).to include(
      'duration (h)' => 12.0, 'SM1' => 'bromobenzene', 'SM1 equivalent' => 1.0, 'R1' => 'phenylboronic acid',
      'R1 equivalent' => 1.2, 'S1' => 'toluene', 'S1 amount (ml)' => 5.0, 'P1' => 'biphenyl', 'reference' => 'SM1'
    )
    expect(data['substances']).to include('biphenyl' => 'c1ccc(cc1)c1ccccc1')
  end

  it 'summarises the yields of the main product' do
    summary = table('reaction_ids' => [cold.id, warm.id, hot.id])['summary']

    expect(summary['P1 yield (%)']).to eq('n' => 3, 'min' => 40.0, 'max' => 90.0, 'mean' => 66.7, 'median' => 70.0)
    expect(summary['best_reaction']).to eq('id' => hot.id, 'short_label' => hot.short_label, 'P1 yield (%)' => 90.0)
  end

  it 'selects the reactions of a collection by name' do
    create(:reaction, name: 'Grignard', creator: user, collections: [own_collection])

    data = table('collection_id' => own_collection.id, 'name_contains' => 'suzuki')

    expect(data['rows'].pluck('id')).to eq [cold.id, warm.id, hot.id]
    expect(data).to include('total_matching' => 3, 'reactions' => 3)
  end

  describe 'variations' do
    before do
      keys = cold.reactions_samples.to_h { |item| [item.type, item.sample_id.to_s] }
      cold.update!(variations: [1, 2].map do |id|
        {
          'id' => id, 'metadata' => { 'notes' => "run #{id}", 'analyses' => [] },
          'properties' => { 'temperature' => { 'value' => (20 + (20 * id)).to_s, 'unit' => '°C' },
                            'duration' => { 'value' => '12', 'unit' => 'Hour(s)' } },
          'startingMaterials' => { keys['ReactionsStartingMaterialSample'] => { 'equivalent' => { 'value' => 1 } } },
          'reactants' => { keys['ReactionsReactantSample'] => { 'equivalent' => { 'value' => 1 + (0.25 * id) } } },
          'products' => { keys['ReactionsProductSample'] => { 'yield' => { 'value' => 30 + (25 * id) } } }
        }
      end)
    end

    it 'adds them as sub-rows with the columns that differ between them and their yields' do
      variations = table('reaction_ids' => [cold.id])['rows'].first['variations']

      expect(variations['constant_columns']).to eq('duration (h)' => 12.0, 'SM1 equivalent' => 1.0)
      expect(variations['rows']).to eq [
        { 'id' => 1, 'temperature (°C)' => 40.0, 'R1 equivalent' => 1.25, 'P1 yield (%)' => 55.0, 'notes' => 'run 1' },
        { 'id' => 2, 'temperature (°C)' => 60.0, 'R1 equivalent' => 1.5, 'P1 yield (%)' => 80.0, 'notes' => 'run 2' },
      ]
    end

    it 'summarises the variation yields with the best variation' do
      summary = table('reaction_ids' => [cold.id, warm.id])['summary']['variations']

      expect(summary).to include('n' => 2, 'best' => { 'reaction_id' => cold.id, 'id' => 2, 'P1 yield (%)' => 80.0 })
    end
  end

  describe 'permissions' do
    it 'lists reaction ids that are missing or not readable' do
      foreign = create(:reaction, creator: other_user, collections: [foreign_collection])

      data = table('reaction_ids' => [hot.id, foreign.id, 0])

      expect(data['rows'].pluck('id')).to eq [hot.id]
      expect(data['not_found_or_not_readable']).to eq [foreign.id, 0]
    end

    it 'withholds the materials of reactions whose samples are shared with a restricted detail level' do
      foreign = suzuki(40, 0.5, collection: foreign_collection, creator: other_user)
      share(foreign_collection, sample: 5)

      row = table('reaction_ids' => [foreign.id])['rows'].first

      expect(row).to include('id' => foreign.id, 'materials_withheld' => true)
      expect(row).not_to have_key('P1 yield (%)')
    end

    it 'refuses a collection shared with a restricted reaction detail level' do
      share(foreign_collection, reaction: 5)

      expect(tool_error('reaction_series_table', 'collection_id' => foreign_collection.id))
        .to include('restricted reaction detail level')
    end
  end

  it 'needs either reaction_ids or collection_id' do
    expect(tool_error('reaction_series_table', {})).to include('Pass reaction_ids or collection_id')
    expect(tool_error('reaction_series_table', 'reaction_ids' => [1], 'collection_id' => own_collection.id))
      .to include('not both')
  end
end
