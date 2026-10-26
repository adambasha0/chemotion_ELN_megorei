# frozen_string_literal: true

# Files and stubs shared by the specs of the MCP sample import tools (Mcp::Tools::SampleImport).
RSpec.shared_context 'with mcp sample import' do
  include_context 'with mcp file tools'

  # The structure editor's RDKit/PubChem layouts are not available here; OpenBabel's own molfile is the fallback.
  before do
    allow(RdkitExtensionService).to receive(:smiles_to_ctab).and_return(nil)
    allow(Chemotion::PubchemService).to receive(:molfile_from_smiles).and_return(nil)
    allow(Chemotion::CasLookupService).to receive(:fetch_by_cas).and_return({ smiles: nil })
    allow(Chemotion::CasLookupService).to receive(:fetch_by_cas).with('71-43-2').and_return({ smiles: 'c1ccccc1' })
  end

  let(:csv) do
    <<~CSV
      Compound Name;SMILES;CAS-No.;Amount;Unit;Purity;Storage;Comment
      Ethanol;CCO;;250;mg;98 %;Shelf 1;dry
      Benzene;;71-43-2;5 g;;0.99;;
      Broken;C1CC;;1;oz;;;
      Unknown;;;;;;;
    CSV
  end
  # A record OpenBabel cannot read: atom lines that are not atom lines.
  let(:bad_molfile) do
    "bad\n  x\n\n  2  0  0  0  0  0  0  0  0  0999 V2000\nthis is not an atom line\nnor this\nM  END"
  end

  def sdf_record(smiles: nil, molfile: nil, title: '', tags: {})
    ctab = molfile || Chemotion::OpenBabelService.smiles_to_molfile(smiles).sub(/\A[^\n]*/, title)
    data = tags.map { |tag, value| "> <#{tag}>\n#{value}\n\n" }.join
    "#{ctab.chomp}\n#{data}$$$$\n"
  end

  # A file uploaded through request_upload with the token.
  def upload(filename, content)
    path = Rails.root.join('tmp', "mcp-import-spec-#{SecureRandom.hex(4)}-#{filename}")
    File.binwrite(path, content)
    Mcp::Tools::Files::StagedUpload.create!(user: user, api_token_id: token.id, filename: filename, path: path)
  ensure
    FileUtils.rm_f(path)
  end

  def ethanol_sample_in(target)
    tool_data('import_samples', 'collection_id' => target.id, 'on_duplicate' => 'create',
                                'content_text' => "name,smiles\nOld ethanol,CCO\n")
    Sample.order(:id).last
  end

  def rows_by_number(result)
    result[:rows].index_by { |row| row[:row] }
  end
end
