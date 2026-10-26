# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Read::GetAnalyses do
  include_context 'with mcp read tools'

  let(:peak_list) { '1H NMR (400 MHz, CDCl3) δ 7.26 (s, 1H), 2.10 (s, 3H).' }
  let(:sample) { create(:sample, name: 'Product', creator: user, collections: [own_collection]) }
  let(:analysis) { sample.container.analyses.first }

  def get(arguments = {}, **options)
    tool_data('get_analyses', { 'id' => sample.id }.merge(arguments), **options)
  end

  def write_content(container, text, **metadata)
    content = { 'ops' => [{ 'insert' => "#{text}\n" }] }.to_json
    container.update!(extended_metadata: container.extended_metadata.merge('content' => content, **metadata))
  end

  describe 'samples' do
    before { write_content(analysis, peak_list, 'instrument' => 'Bruker 400') }

    it 'returns kind, status, free text content and description of each analysis' do
      expect(get[:analyses]).to contain_exactly(
        include(
          id: analysis.id, name: 'new', kind: '13C nuclear magnetic resonance spectroscopy (13C NMR)',
          kind_id: 'CHMO:0000595', status: 'Confirmed', instrument: 'Bruker 400',
          content: peak_list, description: 'analysis description'
        ),
      )
    end

    it 'lists datasets with attachment names, types and sizes but no file content' do
      dataset = create(:container, parent: analysis, container_type: 'dataset', name: '2026-01-01')
      create(:attachment, :with_spectra_file, attachable: dataset)

      attachment = get[:analyses].first[:datasets].first[:attachments].first

      expect(attachment).to include(filename: 'spectra_file.jdx', state: 'edited')
      expect(attachment.keys).not_to include(:data, :file_data, :content)
    end

    it 'orders analyses by their index in the ELN' do
      second = create(:container, parent: analysis.parent, container_type: 'analysis', name: 'first by index',
                                  extended_metadata: { 'index' => '0' })
      analysis.update!(extended_metadata: analysis.extended_metadata.merge('index' => '1'))

      expect(get[:analyses].pluck(:id)).to eq [second.id, analysis.id]
    end

    it 'keeps a kind without a CHMO id as it is' do
      analysis.update!(extended_metadata: analysis.extended_metadata.merge('kind' => 'free text kind'))

      entry = get[:analyses].first

      expect(entry).to include(kind: 'free text kind')
      expect(entry).not_to have_key(:kind_id)
    end
  end

  describe 'reactions' do
    let(:reaction) { create(:reaction, name: 'Esterification', creator: user, collections: [own_collection]) }
    let(:foreign_product) { create(:sample, creator: other_user, collections: [foreign_collection]) }

    before do
      create(:reactions_product_sample, reaction: reaction, sample: sample)
      create(:reactions_product_sample, reaction: reaction, sample: foreign_product)
      # Linking a material also files it into the reaction's collections.
      CollectionsSample.where(sample: foreign_product, collection: own_collection).delete_all
      create(:reactions_starting_material_sample, reaction: reaction,
                                                  sample: create(:sample, creator: user, collections: [own_collection]))
    end

    it 'returns the reaction analyses and the ids of readable product samples' do
      data = get({ 'element_type' => 'reaction', 'id' => reaction.id })

      expect(data).to include(element_type: 'reaction', id: reaction.id, name: 'Esterification')
      expect(data[:analyses]).to contain_exactly(include(name: 'new', status: 'Confirmed'))
      expect(data[:product_samples]).to eq [{ id: sample.id, short_label: sample.short_label, name: 'Product' }]
    end
  end

  describe 'permissions' do
    let(:foreign_sample) { create(:sample, creator: other_user, collections: [foreign_collection]) }

    it 'refuses a sample of another user' do
      expect(tool_error('get_analyses', 'id' => foreign_sample.id)).to include('not found or not readable')
    end

    it 'refuses a sample shared with a restricted detail level and serves one shared at full detail' do
      share(foreign_collection, sample: 5)
      expect(tool_error('get_analyses', 'id' => foreign_sample.id)).to include('restricted detail level (5 of 10)')

      foreign_collection.collection_shares.destroy_all
      share(foreign_collection)
      expect(get({ 'id' => foreign_sample.id })[:analyses].size).to eq 1
    end

    it 'refuses a reaction outside the collections a restricted agent token allows' do
      reaction = create(:reaction, creator: user, collections: [own_collection])
      restricted = described_class.new(user: user, permissions: restricted_to(create(:collection, user: user).id))

      expect { restricted.call('element_type' => 'reaction', 'id' => reaction.id) }
        .to raise_error(Mcp::ToolError, /not found or not readable/)
    end

    it 'rejects an unknown element_type' do
      expect(tool_error('get_analyses', 'id' => sample.id, 'element_type' => 'wellplate'))
        .to include('element_type must be one of: sample, reaction')
    end
  end
end
