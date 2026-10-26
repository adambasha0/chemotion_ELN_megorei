# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Analysis::Yields do
  let(:reference) { build(:reactions_starting_material_sample, sample: build(:sample)) }

  def percent(equivalent, real_amount: 1.0, decoupled: false)
    sample = build(:sample, real_amount_value: real_amount, real_amount_unit: 'g', decoupled: decoupled)
    described_class.percent(build(:reactions_product_sample, sample: sample, equivalent: equivalent), reference)
  end

  it 'reads the stored equivalent, capped at 100 % as the ELN shows it' do
    expect([percent(0.7283), percent(1.3)]).to eq [[72.8, nil], [100.0, 130.0]]
  end

  it 'gives no yield when none is recorded' do
    expect([percent(nil), percent(0.0, real_amount: nil), percent(0.5, decoupled: true)]).to all(eq([nil, nil]))
    expect(percent(0.0)).to eq [0.0, nil]
  end
end
