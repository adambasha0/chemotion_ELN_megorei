# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Read::SearchText do
  include_context 'with mcp read tools'

  def delta(text)
    { 'ops' => [{ 'insert' => "#{text}\n" }] }
  end

  def search(query, arguments = {})
    tool_data('search_text', { 'query' => query }.merge(arguments))
  end

  def write_content(container, text, **attributes)
    container.update!(extended_metadata: container.extended_metadata.merge('content' => delta(text).to_json),
                      **attributes)
  end

  def hit_for(data, type, id)
    data[:hits].find { |hit| hit[:type] == type && hit[:id] == id }
  end

  let!(:sample) do
    create(:sample, name: 'Pd catalyst batch', description: 'Black precipitate formed after 2 h at 80 C.',
                    external_label: 'SIGMA-42', location: 'Fridge Zürich 3', creator: user,
                    collections: [own_collection])
  end
  let!(:reaction) do
    create(:reaction, name: 'Suzuki coupling', description: delta('Charged the flask with Pd(PPh3)4'),
                      observation: delta('The mixture turned dark with a black precipitate'),
                      creator: user, collections: [own_collection])
  end
  let!(:plan) do
    body = [{ 'id' => 'a', 'title' => 'Notes', 'type' => 'richtext',
              'value' => delta('Remove black precipitate by celite') }]
    create(:research_plan, name: 'Workup plan', body: body, creator: user, collections: [own_collection])
  end

  describe 'fields' do
    it 'finds sample description with a marked snippet and a url-ready type' do
      hit = hit_for(search('black precipitate'), 'sample', sample.id)

      expect(hit).to include(field: 'description', short_label: sample.short_label, name: 'Pd catalyst batch')
      expect(hit[:snippet]).to include('[[Black precipitate]]')
      expect(hit[:updated_at]).to eq sample.reload.updated_at.iso8601
    end

    it 'finds sample name, external_label and location' do
      fields = %w[catalyst sigma-42 fridge].map { |query| hit_for(search(query), 'sample', sample.id)[:field] }

      expect(fields).to eq %w[name external_label location]
    end

    it 'finds reaction name, description and observation, reading the Quill text' do
      expect(search('suzuki')[:hits].pluck(:field)).to eq ['name']
      expect(hit_for(search('PPh3'), 'reaction', reaction.id)).to include(field: 'description')
      expect(hit_for(search('turned dark'), 'reaction', reaction.id)[:snippet]).to include('[[turned dark]]')
    end

    it 'finds research plan name and body, naming the field title' do
      expect(hit_for(search('workup'), 'research_plan', plan.id)).to include(field: 'name')
      expect(hit_for(search('celite'), 'research_plan', plan.id)).to include(field: 'body', section: 'Notes')
    end

    it 'finds analysis content, name and description and points to the sample' do
      analysis = sample.container.analyses.first
      write_content(analysis, '1H NMR δ 7.26 (s, CDCl3)', name: 'crude NMR', description: 'taken before workup')

      content = hit_for(search('CDCl3'), 'sample', sample.id)
      expect(content).to include(field: 'analysis_content', analysis: { id: analysis.id, name: 'crude NMR' })
      expect(hit_for(search('crude nmr'), 'sample', sample.id)).to include(field: 'analysis_name')
      expect(hit_for(search('before workup'), 'sample', sample.id)).to include(field: 'analysis_description')
    end

    it 'finds analyses of reactions' do
      analysis = reaction.container.analyses.first
      write_content(analysis, 'IR 1710 cm-1 carbonyl')

      expect(hit_for(search('carbonyl'), 'reaction', reaction.id)).to include(field: 'analysis_content')
    end

    it 'is case- and accent-insensitive' do
      expect(hit_for(search('ZURICH'), 'sample', sample.id)).to include(field: 'location')
      expect(hit_for(search('zürich'), 'sample', sample.id)[:snippet]).to include('[[Zürich]]')
    end

    it 'does not match the storage format around the text' do
      expect(search('insert')[:hits]).to be_empty
    end

    it 'treats % and _ literally' do
      expect(search('%%%')[:hits]).to be_empty
    end
  end

  describe 'ranking' do
    it 'puts the whole phrase before words found apart, then newer first' do
      apart = create(:sample, name: 'x', description: 'The precipitate was black', creator: user,
                              collections: [own_collection])
      substring = create(:sample, name: 'y', description: 'blackprecipitates', creator: user,
                                  collections: [own_collection])

      ids = search('black precipitate', 'element_types' => ['sample'])[:hits].pluck(:id)

      expect(ids).to eq [sample.id, apart.id, substring.id]
    end

    it 'orders equal matches by recency' do
      older = create(:sample, name: 'older', description: 'same words here', creator: user,
                              collections: [own_collection], updated_at: 2.days.ago)
      newer = create(:sample, name: 'newer', description: 'same words here', creator: user,
                              collections: [own_collection])

      expect(search('same words here')[:hits].pluck(:id)).to eq [newer.id, older.id]
    end
  end

  describe 'filters' do
    it 'restricts to element_types' do
      data = search('precipitate', 'element_types' => ['reaction'])

      expect(data[:hits].pluck(:type).uniq).to eq ['reaction']
    end

    it 'restricts to a collection' do
      other = create(:collection, user: user)
      create(:sample, name: 'z', description: 'black precipitate too', creator: user, collections: [other])

      expect(search('precipitate', 'collection_id' => other.id)[:hits].size).to eq 1
    end

    it 'applies updated_since' do
      sample.update!(updated_at: 10.days.ago)

      data = search('precipitate', 'updated_since' => 1.day.ago.iso8601, 'element_types' => ['sample'])

      expect(data[:hits]).to be_empty
    end

    it 'applies limit' do
      create_list(:sample, 3, description: 'black precipitate', creator: user, collections: [own_collection])

      data = search('black precipitate', 'limit' => 2)

      expect(data[:hits].size).to eq 2
      expect(data[:total]).to be > 2
    end
  end

  describe 'permissions' do
    let!(:foreign) do
      create(:sample, name: 'Foreign', description: 'black precipitate secret', creator: other_user,
                      collections: [foreign_collection])
    end

    it 'does not search collections that are not shared' do
      expect(search('secret')[:hits]).to be_empty
    end

    it 'searches collections shared at full detail' do
      share(foreign_collection)

      expect(search('secret')[:hits].pluck(:id)).to eq [foreign.id]
    end

    it 'does not leak text from restricted detail levels and reports the collection' do
      foreign.container.analyses.first.update!(name: 'secret analysis')
      share(foreign_collection, sample: 5)

      data = search('secret')

      expect(data[:hits]).to be_empty
      expect(data[:skipped_restricted_collections]).to eq [foreign_collection.id]
    end

    it 'respects the collections a token may read' do
      other = create(:collection, user: user)
      hidden = create(:sample, name: 'h', description: 'black precipitate hidden', creator: user, collections: [other])
      tool = described_class.new(user: user, permissions: restricted_to(own_collection.id))

      ids = tool.call('query' => 'precipitate')[:hits].pluck(:id)

      expect(ids).to include(sample.id)
      expect(ids).not_to include(hidden.id)
    end

    it 'does not return analyses of unreadable elements' do
      foreign.container.analyses.first.update!(name: 'secret analysis')

      expect(search('secret analysis')[:hits]).to be_empty
    end

    it 'refuses an unreadable collection_id' do
      expect(tool_error('search_text', 'query' => 'secret', 'collection_id' => foreign_collection.id))
        .to include('not found or not readable')
    end
  end

  describe 'invalid input' do
    it 'rejects a short query' do
      expect(tool_error('search_text', 'query' => 'ab')).to include('at least 3')
    end

    it 'rejects unknown element types' do
      expect(tool_error('search_text', 'query' => 'abc', 'element_types' => ['wellplate'])).to include('element_types')
    end

    it 'rejects a bad date and limit' do
      expect(tool_error('search_text', 'query' => 'abc', 'updated_since' => 'nope')).to include('updated_since')
      expect(tool_error('search_text', 'query' => 'abc', 'limit' => 0)).to include('limit')
    end
  end
end
