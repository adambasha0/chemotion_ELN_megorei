# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::SampleImport::PreviewImport do
  include_context 'with mcp sample import'

  def preview(arguments)
    tool_data('preview_import', { 'collection_id' => collection.id }.merge(arguments))
  end

  describe 'CSV' do
    let(:result) { preview('content_text' => csv) }
    let(:rows) { rows_by_number(result) }

    it 'suggests a mapping from the headers' do
      expect(result).to include(format: 'csv', columns: include('Compound Name', 'CAS-No.'), unmapped_columns: [])
      expect(result[:column_mapping]).to eq(
        'Compound Name' => 'name', 'SMILES' => 'smiles', 'CAS-No.' => 'cas', 'Amount' => 'target_amount',
        'Unit' => 'target_amount_unit', 'Purity' => 'purity', 'Storage' => 'location', 'Comment' => 'description'
      )
    end

    it 'numbers the rows as in the sheet and counts them' do
      expect(rows.keys).to eq [2, 3, 4, 5]
      expect(result[:summary]).to include(rows: 4, ready: 2, with_errors: 2)
    end

    it 'reads a SMILES row with its amount and a percent purity as a fraction', :aggregate_failures do
      expect(rows[2]).to include(ready: true, errors: [])
      expect(rows[2][:fields]).to include('name' => 'Ethanol', 'purity' => 0.98, 'location' => 'Shelf 1',
                                          'description' => 'dry', 'target_amount' => { value: 250, unit: 'mg' })
      expect(rows[2][:warnings]).to include(a_string_including('purity: read as the fraction 0.98'))
      expect(rows[2][:structure]).to include(status: 'resolved', source: 'smiles', formula: 'C2H6O',
                                             inchikey: 'LFQSCWFLJHTTHZ-UHFFFAOYSA-N', smiles: 'CCO')
    end

    it 'resolves a CAS row online and reads an amount with its unit in one cell', :aggregate_failures do
      expect(rows[3]).to include(ready: true)
      expect(rows[3][:fields]).to include('cas' => '71-43-2', 'target_amount' => { value: 5, unit: 'g' })
      expect(rows[3][:structure]).to include(status: 'resolved', source: 'cas', formula: 'C6H6')
      expect(rows[3][:warnings]).to include(a_string_including('looked up online from CAS 71-43-2'))
    end

    it 'reports an unknown unit, a bad SMILES and a missing structure as errors', :aggregate_failures do
      expect(rows[4]).to include(ready: false, structure: include(status: 'failed', problem: /invalid SMILES/))
      expect(rows[4][:errors]).to include(a_string_including('"oz" is not a unit'), a_string_including('structure:'))
      expect(rows[5]).to include(ready: false, structure: { status: 'none' })
      expect(rows[5][:errors]).to include(a_string_including('no structure'))
    end

    it 'takes rows without a structure as ready when asked to decouple them' do
      result = preview('content_text' => csv, 'decouple_missing_structures' => true)

      expect(rows_by_number(result)[5]).to include(ready: true, warnings: include(/created without one/))
    end

    it 'follows a column_mapping over the suggestion' do
      result = preview('content_text' => csv, 'column_mapping' => { 'Comment' => 'ignore', 'Storage' => 'name',
                                                                    'Compound Name' => 'external_label' })

      expect(result[:column_mapping]).to include('Storage' => 'name', 'Compound Name' => 'external_label')
      expect(result[:unmapped_columns]).to eq ['Comment']
      expect(rows_by_number(result)[2][:fields]).to include('name' => 'Shelf 1', 'external_label' => 'Ethanol')
    end

    it 'refuses a mapping to an unknown field or column' do
      error = tool_error('preview_import', 'collection_id' => collection.id, 'content_text' => csv,
                                           'column_mapping' => { 'Nope' => 'name', 'SMILES' => 'colour' })

      expect(error).to include('"Nope" is not a column', '"colour": not a field')
    end

    it 'checks only max_rows rows' do
      result = preview('content_text' => csv, 'max_rows' => 2)

      expect(result).to include(total_rows: 4, previewed_rows: 2, truncated: true)
    end

    it 'writes nothing, not even molecules' do
      expect { preview('content_text' => csv.sub('CCO', 'CCCCCCCCCCCCCCCCO')) }
        .to not_change(Molecule, :count).and(not_change(Sample, :count))
    end
  end

  describe 'SDF' do
    let(:sdf) do
      sdf_record(smiles: 'CCO', tags: { 'NAME' => 'Ethanol', 'EXTERNAL_LABEL' => 'V-1', 'PURITY' => '99' }) +
        sdf_record(smiles: 'c1ccccc1', title: 'Benzene') +
        sdf_record(smiles: 'CC(C)=O') +
        sdf_record(molfile: bad_molfile, tags: { 'NAME' => 'Broken' })
    end
    let(:result) { preview('upload_id' => upload('vendor.sdf', sdf).identifier) }
    let(:rows) { rows_by_number(result) }

    it 'reads every record with its data tags', :aggregate_failures do
      expect(result).to include(format: 'sdf', filename: 'vendor.sdf', columns: %w[NAME EXTERNAL_LABEL PURITY])
      expect(result[:column_mapping]).to eq('NAME' => 'name', 'EXTERNAL_LABEL' => 'external_label',
                                            'PURITY' => 'purity')
      expect(rows[1][:fields]).to include('name' => 'Ethanol', 'external_label' => 'V-1', 'purity' => 0.99)
      expect(rows[1][:structure]).to include(source: 'molfile', inchikey: 'LFQSCWFLJHTTHZ-UHFFFAOYSA-N')
    end

    it 'names a record without a name tag by its title, and warns when there is neither' do
      expect(rows[2]).to include(ready: true, fields: include('name' => 'Benzene'))
      expect(rows[3]).to include(ready: true, warnings: include('no name'))
      expect(rows[3][:structure]).to include(formula: 'C3H6O')
    end

    it 'reports a molfile OpenBabel cannot read' do
      expect(rows[4]).to include(ready: false, structure: include(status: 'failed', problem: /invalid molfile/))
    end

    it 'takes SDF text inline too' do
      expect(preview('content_text' => sdf)[:summary]).to include(rows: 4, ready: 3)
    end
  end

  describe 'XLSX' do
    let(:xlsx) do
      package = Axlsx::Package.new
      package.workbook.add_worksheet(name: 'sample') do |sheet|
        sheet.add_row ['sample name', 'smiles', 'target amount', 'target unit', 'density']
        sheet.add_row ['Acetone', 'CC(C)=O', 2.5, 'ml', 0.79]
      end
      package.to_stream.read
    end

    it 'reads the sample sheet with the headers of the ELN import template' do
      result = preview('upload_id' => upload('list.xlsx', xlsx).identifier)

      expect(result).to include(format: 'xlsx', summary: include(rows: 1, ready: 1))
      expect(result[:rows].first[:fields])
        .to include('name' => 'Acetone', 'density' => 0.79, 'target_amount' => { value: 2.5, unit: 'ml' })
    end
  end

  describe 'duplicates' do
    let!(:elsewhere) { create(:collection, user: user) }
    let(:stranger_collection) { create(:collection, user: other_user) }

    it 'lists samples with the same structure in the collection and elsewhere, not unreadable ones' do
      in_collection = ethanol_sample_in(collection)
      other = ethanol_sample_in(elsewhere)
      create(:sample, creator: other_user, collections: [stranger_collection], molecule: in_collection.molecule)

      duplicates = rows_by_number(preview('content_text' => csv))[2][:duplicates]

      expect(duplicates[:in_collection].pluck(:id)).to eq [in_collection.id]
      expect(duplicates[:elsewhere].pluck(:id)).to eq [other.id]
      expect(duplicates[:in_collection].first).to include(short_label: in_collection.short_label, url: be_present)
    end

    it 'warns about a structure that comes twice in the file' do
      result = preview('content_text' => "name,smiles\nA,CCO\nB,OCC\n")

      expect(rows_by_number(result)[3][:warnings]).to include('same structure as row 2')
    end
  end

  describe 'access' do
    it 'refuses a collection the user cannot read' do
      error = tool_error('preview_import', 'collection_id' => create(:collection, user: other_user).id,
                                           'content_text' => csv)

      expect(error).to include('not found or not readable')
    end

    it 'says when the token may only read the collection' do
      token.update!(agent_permissions: { access: 'write',
                                         collections: { mode: 'selected',
                                                        items: [{ id: collection.id, access: 'read' }] } })

      expect(preview('content_text' => csv)[:collection]).to include(writable: false)
    end

    it 'does not read an upload made with another token' do
      other_token = user.api_tokens.create!(name: 'other', agent_permissions: token.agent_permissions)
      staged = staged_upload('upload.csv', api_token: other_token)

      expect(tool_error('preview_import', 'collection_id' => collection.id, 'upload_id' => staged.identifier))
        .to include('has no uploaded file')
    end
  end
end
