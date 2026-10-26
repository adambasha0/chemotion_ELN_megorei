# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Doe::Fractional do
  def design(factors, runs)
    described_class.options(factors).find { |option| option.runs == runs }
  end

  # Resolutions of the published table of minimum aberration designs.
  it 'gives every design of the catalogue its published resolution' do
    published = {
      [3, 4] => 'III', [4, 8] => 'IV', [5, 8] => 'III', [5, 16] => 'V', [6, 8] => 'III', [6, 16] => 'IV',
      [6, 32] => 'VI', [7, 8] => 'III', [7, 16] => 'IV', [7, 32] => 'IV', [7, 64] => 'VII', [8, 16] => 'IV',
      [8, 32] => 'IV', [8, 64] => 'V', [9, 16] => 'III', [9, 32] => 'IV', [9, 64] => 'IV', [10, 16] => 'III',
      [10, 32] => 'IV', [10, 64] => 'IV', [11, 16] => 'III', [11, 32] => 'IV', [11, 64] => 'IV'
    }

    expect(published.keys.to_h { |factors, runs| [[factors, runs], design(factors, runs).resolution_text] })
      .to eq published
  end

  it 'builds orthogonal two-level matrices with distinct runs' do
    matrices = described_class::CATALOGUE.flat_map do |factors, designs|
      designs.keys.map { |runs| described_class.matrix(design(factors, runs)) }
    end

    expect(matrices).to all(satisfy do |matrix|
      columns = matrix.transpose
      matrix.uniq.size == matrix.size &&
        columns.combination(2).all? { |first, second| first.zip(second).sum { |a, b| a * b }.zero? }
    end)
  end

  it 'reports the generators, defining relation and aliases of a fraction' do
    fraction = design(5, 8)

    expect([fraction.generator_texts, fraction.words.map { |word| described_class.text(word) }])
      .to eq [['D = AB', 'E = AC'], %w[ABD ACE BCDE]]
    expect(described_class.aliases(fraction)).to include('A = BD = CE', 'D = AB', 'E = AC', 'BC = DE')
  end
end
