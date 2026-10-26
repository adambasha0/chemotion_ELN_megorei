# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Doe::LinearModel do
  let(:term) { Mcp::Tools::Doe::LinearModel::Term }
  # A 2^2 factorial with two center points: 63 + 10 T + 3 E plus residuals orthogonal to both.
  let(:coded) { [[-1, -1], [1, -1], [-1, 1], [1, 1], [0, 0], [0, 0]] }
  let(:response) { [51.0, 69.0, 55.0, 77.0, 62.0, 64.0] }
  let(:model) { described_class.new([term.new('T', [0]), term.new('E', [1])], coded, response).fit }

  def about(*values)
    values.map { |value| a_value_within(1e-9).of(value) }
  end

  it 'estimates the coefficients by least squares' do
    expect(model.coefficients).to match(about(63, 10, 3))
  end

  it 'gives the standard errors, R² and residual degrees of freedom' do
    # SSE = 6 over 3 df; (X'X)^-1 has 1/6 for the intercept and 1/4 for each factor.
    expect([model.df, model.sse]).to match([3, a_value_within(1e-9).of(6)])
    expect(model.standard_errors).to match(about(Math.sqrt(2.0 / 6), Math.sqrt(0.5), Math.sqrt(0.5)))
    expect(model.r_squared).to be_within(1e-12).of(1 - (6.0 / 442))
  end

  it 'predicts with a standard error' do
    expect(model.predict([1, 1])).to match(about(76, Math.sqrt(4.0 / 3)))
  end

  it 'drops a term that earlier terms already span' do
    aliased = described_class.new([term.new('T', [0]), term.new('E', [1]), term.new('T x E', [0, 1]),
                                   term.new('T again', [0])], coded, response)

    expect([aliased.terms.map(&:name), aliased.aliased.map(&:name)]).to eq [['T', 'E', 'T x E'], ['T again']]
  end

  it 'computes p-values from the t distribution' do
    expect(Mcp::Tools::Doe::Distributions.t_two_sided(2.228139, 10)).to be_within(1e-5).of(0.05)
    expect(Mcp::Tools::Doe::Distributions.t_critical(10)).to be_within(1e-5).of(2.228139)
    expect(Mcp::Tools::Doe::Distributions.f_upper(4.964603, 1, 10)).to be_within(1e-5).of(0.05)
  end
end
