# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Analysis::AnalysisKinds do
  it 'shortens an ontology term to its abbreviation' do
    labels = ['CHMO:0000593 | 1H nuclear magnetic resonance spectroscopy (1H NMR)', 'CHMO:0000470 | mass spectrometry',
              'IR', nil].map { |kind| described_class.label(kind) }

    expect(labels).to eq ['1H NMR', 'mass spectrometry', 'IR', 'unspecified']
  end

  it 'counts the analyses of each sample by kind' do
    sample = create(:sample)
    analyses = sample.container.children.find_by(container_type: 'analyses')
    create(:analysis_container, parent: analyses,
                                extended_metadata: { 'kind' => 'CHMO:0000470 | mass spectrometry (MS)' })

    expect(described_class.by_sample([sample.id])).to eq(sample.id => { '13C NMR' => 1, 'MS' => 1 })
  end
end
