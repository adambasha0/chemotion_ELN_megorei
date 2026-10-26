# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Files::CreateAnalysis do
  include_context 'with mcp file tools'

  let(:nmr_kind) { 'CHMO:0000593 | 1H nuclear magnetic resonance spectroscopy (1H NMR)' }

  def create_analysis(arguments = {})
    tool_data('create_analysis', { 'id' => sample.id }.merge(arguments))
  end

  def new_analysis
    analyses_of(sample).max_by(&:id)
  end

  it 'creates the analysis with the stored kind, status, content as Quill delta and description', :aggregate_failures do
    data = create_analysis('kind' => '1H NMR', 'status' => 'confirmed', 'description' => 'crude',
                           'content' => '1H NMR (400 MHz, CDCl3) d 7.26 (s, 1H).', 'instrument' => 'Bruker 400')

    analysis = new_analysis
    expect(analysis).to have_attributes(id: data[:analysis][:id], name: '1H NMR', description: 'crude',
                                        container_type: 'analysis')
    expect(analysis.extended_metadata).to include(
      'kind' => nmr_kind, 'status' => 'Confirmed', 'instrument' => 'Bruker 400', 'report' => 'true',
      'content' => { 'ops' => [{ 'insert' => "1H NMR (400 MHz, CDCl3) d 7.26 (s, 1H).\n" }] }.to_json
    )
    expect(data[:analysis]).to include(kind: '1H NMR', kind_id: 'CHMO:0000593', status: 'Confirmed')
    expect(data[:element]).to include(type: 'sample', id: sample.id, url: a_string_including("/sample/#{sample.id}"))
  end

  it 'puts the new analysis last in the ELN order' do
    analyses_of(sample).each_with_index do |analysis, index|
      analysis.update!(extended_metadata: analysis.extended_metadata.merge('index' => (index + 3).to_s))
    end
    existing = analyses_of(sample).size

    create_analysis('kind' => 'MS')

    expect(new_analysis.extended_metadata['index']).to eq((existing + 3).to_s)
  end

  it 'links uploaded and inline files in one dataset and reports every record as created', :aggregate_failures do
    upload = staged_upload
    data = create_analysis('kind' => 'IR', 'attachments' => [upload.identifier],
                           'inline_files' => [{ 'filename' => 'peaks.txt', 'content_text' => "1720 C=O\n" }])

    dataset = new_analysis.children.first
    inline = dataset.attachments.find_by(filename: 'peaks.txt')
    expect(dataset).to have_attributes(container_type: 'dataset', name: 'IR')
    expect(dataset.attachments.map(&:filename)).to contain_exactly('upload.csv', 'peaks.txt')
    expect(inline.read_file).to eq "1720 C=O\n"
    expect(data[:analysis][:dataset][:attachments].pluck(:filename)).to eq %w[upload.csv peaks.txt]
    action = AgentAction.last
    expect(action.record_changes.map { |change| change.values_at('type', 'action') }).to eq [
      %w[Container created], %w[Container created], %w[Attachment created], %w[Attachment created]
    ]
  end

  it 'refreshes the analyses counts the sample list shows' do
    create_analysis('kind' => '1H NMR', 'status' => 'Unconfirmed')

    expect(sample.reload.tag.taggable_data['analyses']).to include('unconfirmed' => { nmr_kind => 1 })
  end

  it 'creates analyses of reactions and research plans' do
    reaction = create(:reaction, creator: user, collections: [collection])
    plan = create(:research_plan, creator: user, collections: [collection],
                                  container: Container.create_root_container)

    create_analysis('element_type' => 'reaction', 'id' => reaction.id, 'kind' => 'TLC')
    create_analysis('element_type' => 'research_plan', 'id' => plan.id, 'name' => 'Notes')

    expect(analyses_of(reaction).map(&:name)).to include('TLC')
    expect(analyses_of(plan).map(&:name)).to include('Notes')
  end

  describe 'invalid input' do
    it 'refuses an unknown kind and writes nothing' do
      error = nil
      sample
      expect { error = tool_error('create_analysis', 'id' => sample.id, 'kind' => 'xyzzy') }
        .not_to change(Container, :count)
      expect(error).to include('is not an analysis kind', 'Common kinds: 1H NMR')
    end

    it 'names the candidates of an ambiguous kind' do
      expect(tool_error('create_analysis', 'id' => sample.id, 'kind' => 'NMR'))
        .to include('matches several analysis kinds', 'CHMO:0000591')
    end

    it 'lists every problem at once' do
      error = tool_error('create_analysis', 'id' => sample.id, 'kind' => 'xyzzy', 'status' => 'maybe',
                                            'attachments' => ['not-an-id'])

      expect(error).to include('kind:', 'status: must be one of: Confirmed, Unconfirmed',
                               'attachments[0]: is not an upload_id')
    end

    it "refuses another user's upload and one of another token" do
      foreign = staged_upload(owner: other_user, api_token: nil)
      other_token = user.api_tokens.create!(name: 'other', agent_permissions: token.agent_permissions)
      own_other_token = staged_upload(api_token: other_token)

      error = tool_error('create_analysis', 'id' => sample.id,
                                            'attachments' => [foreign.identifier, own_other_token.identifier])

      expect(error).to include('attachments[0]', 'attachments[1]', 'has no uploaded file')
      expect(foreign.reload.attachable_id).to be_nil
    end

    it 'refuses an upload that is already attached' do
      upload = staged_upload
      create_analysis('attachments' => [upload.identifier])

      expect(tool_error('create_analysis', 'id' => sample.id, 'attachments' => [upload.identifier]))
        .to include('already attached')
    end

    it 'refuses inline text over 256 KB' do
      big = 'a' * (256.kilobytes + 1)
      error = tool_error('create_analysis', 'id' => sample.id,
                                            'inline_files' => [{ 'filename' => 'big.csv', 'content_text' => big }])

      expect(error).to include('inline_files[0].content_text: must be at most 256 KB')
    end
  end

  describe 'permissions' do
    it 'refuses a sample the user may not edit, with the message of a missing one' do
      foreign = create(:sample, creator: other_user, collections: [create(:collection, user: other_user)])

      expect(tool_error('create_analysis', 'id' => foreign.id)).to include('not found or not writable')
    end

    it 'refuses a sample outside the collections the token may write' do
      readonly = user.api_tokens.create!(
        name: 'narrow', agent_permissions: { access: 'write', collections: { mode: 'selected', items: [
          { id: collection.id, access: 'read' },
        ] } }
      )

      error = tool_error('create_analysis', { 'id' => sample.id }, as: Mcp::Server.new(user: user, api_token: readonly))

      expect(error).to include('not found or not writable')
    end
  end
end
