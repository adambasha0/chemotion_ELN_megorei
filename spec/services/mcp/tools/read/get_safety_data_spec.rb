# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Read::GetSafetyData do
  include_context 'with mcp read tools'

  let(:chemical_data) do
    [{
      'aiExtraction' => { 'signal_word' => 'Danger', 'model' => 'test-model', 'extracted_at' => '2026-01-01T00:00:00Z',
                          'mixture_components' => [{ 'name' => 'Water', 'cas_number' => '7732-18-5',
                                                     'concentration' => '52 %' }] },
      'safetyPhrases' => {
        'pictograms' => %w[GHS02 GHS07],
        'h_statements' => { 'H226' => ' Flammable liquid and vapour.', 'H315' => ' Causes skin irritation.' },
        'p_statements' => { 'P210' => ' Keep away from heat.' },
      },
      'safetySheetPath' => [{ '24323342_link' => '/safety_sheets/merck/24323342_abc.pdf' }],
      'merckProductInfo' => { 'vendor' => 'merck', 'productNumber' => '24323342',
                              'sdsLink' => 'https://sds.example/1' },
      'extractedProperties' => { 'flash_point' => '27 °C - closed cup' },
      'storage_temperature' => '2-8 °C', 'host_room' => 'R12', 'price' => '99 EUR', 'person' => 'Someone'
    }]
  end
  let(:sample) do
    create(:sample, name: 'Xylene', creator: user, collections: [own_collection],
                    xref: { 'cas' => '106-42-3', 'flash_point' => '27' })
  end

  def fetch(arguments, **options)
    tool_data('get_safety_data', arguments, **options)
  end

  describe 'sample_ids' do
    before { create(:chemical, sample: sample, cas: '106-42-3', chemical_data: chemical_data) }

    it 'returns the stored safety data, marked as coming from the ELN' do
      data = fetch('sample_ids' => [sample.id])

      expect(data).to include(source: 'eln')
      expect(data[:note]).to include('missing: true means')
      expect(data[:samples]).to contain_exactly(
        include(
          id: sample.id, name: 'Xylene', formula: 'H2O', cas: '106-42-3', source: 'eln', missing: false,
          signal_word: 'Danger',
          pictograms: ['GHS02 (flame)', 'GHS07 (exclamation mark)'],
          hazard_statements: { H226: 'Flammable liquid and vapour.', H315: 'Causes skin irritation.' },
          precautionary_statements: { P210: 'Keep away from heat.' },
          sds_files: ['24323342_abc.pdf'],
          vendors: [{ vendor: 'merck', product_number: '24323342', sds_link: 'https://sds.example/1' }],
          properties: { flash_point: '27 °C - closed cup' }, storage: { temperature: '2-8 °C', room: 'R12' },
          mixture_components: [{ name: 'Water', cas: '7732-18-5', concentration: '52 %' }],
          ai_extraction: { model: 'test-model', extracted_at: '2026-01-01T00:00:00Z' },
          sample_properties: { flash_point: '27' }
        ),
      )
    end

    it 'leaves out data that is not safety related' do
      expect(fetch('sample_ids' => [sample.id]).to_json).not_to include('99 EUR', 'Someone')
    end

    it 'prefers the Chemicals row that has hazard data' do
      create(:chemical, sample: sample, chemical_data: [{}])

      expect(fetch('sample_ids' => [sample.id])[:samples].first).to include(missing: false)
    end

    it 'flags a top secret sample' do
      sample.update!(is_top_secret: true)

      expect(fetch('sample_ids' => [sample.id])[:samples].first[:flags]).to eq(top_secret: true)
    end
  end

  describe 'missing data' do
    it 'marks samples without hazard data instead of leaving them out' do
      bare = create(:sample, name: 'Unknown', creator: user, collections: [own_collection], xref: { 'cas' => '1-2-3' })
      create(:chemical, sample: sample,
                        chemical_data: [{ 'safetySheetPath' => [{ 'x_link' => '/safety_sheets/a/b.pdf' }] }])

      data = fetch('sample_ids' => [bare.id, sample.id])

      expect(data[:samples]).to contain_exactly(
        include(id: bare.id, cas: '1-2-3', source: 'eln', missing: true),
        include(id: sample.id, source: 'eln', missing: true, sds_files: ['b.pdf']),
      )
    end
  end

  describe 'reaction_id' do
    let(:reaction) { create(:reaction, name: 'Esterification', creator: user, collections: [own_collection]) }
    let(:reactant) { create(:sample, name: 'Reactant', creator: user, collections: [own_collection]) }

    before do
      create(:reactions_reactant_sample, reaction: reaction, sample: reactant)
      create(:reactions_product_sample, reaction: reaction, sample: sample)
      create(:chemical, sample: sample, chemical_data: chemical_data)
    end

    it 'returns every material with its role' do
      data = fetch('reaction_id' => reaction.id)

      expect(data[:reaction]).to include(id: reaction.id, name: 'Esterification')
      expect(data[:samples]).to contain_exactly(
        include(id: reactant.id, role: 'reactant', missing: true),
        include(id: sample.id, role: 'product', missing: false),
      )
    end

    it 'refuses a reaction shared with a restricted sample detail level' do
      foreign = create(:reaction, creator: other_user, collections: [foreign_collection])
      share(foreign_collection, reaction: 10, sample: 5)

      expect(tool_error('get_safety_data', 'reaction_id' => foreign.id)).to include('restricted sample detail level')
    end
  end

  describe 'permissions and arguments' do
    let(:foreign_sample) { create(:sample, creator: other_user, collections: [foreign_collection]) }

    it 'reports unreadable, restricted and unknown ids as inaccessible without data' do
      share(foreign_collection, sample: 5)
      unknown = Sample.maximum(:id).to_i + 1000

      data = fetch('sample_ids' => [sample.id, foreign_sample.id, unknown])

      expect(data[:inaccessible]).to contain_exactly(foreign_sample.id, unknown)
      expect(data[:samples].pluck(:id)).to eq [sample.id]
    end

    it 'returns a sample shared at full detail' do
      share(foreign_collection)

      expect(fetch('sample_ids' => [foreign_sample.id])[:samples].pluck(:id)).to eq [foreign_sample.id]
    end

    it 'skips samples outside the collections a restricted agent token allows' do
      tool = described_class.new(user: user, permissions: restricted_to(create(:collection, user: user).id))

      result = tool.call('sample_ids' => [sample.id])

      expect(result[:samples]).to be_empty
      expect(result[:inaccessible]).to eq [sample.id]
    end

    it 'needs exactly one of sample_ids and reaction_id' do
      expect(tool_error('get_safety_data', {})).to include('exactly one of sample_ids or reaction_id')
      expect(tool_error('get_safety_data', 'sample_ids' => [1], 'reaction_id' => 1)).to include('exactly one')
    end

    it 'accepts at most 50 integer ids' do
      expect(tool_error('get_safety_data', 'sample_ids' => (1..51).to_a)).to include('at most 50')
      expect(tool_error('get_safety_data', 'sample_ids' => %w[a])).to include('array of integers')
    end
  end
end
