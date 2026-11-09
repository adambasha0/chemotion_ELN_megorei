# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'ImportWellplateSpreadsheet' do
  let!(:attachment) { create(:attachment, file_path: file_path) }
  let!(:wellplate) { create(:wellplate, :with_wells, attachments: [attachment]) }
  let(:import) { Import::ImportWellplateSpreadsheet.new(wellplate_id: wellplate.id, attachment_id: attachment.id) }

  describe '.process' do
    context 'when receiving wrong extension' do
      let(:expected_error_messsage) { ["Can not process this type of file, must be '.xlsx'."].join("\n") }
      let(:file_path) { Rails.root.join('spec/fixtures/import/wrong.txt') }

      it 'raises an exception' do
        expect { import.process! }.to raise_error(StandardError, expected_error_messsage)
      end
    end

    context 'when headers are missing' do
      let(:expected_error_messsage) do
        list = ["'Position' must be in cell A1.", "'Sample' must be in cell B1.", "'Molarity' must be in cell E1."]
        list.join("\n")
      end
      let(:file_path) { Rails.root.join('spec/fixtures/import/wellplate_missing_headers.xlsx') }

      it 'raises an exception' do
        expect { import.process! }.to raise_error(StandardError, expected_error_messsage)
      end
    end

    context 'when prefixes are missing' do
      let(:expected_error_messsage) do
        ["'_Value 'and '_Unit' prefixes don't match up.", 'Prefixes must be unique.'].join("\n")
      end
      let(:file_path) { Rails.root.join('spec/fixtures/import/wellplate_missing_prefix.xlsx') }

      it 'raises an exception' do
        expect { import.process! }.to raise_error(StandardError, expected_error_messsage)
      end
    end

    context 'when the sheet leaves rows blank' do
      let(:file_path) { Rails.root.join('spec/fixtures/import/wellplate_missing_wells.xlsx') }
      let!(:wellplate) do
        create(:wellplate, :with_wells, readout_titles: %w[Readout1 Readout2], attachments: [attachment])
      end

      it 'imports the listed wells and leaves the others as they were' do
        before = wellplate.wells.find_by(position_x: 3, position_y: 1).readouts
        import.process!

        expect(wellplate.wells.reload.to_a.count { |well| well.readouts != before }).to eq 94
        expect(wellplate.wells.find_by(position_x: 3, position_y: 1).readouts).to eq before
      end
    end

    context 'when a sheet that lists some wells names other readouts than wells it leaves out hold' do
      let(:file_path) { Rails.root.join('spec/fixtures/import/wellplate_listed_wells.xlsx') }
      let(:expected_error_messsage) do
        'The sheet names the readouts Readout1, Readout2, but 90 wells it does not list hold values under ' \
          'Activity, Compound Concentration. List those wells too, or use the same readout names.'
      end

      it 'refuses the sheet and changes nothing' do
        before = wellplate.wells.order(:id).pluck(:readouts)

        expect { import.process! }.to raise_error(StandardError, expected_error_messsage)
        expect(wellplate.reload.readout_titles).to eq ['Activity', 'Compound Concentration']
        expect(wellplate.wells.order(:id).pluck(:readouts)).to eq before
      end
    end

    context 'when the sheet lists only some wells' do
      let(:file_path) { Rails.root.join('spec/fixtures/import/wellplate_listed_wells.xlsx') }
      let!(:wellplate) { create(:wellplate, attachments: [attachment]) }

      it 'creates and fills just those wells' do
        import.process!

        expect(wellplate.reload.ordered_wells.pluck(:position_x, :position_y)).to eq((1..6).map { |x| [x, 1] })
        expect(wellplate.ordered_wells.first.readouts).to eq [
          { 'value' => 0.11, 'unit' => 'mg' }, { 'value' => 1, 'unit' => 'GW' }
        ]
      end
    end

    context 'when positions are invalid' do
      let(:expected_error_messsage) do
        ['Row 3: well A13 is outside the 12 x 8 plate.', 'Row 4: well a1 is listed twice.',
         "Row 5: 'well 4' is not a well position.", 'Row 6: the position is empty.'].join("\n")
      end
      let(:file_path) { Rails.root.join('spec/fixtures/import/wellplate_invalid_positions.xlsx') }

      it 'raises an exception and imports nothing' do
        expect { import.process! }.to raise_error(StandardError, expected_error_messsage)
        expect(wellplate.reload.readout_titles).to eq ['Activity', 'Compound Concentration']
      end
    end

    context 'with multiple errors in file' do
      let(:expected_error_messsage) do
        list = ["'Position' must be in cell A1.", "'Smiles' must be in cell D1.", "'Molarity' must be in cell E1."]
        list.join("\n")
      end
      let(:file_path) { Rails.root.join('spec/fixtures/import/wellplate_multiple_errors.xlsx') }

      it 'only raises the first error' do
        expect { import.process! }.to raise_error(StandardError, expected_error_messsage)
      end
    end

    context 'with valid data' do
      let(:file_path) { Rails.root.join('spec/fixtures/import/wellplate_import_template.xlsx') }

      before do
        import.process!
        wellplate.reload
      end

      it 'imports headers' do
        expect(wellplate.readout_titles).to eq %w[Readout1 Readout2]
      end

      it 'imports well readouts' do # rubocop:disable RSpec/MultipleExpectations
        expected_readouts = (1..96).map do |x|
          [{ value: "0.#{x}".to_f,
             unit: 'mg' }.stringify_keys,
           { value: "#{x}.00".to_f,
             unit: 'GW' }.stringify_keys]
        end

        expect(wellplate.wells.count).to eq 96
        expect(wellplate.ordered_wells.pluck(:readouts)).to eq expected_readouts
      end
    end

    context 'with molarity values' do
      let(:file_path) { Rails.root.join('spec/fixtures/import/wellplate_import_template.xlsx') }

      before do
        import.process!
        wellplate.reload
      end

      it 'imports molarity values as sample molarity_value' do
        wellplate.wells.each do |well|
          expect(well.sample.molarity_value).to be > 0.0
        end
      end
    end

    context 'when molarity column is empty' do
      let(:file_path) { Rails.root.join('spec/fixtures/import/wellplate_import_template.xlsx') }

      before do
        import.process!
        wellplate.reload
      end

      it 'imports wells successfully with molarity values' do
        expect(wellplate.wells.count).to eq 96
        expect(wellplate.readout_titles).to eq %w[Readout1 Readout2]
      end
    end

    context 'when the wellplate has no size yet' do
      # WellPosition.from_dimension(0, 0) is empty, so without an explicit guard
      # the position check would pass any sheet and then create wells at
      # positions the (nonexistent) grid cannot hold.
      let!(:wellplate) { create(:wellplate, width: 0, height: 0, attachments: [attachment]) }
      let(:file_path) { Rails.root.join('spec/fixtures/import/wellplate_import_template_with_molarity.xlsx') }

      it 'refuses the import' do
        expect { import.process! }.to raise_error(StandardError, /Set the wellplate size before importing/)
      end

      it 'creates no wells' do
        expect { import.process! }.to raise_error(StandardError)
        expect(wellplate.reload.wells).to be_empty
      end
    end

    context 'when a well has no sample' do
      let!(:wellplate) { create(:wellplate, attachments: [attachment]) }
      let(:file_path) { Rails.root.join('spec/fixtures/import/wellplate_import_template_with_molarity.xlsx') }

      it 'does not raise and marks molarity as discarded' do
        expect { import.process! }.not_to raise_error
        expect(import.molarity_discarded).to be true
      end

      it 'still imports readouts without setting a sample or molarity' do
        import.process!
        wellplate.reload

        expect(wellplate.wells.count).to eq 96
        wellplate.wells.each { |well| expect(well.sample).to be_nil }
      end
    end
  end
end
