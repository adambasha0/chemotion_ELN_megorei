# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Files::ChmoKinds do
  {
    '1H NMR' => 'CHMO:0000593 | 1H nuclear magnetic resonance spectroscopy (1H NMR)',
    'proton nmr' => 'CHMO:0000593 | 1H nuclear magnetic resonance spectroscopy (1H NMR)',
    '13C NMR' => 'CHMO:0000595 | 13C nuclear magnetic resonance spectroscopy (13C NMR)',
    'MS' => 'CHMO:0000470 | mass spectrometry (MS)',
    'infrared absorption spectroscopy' => 'CHMO:0000630 | infrared absorption spectroscopy (IR)',
    'CHMO:0001075' => 'CHMO:0001075 | elemental analysis (EA)',
    ' CHMO:0001007 | thin-layer chromatography (TLC)' => 'CHMO:0001007 | thin-layer chromatography (TLC)',
  }.each do |input, stored|
    it "maps #{input.inspect} to the stored term" do
      expect(described_class.resolve!(input)).to eq stored
    end
  end

  it 'names the candidates of an ambiguous kind' do
    expect { described_class.resolve!('NMR') }
      .to raise_error(Mcp::ToolError, /matches several analysis kinds.*CHMO:0000591/)
  end

  it 'suggests kinds for a misspelt one' do
    expect { described_class.resolve!('elemental analysys') }
      .to raise_error(Mcp::ToolError, /Did you mean: elemental analysis \(EA\) = CHMO:0001075/)
  end

  it 'labels a stored kind as the ELN shows it' do
    expect(described_class.label('CHMO:0000593 | 1H nuclear magnetic resonance spectroscopy (1H NMR)')).to eq '1H NMR'
  end
end
