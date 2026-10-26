# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Read::GetStructureImage do
  include_context 'with mcp read tools'

  let(:svg) do
    '<svg xmlns="http://www.w3.org/2000/svg" width="200" height="100" viewBox="0 0 200 100">' \
      '<rect x="20" y="20" width="160" height="60" fill="#336699"/></svg>'
  end
  let(:public_dir) { Pathname.new(Dir.mktmpdir) }
  let(:molecule) { create(:molecule, cano_smiles: 'O', iupac_name: 'water') }
  let!(:sample) do
    create(:sample, name: 'Water batch', creator: user, collections: [own_collection], molecule: molecule)
  end
  let(:tool) { described_class.new(user: user) }

  before do
    %w[samples molecules reactions].each { |directory| FileUtils.mkdir_p(public_dir.join('images', directory)) }
    allow(Rails).to receive(:public_path).and_return(public_dir)
  end

  after { FileUtils.remove_entry(public_dir) }

  def store(directory, name, content = svg)
    public_dir.join('images', directory, name).write(content)
  end

  def set_columns(record, **attributes)
    record.update_columns(**attributes) # rubocop:disable Rails/SkipsModelValidations
  end

  def run(arguments, as: tool)
    as.call({ 'id' => sample.id }.merge(arguments))
  end

  def decode(output)
    Magick::Image.from_blob(Base64.strict_decode64(output.content.first[:data])).first
  end

  describe 'samples' do
    before do
      set_columns(sample, sample_svg_file: 'own.svg')
      store('samples', 'own.svg')
    end

    it 'returns the stored drawing as a PNG with its metadata' do
      output = run({})

      expect(output.content.first).to include(type: 'image', mimeType: 'image/png')
      expect(decode(output).columns).to eq 400
      expect(output.structured).to eq(
        element_type: 'sample', id: sample.id, short_label: sample.short_label, name: 'Water batch',
        smiles: 'O', source: 'sample_svg'
      )
    end

    it 'honours size and caps it at 1200' do
      expect(decode(run('size' => 100)).columns).to eq 100
      expect(decode(run('size' => 5000)).columns).to eq 1200
    end

    it 'rejects a size below the minimum and an unknown element_type' do
      expect { run('size' => 5) }.to raise_error(Mcp::ToolError, /size must be an integer/)
      expect { run('element_type' => 'wellplate') }.to raise_error(Mcp::ToolError, /element_type must be one of/)
    end

    it 'is reachable through the server as an image content block' do
      result = call_tool('get_structure_image', 'id' => sample.id)

      expect(result[:isError]).to be false
      expect(result[:content].pluck(:type)).to include('image')
    end
  end

  describe 'fallback to the molecule drawing' do
    before do
      set_columns(molecule, molecule_svg_file: 'mol.svg')
      set_columns(sample, sample_svg_file: nil)
      store('molecules', 'mol.svg')
    end

    it 'uses the molecule drawing when the sample has none' do
      expect(run({}).structured).to include(source: 'molecule_svg')
    end

    it 'does not show the backbone molecule for a polymer sample' do
      set_columns(molecule, is_partial: true)
      set_columns(sample, molfile: 'polymer molfile')

      expect { run({}) }.to raise_error(Mcp::ToolError, /has no stored structure image/)
    end

    it 'reports a missing file as a tool error' do
      public_dir.join('images', 'molecules', 'mol.svg').delete

      expect(tool_error('get_structure_image',
                        'id' => sample.id)).to eq "Sample #{sample.id} has no stored structure image"
    end

    it 'ignores a file name that is not a plain file name' do
      set_columns(sample, sample_svg_file: '../molecules/mol.svg')
      store('molecules', 'mol.svg')

      expect(run({}).structured).to include(source: 'molecule_svg')
    end
  end

  describe 'molecules' do
    before do
      set_columns(molecule, molecule_svg_file: 'mol.svg')
      store('molecules', 'mol.svg')
    end

    it 'returns the drawing of a molecule used by a readable sample' do
      output = run({ 'element_type' => 'molecule', 'id' => molecule.id })

      expect(output.structured).to eq(element_type: 'molecule', id: molecule.id, name: 'water', smiles: 'O',
                                      source: 'molecule_svg')
    end

    it 'refuses a molecule that only occurs in samples the user cannot read' do
      foreign = create(:molecule, cano_smiles: 'CC')
      create(:sample, creator: other_user, collections: [foreign_collection], molecule: foreign)

      expect { run({ 'element_type' => 'molecule', 'id' => foreign.id }) }
        .to raise_error(Mcp::ToolError, /Molecule #{foreign.id} not found or not readable/)
    end

    it 'refuses a molecule of a restricted agent token' do
      other = create(:collection, user: user)
      restricted = described_class.new(user: user, permissions: restricted_to(other.id))

      expect { run({ 'element_type' => 'molecule', 'id' => molecule.id }, as: restricted) }
        .to raise_error(Mcp::ToolError, /not found or not readable/)
    end
  end

  describe 'reactions' do
    let(:reaction) { create(:reaction, name: 'Esterification', creator: user, collections: [own_collection]) }

    before do
      set_columns(reaction, reaction_svg_file: 'scheme.svg')
      store('reactions', 'scheme.svg')
    end

    it 'returns the reaction scheme' do
      output = run({ 'element_type' => 'reaction', 'id' => reaction.id })

      expect(output.structured).to include(element_type: 'reaction', short_label: reaction.short_label,
                                           name: 'Esterification', source: 'reaction_svg')
    end

    it 'refuses a scheme whose materials are shared with a restricted sample detail level' do
      foreign = create(:reaction, creator: other_user, collections: [foreign_collection])
      set_columns(foreign, reaction_svg_file: 'scheme.svg')
      share(foreign_collection, reaction: 10, sample: 5)

      expect { run({ 'element_type' => 'reaction', 'id' => foreign.id }) }
        .to raise_error(Mcp::ToolError, /sample detail level is restricted/)
    end
  end

  describe 'permissions' do
    let(:foreign_sample) { create(:sample, creator: other_user, collections: [foreign_collection]) }

    before do
      set_columns(foreign_sample, sample_svg_file: 'own.svg')
      store('samples', 'own.svg')
    end

    it 'refuses a sample of another user' do
      expect(tool_error('get_structure_image', 'id' => foreign_sample.id)).to include('not found or not readable')
    end

    it 'refuses a sample shared with a restricted detail level' do
      share(foreign_collection, sample: 5)

      expect(tool_error('get_structure_image', 'id' => foreign_sample.id)).to include('restricted detail level')
    end

    it 'returns a sample shared at full detail' do
      share(foreign_collection)

      expect(run({ 'id' => foreign_sample.id }).structured).to include(id: foreign_sample.id)
    end

    it 'refuses a sample outside the collections a restricted agent token allows' do
      other = create(:collection, user: user)
      restricted = described_class.new(user: user, permissions: restricted_to(other.id))

      expect { run({}, as: restricted) }.to raise_error(Mcp::ToolError, /not found or not readable/)
    end
  end
end
