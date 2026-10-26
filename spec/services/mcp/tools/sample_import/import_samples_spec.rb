# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::SampleImport::ImportSamples do
  include_context 'with mcp sample import'

  def import(arguments)
    tool_data('import_samples', { 'collection_id' => collection.id, 'content_text' => csv }.merge(arguments))
  end

  describe 'creating' do
    it 'creates exactly the ready rows and says why the others were skipped', :aggregate_failures do
      result = nil
      expect { result = import({}) }.to change(Sample, :count).by(2)

      rows = rows_by_number(result)
      expect(result).to include(created: 2, skipped: 2)
      expect(rows.transform_values { |row| row[:status] })
        .to eq(2 => 'created', 3 => 'created', 4 => 'skipped', 5 => 'skipped')
      expect(rows[4][:reason]).to include('not ready', '"oz" is not a unit')
      sample = rows[2][:sample]
      expect(sample).to include(short_label: be_present, url: include("/sample/#{sample[:id]}"))
    end

    it 'creates the samples as create_samples does, with the CAS number', :aggregate_failures do
      import({})

      ethanol = collection.samples.find_by(name: 'Ethanol')
      expect(ethanol).to have_attributes(target_amount_value: 0.25, target_amount_unit: 'g', purity: 0.98,
                                         location: 'Shelf 1', description: 'dry', decoupled: false)
      expect(ethanol.molecule.inchikey).to eq 'LFQSCWFLJHTTHZ-UHFFFAOYSA-N'
      expect(ethanol.collections).to include(Collection.get_all_collection_for_user(user.id))
      expect(collection.samples.find_by(name: 'Benzene').xref).to include('cas' => '71-43-2')
    end

    it 'imports only the rows asked for' do
      result = import('rows' => [3])

      expect(result).to include(created: 1, skipped: 0)
      expect(collection.samples.pluck(:name)).to eq ['Benzene']
    end

    it 'accepts ranges and refuses rows the file does not have' do
      expect(import('rows' => ['2-3'])[:created]).to eq 2
      expect(tool_error('import_samples', 'collection_id' => collection.id, 'content_text' => csv, 'rows' => [9]))
        .to include('No such rows with content: 9')
    end

    it 'imports SDF records with their molfile' do
      sdf = sdf_record(smiles: 'CCO', tags: { 'NAME' => 'Ethanol' }) + sdf_record(molfile: bad_molfile)
      result = import('content_text' => nil, 'upload_id' => upload('vendor.sdf', sdf).identifier)

      expect(result).to include(created: 1, skipped: 1)
      expect(collection.samples.first.molecule.sum_formular).to eq 'C2H6O'
    end

    it 'refuses more than the per-call limit without rows' do
      stub_const("#{described_class}::MAX_ROWS", 1)

      expect(tool_error('import_samples', 'collection_id' => collection.id, 'content_text' => csv))
        .to include('The file has 4 rows; import at most 1 per call')
    end
  end

  describe 'duplicates' do
    let!(:elsewhere) { create(:collection, user: user) }

    before { collection }

    it 'skips a structure the collection already has, by default' do
      existing = ethanol_sample_in(collection)

      rows = rows_by_number(import({}))

      expect(rows[2]).to include(status: 'skipped', reason: "already in the collection as #{existing.short_label}")
      expect(rows[3]).to include(status: 'created')
    end

    it 'skips one elsewhere only with skip_anywhere, and creates it with create', :aggregate_failures do
      ethanol_sample_in(elsewhere)

      expect(rows_by_number(import('on_duplicate' => 'skip_anywhere', 'rows' => [2]))[2])
        .to include(status: 'skipped', reason: /already in the ELN/)
      expect(rows_by_number(import('rows' => [2]))[2]).to include(status: 'created')
    end
  end

  describe 'access' do
    it 'refuses a collection the token may only read' do
      token.update!(agent_permissions: { access: 'write',
                                         collections: { mode: 'selected',
                                                        items: [{ id: collection.id, access: 'read' }] } })

      expect(tool_error('import_samples', 'collection_id' => collection.id, 'content_text' => csv))
        .to include('not found or not writable')
    end
  end

  describe 'action log' do
    it 'records every created sample and reverts them', :aggregate_failures do
      result = import({})
      action = AgentAction.order(:id).last

      ids = result[:rows].filter_map { |row| row.dig(:sample, :id) }
      expect(action.record_changes).to match_array(ids.map { |id| include('type' => 'Sample', 'id' => id) })

      Mcp::ActionReverter.new(action, user).call

      expect(Sample.where(id: ids)).to be_empty
    end
  end

  describe 'in propose mode' do
    let(:token) do
      user.api_tokens.create!(name: 'agent', agent_permissions: { access: 'write', collections: { mode: 'all' },
                                                                  write_mode: 'propose' })
    end

    it 'previews without writing and creates the samples once approved', :aggregate_failures do
      staged = upload('list.csv', csv)
      expect { call_tool('import_samples', 'collection_id' => collection.id, 'upload_id' => staged.identifier) }
        .to not_change(Sample, :count).and(not_change(Molecule, :count))

      action = AgentAction.order(:id).last
      expect(action).to have_attributes(status: 'pending')
      expect(action.proposal_preview['changes'].pluck('type')).to eq %w[Sample Sample]

      expect(Mcp::ProposalApprover.new(action.reload, user).call).to be true
      expect(collection.samples.pluck(:name)).to contain_exactly('Ethanol', 'Benzene')
    end
  end
end
