# frozen_string_literal: true

# Builders for the analysis tool specs: samples with real structures and reactions with materials.
RSpec.shared_context 'with mcp analysis fixtures' do
  include_context 'with mcp read tools'

  # A molecule with the InChIKey, molfile and SMILES OpenBabel derives, so fingerprints and exact matches are real.
  def molecule_for(smiles, name: smiles)
    info = Chemotion::OpenBabelService.molecule_info_from_structure(smiles, 'smi', render_svg: false)
    Molecule.find_by(inchikey: info[:inchikey], is_partial: false) ||
      create(:molecule, inchikey: info[:inchikey], molfile: info[:molfile], cano_smiles: info[:cano_smiles],
                        sum_formular: info[:formula], molecular_weight: info[:mol_wt], iupac_name: name)
  end

  def sample_for(smiles, name: smiles, collection: own_collection, creator: user, **attributes)
    molecule = molecule_for(smiles, name: name)
    create(:sample, molecule: molecule, molfile: molecule.molfile, creator: creator, collections: [collection],
                    **attributes)
  end

  # @param materials [Hash{Symbol => Array<Array(Sample, Float)>}] role => [sample, equivalent] in scheme order;
  #   the first starting material is the reference
  def reaction_with(collection: own_collection, creator: user, materials: {}, **attributes)
    reaction = create(:reaction, creator: creator, collections: [collection], **attributes)
    position = 0
    materials.each do |role, entries|
      entries.each do |sample, equivalent|
        create(:"reactions_#{role}_sample", reaction: reaction, sample: sample, equivalent: equivalent,
                                            reference: role == :starting_material && position.zero?,
                                            position: position += 1)
      end
    end
    reaction
  end

  def temperature(text, unit = '°C')
    { 'data' => [], 'userText' => text, 'valueUnit' => unit }
  end

  def backdate(record, created:, updated: created)
    record.update_columns(created_at: created, updated_at: updated) # rubocop:disable Rails/SkipsModelValidations
    record
  end
end
