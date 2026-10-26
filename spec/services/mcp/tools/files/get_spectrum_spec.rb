# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Files::GetSpectrum do
  include_context 'with mcp file tools'

  let(:analysis) do
    analyses_of(sample).first.tap do |container|
      container.update!(
        name: 'HNMR',
        extended_metadata: container.extended_metadata.to_h.merge(
          'kind' => 'CHMO:0000593 | 1H NMR spectroscopy (1H NMR)', 'instrument' => 'AV400',
          'content' => { 'ops' => [{ 'insert' => "1H NMR (400 MHz, CDCl3) d 7.26 (s, 1H).\n" }] }.to_json
        ),
      )
    end
  end
  let(:dataset) { create(:container, parent: analysis, container_type: 'dataset', name: 'run 1') }
  let(:fixtures) { Rails.root.join('spec/fixtures') }

  # Saving a JCAMP file in an analysis would call the spectra service.
  before do
    allow_any_instance_of(Attachment).to receive(:generate_spectrum) # rubocop:disable RSpec/AnyInstance
    allow_any_instance_of(Attachment).to receive(:generate_img_only) # rubocop:disable RSpec/AnyInstance
  end

  def file(name, source, on: dataset, owner: user)
    create(:attachment, attachable: on, filename: name, file_path: fixtures.join(source), created_by: owner.id)
  end

  def processed_dataset
    sample.molecule.update!(cano_smiles: 'O')
    file('s1.jdx', 'spectra_file.jdx')
    file('s1.peak.jdx', 'mcp/nmr1h.edit.jdx')
    file('s1.edit.jdx', 'mcp/nmr1h.edit.jdx')
    file('s1.edit.png', 'upload.png')
  end

  def spectrum_of(arguments = { 'analysis_id' => analysis.id })
    tool_data('get_spectrum', arguments)
  end

  describe 'a processed spectrum' do
    before { processed_dataset }

    it 'gives the analysis, the structure, the header and the peaks of the edited file', :aggregate_failures do
      data = spectrum_of

      expect(data[:analysis]).to include(
        id: analysis.id, kind: '1H NMR spectroscopy (1H NMR)', instrument: 'AV400',
        content: '1H NMR (400 MHz, CDCl3) d 7.26 (s, 1H).'
      )
      expect(data[:structures].first).to include(sample_id: sample.id, smiles: 'O', formula: 'H2O')
      expect(data[:element]).to include(type: 'sample', id: sample.id, url: a_string_including("/sample/#{sample.id}"))
      expect(data).to include(processed: true)
    end

    it 'reads the edited file in preference to the peak file' do
      spectrum = spectrum_of[:spectra].first

      expect(spectrum).to include(
        dataset: { id: dataset.id, name: 'run 1' }, nucleus: '1H', frequency_mhz: 400.13, solvent: 'CDCl3',
        peak_source: 'edited', peaks_total: 37, file: include(filename: 's1.edit.jdx', processed_as: 'edit')
      )
      expect(spectrum[:peaks].size).to eq 37
      expect(spectrum[:multiplets].pluck(:multiplicity)).to eq %w[quint ddd s]
    end

    it 'returns the processed image as an image block after the data', :aggregate_failures do
      result = call_tool('get_spectrum', 'analysis_id' => analysis.id)

      image = Base64.strict_encode64(fixtures.join('upload.png').binread)
      expect(result[:content].pluck(:type)).to eq %w[text image]
      expect(result[:content].last).to include(mimeType: 'image/png', data: image)
      expect(result[:structuredContent][:spectra].first)
        .to include(image_attachment_id: Attachment.find_by(filename: 's1.edit.png').id)
      expect(result[:structuredContent].to_s).not_to include(image[0, 40])
    end

    it 'gives a download URL for an image over 1 MB' do
      allow_any_instance_of(Attachment).to receive(:filesize).and_return(2.megabytes) # rubocop:disable RSpec/AnyInstance

      result = call_tool('get_spectrum', 'analysis_id' => analysis.id)
      download = result[:structuredContent][:spectra].first[:image_download]

      expect(result[:content].pluck(:type)).to eq %w[text]
      expect(download[:download_url]).to include('/api/v1/mcp/files/')
    end

    it 'accepts any file of the analysis instead of the analysis id' do
      raw = Attachment.find_by(filename: 's1.jdx')

      expect(spectrum_of('attachment_id' => raw.id)[:spectra].first).to include(peak_source: 'edited')
    end

    it 'restricts a file lookup to the dataset of the file' do
      other = create(:container, parent: analysis, container_type: 'dataset', name: 'run 2')
      other_file = file('t.csv', 'upload.csv', on: other)

      data = spectrum_of('attachment_id' => other_file.id)

      expect(data).to include(processed: false)
      expect(data[:unprocessed].pluck(:dataset)).to eq [{ id: other.id, name: 'run 2' }]
    end
  end

  it 'uses the peak file when there is no edited one' do
    file('s1.peak.jdx', 'mcp/nmr1h.edit.jdx')

    expect(spectrum_of[:spectra].first).to include(file: include(filename: 's1.peak.jdx', processed_as: 'peak'))
  end

  it 'says so, and lists the raw files, when the spectrum was not processed yet' do
    raw = file('s1.jdx', 'spectra_file.jdx')

    data = spectrum_of

    expect(data).to include(processed: false)
    expect(data).not_to have_key(:spectra)
    expect(data[:unprocessed]).to match [
      include(dataset: { id: dataset.id, name: 'run 1' }, files: [include(id: raw.id, filename: 's1.jdx')],
              header: include(nucleus: '1H', solvent: 'Acetone'), note: a_string_including('not been processed')),
    ]
  end

  it 'returns the analysis alone when it has no files' do
    dataset

    expect(spectrum_of).to include(processed: false, analysis: include(id: analysis.id))
  end

  it 'says when the peaks were capped' do
    peaks = (1..600).map { |i| "#{i}.0, #{i}" }
    Tempfile.create(['peaks', '.jdx']) do |tmp|
      tmp.write(['##DATA TYPE=NMRPEAKTABLE', '##PEAKTABLE=(XY..XY)', *peaks, '##END='].join("\n"))
      tmp.flush
      create(:attachment, attachable: dataset, filename: 'big.peak.jdx', file_path: tmp.path, created_by: user.id)
    end

    spectrum = spectrum_of[:spectra].first

    expect(spectrum).to include(peaks_total: 600, peaks_truncated: true)
    expect(spectrum[:peaks].size).to eq 500
    expect(spectrum[:peaks].first[:x]).to eq 101.0
  end

  it 'gives the products of a reaction as the structures' do
    reaction = create(:reaction, creator: user, collections: [collection])
    product = create(:sample, creator: user, collections: [collection])
    ReactionsProductSample.create!(reaction: reaction, sample: product, position: 0)
    root = Container.create_root_container(containable: reaction)
    reaction_analysis = root.children.first.children.create!(container_type: 'analysis', name: 'IR')

    data = spectrum_of('analysis_id' => reaction_analysis.id)

    expect(data[:structures].pluck(:sample_id)).to eq [product.id]
    expect(data[:element]).to include(type: 'reaction', id: reaction.id)
  end

  it 'tells the model in the description that an interpretation is a suggestion to check' do
    expect(described_class.description).to include('your suggestion for a chemist to check, not a measurement')
    expect(described_class.annotations).to include(readOnlyHint: true)
  end

  describe 'arguments' do
    it 'needs exactly one of analysis_id and attachment_id' do
      expect(tool_error('get_spectrum', {})).to include('Give analysis_id or attachment_id')
      expect(tool_error('get_spectrum', 'analysis_id' => analysis.id, 'attachment_id' => 1))
        .to include('Give analysis_id or attachment_id, not both')
      expect(tool_error('get_spectrum', 'analysis_id' => 0)).to include('analysis_id must be an integer >= 1')
    end

    it 'refuses unknown arguments' do
      expect(tool_error('get_spectrum', 'analysis_id' => analysis.id, 'x' => 1)).to include('Unknown argument: x')
    end

    it 'refuses a file that is not in an analysis' do
      expect(tool_error('get_spectrum', 'attachment_id' => staged_upload.id)).to include('not found or not readable')
    end
  end

  describe 'access' do
    let(:foreign) { create(:sample, creator: other_user, collections: [create(:collection, user: other_user)]) }
    let(:foreign_analysis) { analyses_of(foreign).first }

    it 'refuses the analysis and the file of another user, and an id that is no analysis' do
      foreign_dataset = create(:container, parent: foreign_analysis, container_type: 'dataset')
      foreign_file = file('f.jdx', 'spectra_file.jdx', on: foreign_dataset, owner: other_user)

      expect(tool_error('get_spectrum', 'analysis_id' => foreign_analysis.id))
        .to eq "Analysis #{foreign_analysis.id} not found or not readable"
      expect(tool_error('get_spectrum', 'attachment_id' => foreign_file.id))
        .to eq "Attachment #{foreign_file.id} not found or not readable"
      expect(tool_error('get_spectrum', 'analysis_id' => dataset.id)).to include('not found or not readable')
    end

    it 'refuses an analysis of a sample shared below full detail' do
      owner_collection = create(:collection, user: other_user)
      shared = create(:sample, creator: other_user, collections: [owner_collection])
      create(:collection_share, collection: owner_collection, shared_with: user, permission_level: 0,
                                sample_detail_level: 3)

      expect(tool_error('get_spectrum', 'analysis_id' => analyses_of(shared).first.id))
        .to include('not found or not readable')
    end

    it 'allows an analysis shared at full detail' do
      owner_collection = create(:collection, user: other_user)
      shared = create(:sample, creator: other_user, collections: [owner_collection])
      create(:collection_share, collection: owner_collection, shared_with: user, permission_level: 0,
                                sample_detail_level: 10, wellplate_detail_level: 10, reaction_detail_level: 10,
                                screen_detail_level: 10)

      expect(tool_data('get_spectrum', 'analysis_id' => analyses_of(shared).first.id))
        .to include(element: include(id: shared.id))
    end

    it 'refuses an analysis outside the collections of the token' do
      narrow = user.api_tokens.create!(
        name: 'narrow',
        agent_permissions: { access: 'read', collections: { mode: 'selected',
                                                            items: [{ id: create(:collection, user: user).id,
                                                                      access: 'read' }] } },
      )

      expect(tool_error('get_spectrum', { 'analysis_id' => analysis.id },
                        as: Mcp::Server.new(user: user, api_token: narrow))).to include('not found or not readable')
    end
  end
end
