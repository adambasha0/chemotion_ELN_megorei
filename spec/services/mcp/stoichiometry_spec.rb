# frozen_string_literal: true

require 'rails_helper'

# The expected numbers come from the frontend models: spec/javascripts/packs/src/models/StoichiometryFixture.spec.js
# computes them with Sample.js and ReactionDetailsScheme.js and pins the same fixture.
RSpec.describe Mcp::Stoichiometry do
  fixture = JSON.parse(Rails.root.join('spec/fixtures/mcp/stoichiometry.json').read)

  def material(input)
    described_class::Material.new(
      value: input['value'], unit: input['unit'] || 'g', molecular_weight: input['molecular_weight'],
      purity: input['purity'], density: input['density'] || 0.0, molarity: input['molarity'] || 0.0,
      coefficient: input['coefficient']
    )
  end

  # Mirrors the steps of the JS spec: amounts from equivalents, equivalents, then an optional rescale.
  def compute(test_case)
    inputs = test_case['materials']
    materials = with_equivalents(inputs)
    equivalents = materials.map { |each| described_class.equivalent(each, materials[reference_index(inputs)]) }
    materials = scaled(inputs, materials, test_case['scale']) if test_case['scale']
    reference = materials[reference_index(inputs)]
    inputs.each_with_index.to_h do |input, index|
      [input['id'], values(input, materials[index], equivalents[index], reference)]
    end
  end

  def reference_index(inputs)
    inputs.index { |input| input['reference'] }
  end

  def with_equivalents(inputs)
    materials = inputs.map { |input| material(input) }
    reference = materials[reference_index(inputs)]
    materials.zip(inputs).map do |each, input|
      input['equivalent'] ? described_class.amount_from_equivalent(each, input['equivalent'], reference) : each
    end
  end

  # Locked equivalents: every amount but the products' follows the reference.
  def scaled(inputs, materials, scale)
    reference = materials[reference_index(inputs)]
    factor = described_class.scale_factor(reference, reference.with_amount(scale['value'], scale['unit']))
    materials.zip(inputs).map { |each, input| input['role'] == 'product' ? each : described_class.scale(each, factor) }
  end

  def values(input, material, equivalent, reference)
    amounts = material.value ? amounts(material) : {}
    return amounts.merge('equivalent' => equivalent) unless input['role'] == 'product'

    produced = described_class.product_yield(material, reference)
    amounts.merge('max_amount_g' => described_class.max_amount(material, reference),
                  'yield' => produced && [produced, 1.0].min).compact
  end

  def amounts(material)
    { 'amount_g' => material.amount_g, 'amount_l' => material.amount_l, 'amount_mol' => material.amount_mol }
  end

  def matching(expected)
    expected.transform_values do |values|
      values.transform_values { |value| value.nil? ? be_nil : be_within(1e-9 * [value.abs, 1].max).of(value) }
    end
  end

  fixture['cases'].each do |test_case|
    it "matches the frontend for #{test_case['name']}" do
      expect(compute(test_case)).to match(matching(test_case['expected']))
    end
  end
end
