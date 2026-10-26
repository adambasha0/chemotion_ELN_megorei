# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Doe::Designs do
  it 'lists every combination with the first factor changing fastest' do
    expect(described_class.full_factorial([[1, 2], %w[a b c]]))
      .to eq [[1, 'a'], [2, 'a'], [1, 'b'], [2, 'b'], [1, 'c'], [2, 'c']]
  end

  describe '.latin_hypercube' do
    def hypercube(seed)
      described_class.latin_hypercube(3, 8, Random.new(seed), 20)
    end

    it 'puts one run in each stratum of every factor' do
      points, = hypercube(7)

      expect(points.transpose.map { |column| column.map { |value| (value * 8).floor }.sort })
        .to all(eq((0...8).to_a))
    end

    it 'gives the same runs for the same seed and keeps the most spread-out candidate' do
      points, distance = hypercube(7)

      expect([points, distance]).to eq hypercube(7)
      expect(distance).to eq described_class.min_distance(points)
      expect(hypercube(8).first).not_to eq points
    end
  end

  it 'varies one factor at a time from the baseline' do
    expect(described_class.one_factor_at_a_time([[20, 40, 60], [1, 2]], [40, 1]))
      .to eq [[40, 1], [20, 1], [60, 1], [40, 2]]
  end

  it 'measures how far factor columns are from orthogonal' do
    expect(described_class.max_correlation([[1, 1], [2, 2], [3, 3]])).to be_within(1e-12).of(1)
    expect(described_class.max_correlation([[-1, -1], [1, -1], [-1, 1], [1, 1]])).to eq 0
  end
end
