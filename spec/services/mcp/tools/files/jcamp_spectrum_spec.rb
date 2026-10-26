# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Files::JcampSpectrum do
  let(:edited) { Rails.root.join('spec/fixtures/mcp/nmr1h.edit.jdx').read }

  def peak_file(*lines, category: nil)
    ['##TITLE=x', '##DATA TYPE=NMRPEAKTABLE', (format('##$CSCATEGORY=%s', category) if category),
     "##NPOINTS=#{lines.size}", '##PEAKTABLE=(XY..XY)', *lines, '##END='].compact.join("\n")
  end

  describe 'a file edited in the ELN' do
    subject(:parsed) { described_class.parse(edited) }

    it 'reads the header of the original spectrum' do
      expect(parsed).to include(data_type: 'NMR SPECTRUM', nucleus: '1H', frequency_mhz: 400.13, solvent: 'CDCl3',
                                x_units: 'PPM')
    end

    it 'prefers the peaks edited in the ELN to the automatic ones' do
      expect(parsed).to include(peak_source: 'edited', peaks_total: 37)
      expect(parsed[:peaks].size).to eq 37
      expect(parsed).not_to have_key(:peaks_truncated)
    end

    it 'reads the multiplets with their couplings' do
      expect(parsed[:multiplets]).to eq [
        { label: 'A', shift: 6.4139, from: 6.1894, to: 6.5598, integral: 2.558, hydrogens: 1,
          multiplicity: 'quint', couplings_hz: [1.77] },
        { label: 'B', shift: 8.051, from: 7.7886, to: 8.3104, integral: 3.032, hydrogens: 2,
          multiplicity: 'ddd', couplings_hz: [0.67, 2.02, 37.41] },
        { label: 'C', shift: 14.9485, from: 14.707, to: 15.1951, integral: 1.5, hydrogens: 3, multiplicity: 's' },
      ]
    end

    it 'has no integrals when the record is empty' do
      expect(parsed).not_to have_key(:integrals)
    end
  end

  it 'falls back to the automatic peaks when the edited table is empty' do
    text = [peak_file(category: 'EDIT_PEAK'), peak_file('7.26, 100', '2.1, 50', category: 'AUTO_PEAK')].join("\n")

    expect(described_class.parse(text)).to include(peak_source: 'auto', peaks: [{ x: 7.26, y: 100.0 },
                                                                                { x: 2.1, y: 50.0 }])
  end

  it 'reads a plain peak table, several pairs per line' do
    parsed = described_class.parse(peak_file('7.26, 100.5; 2.1, 50', '1.0, -3e2 $$ comment'))

    expect(parsed).to include(peak_source: 'peak_table', peaks_total: 3)
    expect(parsed[:peaks]).to eq [{ x: 7.26, y: 100.5 }, { x: 2.1, y: 50.0 }, { x: 1.0, y: -300.0 }]
  end

  it 'reads peak assignments and prefers them' do
    text = "#{peak_file('7.26, 100')}\n##PEAK ASSIGNMENTS=(XYA)\n(7.26, 100, <H-2>)\n(2.1, 50, <CH3>) (1.0, 5)\n##END="

    expect(described_class.parse(text)).to include(
      peak_source: 'assigned',
      peaks: [{ x: 7.26, y: 100.0, assignment: 'H-2' }, { x: 2.1, y: 50.0, assignment: 'CH3' }, { x: 1.0, y: 5.0 }],
    )
  end

  it 'reads integrals' do
    text = ['##$OBSERVEDINTEGRALS= (X Y Z)', '(9.39, 10.3, 1.0, 22120.7)', '(1.0, 2.0, 3.0, 4.5)', '##END='].join("\n")

    expect(described_class.parse(text)[:integrals]).to eq [
      { from: 9.39, to: 10.3, area: 1.0, absolute_area: 22_120.7 },
      { from: 1.0, to: 2.0, area: 3.0, absolute_area: 4.5 },
    ]
  end

  it 'keeps the most intense peaks, in file order, when there are too many' do
    lines = (1..10).map { |i| "#{i}.0, #{i * 10}" }

    parsed = described_class.parse(peak_file(*lines), max_peaks: 3)

    expect(parsed).to include(peaks_total: 10, peaks_truncated: true)
    expect(parsed[:peaks].pluck(:x)).to eq [8.0, 9.0, 10.0]
  end

  it 'reports the solvent the ELN recorded for a peak file, but not the placeholder' do
    expect(described_class.parse(['##$CSSOLVENTNAME=- - -', '##END='].join("\n"))).not_to have_key(:solvent)
    expect(described_class.parse(['##$CSSOLVENTNAME=DMSO', '##END='].join("\n"))).to include(solvent: 'DMSO')
  end

  it 'returns only the header of a raw spectrum' do
    parsed = described_class.parse(Rails.root.join('spec/fixtures/spectra_file.jdx').read)

    expect(parsed).to eq(data_type: 'NMR SPECTRUM', nucleus: '1H', frequency_mhz: 400.13, solvent: 'Acetone',
                         x_units: 'HZ')
  end

  it 'copes with text that is no JCAMP' do
    expect(described_class.parse('hello')).to eq({})
    expect(described_class.parse(nil)).to eq({})
  end
end
