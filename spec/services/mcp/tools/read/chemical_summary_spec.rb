# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Read::ChemicalSummary do
  it 'reads the first entry of the chemical_data array' do
    data = [{ 'safetyPhrases' => { 'pictograms' => ['GHS09'], 'h_statements' => { 'H410' => ' Very toxic.' } } }]

    summary = described_class.summarize(data)

    expect(summary).to include(pictograms: ['GHS09 (environment)'], hazard_statements: { 'H410' => 'Very toxic.' })
    expect(described_class.hazard_data?(summary)).to be true
  end

  it 'keeps unknown pictogram codes and takes the signal word from the phrases when present' do
    summary = described_class.summarize('safetyPhrases' => { 'pictograms' => ['GHS99'], 'signal_word' => 'Warning' })

    expect(summary).to include(pictograms: ['GHS99'], signal_word: 'Warning')
  end

  it 'copes with nil, empty and malformed data' do
    [nil, [], {}, [nil], 'text', [{ 'safetyPhrases' => 'x', 'safetySheetPath' => 'a/b.pdf' }]].each do |data|
      summary = described_class.summarize(data)
      expect(described_class.hazard_data?(summary)).to be false
    end
  end
end
