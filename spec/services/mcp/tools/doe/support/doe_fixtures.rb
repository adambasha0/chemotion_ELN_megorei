# frozen_string_literal: true

require_relative '../../analysis/support/analysis_fixtures'

# A Claisen-Schmidt condensation with real structures and amounts, to screen.
RSpec.shared_context 'with mcp doe fixtures' do
  include_context 'with mcp analysis fixtures'

  let(:benzaldehyde) do
    sample_for('O=Cc1ccccc1', name: 'benzaldehyde', target_amount_value: 1.06, target_amount_unit: 'g', purity: 0.99)
  end
  let(:acetophenone) do
    sample_for('CC(=O)c1ccccc1', name: 'acetophenone', target_amount_value: 0.01, target_amount_unit: 'mol')
  end
  let(:ethanol) { sample_for('CCO', name: 'ethanol', target_amount_value: 0.005, target_amount_unit: 'l') }
  let(:chalcone) { sample_for('O=C(/C=C/c1ccccc1)c1ccccc1', name: 'chalcone') }
  let(:aldol) do
    reaction_with(name: 'Aldol', temperature: temperature('25'), duration: '12 Hour(s)',
                  materials: { starting_material: [[benzaldehyde, 1.0]], reactant: [[acetophenone, 1.0]],
                               solvent: [[ethanol, nil]], product: [[chalcone, nil]] })
  end
  let(:equivalent_key) { "acetophenone [#{acetophenone.id}] equivalent" }

  def equivalents_factor
    { 'parameter' => 'equivalents', 'material_id' => acetophenone.id }
  end

  # The mol a variations cell holds by its mass, as getMolFromGram computes it.
  def cell_mol(cell)
    cell.dig('mass', 'value') * cell.dig('aux', 'purity') / cell.dig('aux', 'molecularWeight')
  end
end
