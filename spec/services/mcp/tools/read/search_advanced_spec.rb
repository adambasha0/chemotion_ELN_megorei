# frozen_string_literal: true

require 'rails_helper'

# The tool runs the ELN's advanced search, so for the same criteria it finds the ids POST /search/advanced finds.
RSpec.describe Mcp::Tools::Read::SearchAdvanced, type: :request do
  include_context 'with mcp read tools'

  let(:aspirin) { create(:sample, name: 'Aspirin batch A', purity: 0.99, creator: user, collections: [own_collection]) }
  let(:impure) { create(:sample, name: 'Aspirin batch B', purity: 0.5, creator: user, collections: [own_collection]) }
  let(:toluene) { create(:sample, name: 'Toluene', purity: 0.99, creator: user, collections: [own_collection]) }

  before do
    allow_any_instance_of(WardenAuthentication).to receive(:current_user).and_return(user) # rubocop:disable RSpec/AnyInstance
    [aspirin, impure, toluene]
  end

  def search(type, *criteria, as: server, **paging)
    tool_data('search_advanced', { 'collection_id' => own_collection.id, 'element_type' => type,
                                   'criteria' => criteria }.merge(paging.stringify_keys), as: as)
  end

  def search_error(type, *criteria, as: server, collection: own_collection)
    tool_error('search_advanced', { 'collection_id' => collection.id, 'element_type' => type, 'criteria' => criteria },
               as: as)
  end

  # The ids of POST /search/advanced, as the search modal sends the criteria.
  def api_ids(table, *params)
    post '/api/v1/search/advanced', params: {
      selection: { elementType: :advanced, advanced_params: params, search_by_method: :advanced },
      collection_id: own_collection.id, page: 1, per_page: 100
    }, as: :json
    JSON.parse(response.body).dig(table, 'ids').uniq
  end

  # @param options [Hash] match (default ILIKE), link (default none), field_table (default table)
  def param(table, column, value, **options)
    { link: options.fetch(:link, ''), match: options.fetch(:match, 'ILIKE'), table: table, element_id: 0,
      value: value, unit: '', sub_values: [], available_options: [],
      field: { column: column, table: options.fetch(:field_table, table), label: column } }
  end

  def ids(result)
    result.fetch(:items, []).pluck(:id)
  end

  it 'finds the samples the ELN finds for text and number criteria' do
    result = search('sample', { 'field' => 'name', 'value' => 'aspirin' },
                    { 'field' => 'purity', 'match' => '>=', 'value' => 0.9 })
    expect(ids(result)).to eq [aspirin.id]
    expect(ids(result)).to eq api_ids('samples', param('samples', 'name', 'aspirin'),
                                      param('samples', 'purity', '0.9', match: '>=', link: 'AND'))
  end

  it 'finds the samples by their analyses, as the ELN does' do
    kind = 'CHMO:0000593 | 1H nuclear magnetic resonance spectroscopy (1H NMR)'
    create(:analysis_container, parent: impure.container.children.find_by(container_type: 'analyses'),
                                extended_metadata: { 'kind' => kind })
    result = search('sample', { 'field' => 'analysis_kind', 'value' => '1H NMR' })
    expect(ids(result)).to eq [impure.id]
    expect(ids(result)).to eq api_ids('samples', param('samples', 'kind', '1H NMR', field_table: 'containers'))
  end

  it 'finds the reactions the ELN finds, with or' do
    done = create(:reaction, name: 'Esterification', status: 'Successful', creator: user, collections: [own_collection])
    planned = create(:reaction, name: 'Grignard', status: 'Planned', creator: user, collections: [own_collection])
    create(:reaction, name: 'Other', status: 'Planned', creator: user, collections: [own_collection])
    result = search('reaction', { 'field' => 'status', 'match' => 'equals', 'value' => 'Successful' },
                    { 'field' => 'name', 'value' => 'grignard', 'link' => 'or' })
    expect(ids(result)).to contain_exactly(done.id, planned.id)
    expect(ids(result)).to eq api_ids('reactions', param('reactions', 'status', 'Successful', match: '='),
                                      param('reactions', 'name', 'grignard', link: 'OR'))
  end

  # POST /search/advanced fails for research plans when collecting their related reactions, so there is no answer to
  # compare with.
  it 'finds research plans by name and text' do
    plan = create(:research_plan, name: 'Plan alpha', creator: user, collections: [own_collection])
    text = { 'ops' => [{ 'insert' => 'Recrystallise' }] }
    plan.update!(body: [{ 'id' => 'b1', 'type' => 'richtext', 'value' => text }])
    create(:research_plan, name: 'Plan beta', creator: user, collections: [own_collection])
    expect([ids(search('research_plan', { 'field' => 'name', 'value' => 'alpha' })),
            ids(search('research_plan', { 'field' => 'text', 'value' => 'recrystal' }))]).to eq [[plan.id], [plan.id]]
  end

  it 'pages and counts the matches' do
    result = search('sample', { 'field' => 'name', 'value' => 'aspirin' }, limit: 1, offset: 1)
    expect(result).to include(total: 2, limit: 1, offset: 1)
    expect(ids(result).size).to eq 1
  end

  it 'refuses a collection shared with a restricted detail level' do
    shared = create(:collection, user: other_user)
    share(shared, sample: 1)
    expect(search_error('sample', { 'field' => 'name', 'value' => 'x' }, collection: shared))
      .to start_with("Collection #{shared.id} is shared with a restricted sample detail level")
  end

  it "keeps to the agent token's collections" do
    config = { access: 'read', collections: { mode: 'selected', items: [] } }
    token = user.api_tokens.create!(name: 'agent', agent_permissions: config)
    agent = Mcp::Server.new(user: user, api_token: token)
    expect(search_error('sample', { 'field' => 'name', 'value' => 'x' }, as: agent))
      .to eq "Collection #{own_collection.id} not found or not readable"
  end

  it 'refuses private notes, a field of another type, and values that do not fit the field' do
    unknown_field = "criteria[0].field must be one of: #{described_class.fields('sample').keys.join(', ')}"
    expect([search_error('sample', { 'field' => 'content', 'value' => 'x' }),
            search_error('sample', { 'field' => 'status', 'value' => 'x' }),
            search_error('sample', { 'field' => 'purity', 'value' => 'high' }),
            search_error('sample', { 'field' => 'purity', 'match' => 'contains', 'value' => '1' }),
            search_error('sample', { 'field' => 'decoupled', 'value' => 'yes' })])
      .to eq [unknown_field, unknown_field,
              'criteria[0].value must be a number',
              'criteria[0].match must be one of: equals, >, <, >=, <=',
              'criteria[0].value must be true or false']
  end
end
