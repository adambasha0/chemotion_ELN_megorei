# frozen_string_literal: true

module Mcp
  # Turns a SMILES or molfile into a Molecule the way the structure editor does.
  # Cf. Chemotion::MoleculeAPI (POST /molecules/smiles and POST /molecules), which this mirrors step by step.
  class Structure
    attr_reader :smiles, :molfile, :babel_info

    # @raise [ToolError] when OpenBabel derives no InChIKey, i.e. the structure is not valid
    def self.parse!(smiles: nil, molfile: nil)
      new(smiles: smiles, molfile: molfile).tap(&:parse!)
    end

    def initialize(smiles: nil, molfile: nil)
      @smiles = smiles.presence
      @molfile = molfile.presence
    end

    def parse!
      @babel_info = if smiles
                      Chemotion::OpenBabelService.molecule_info_from_structure(smiles, 'smi', render_svg: false)
                    else
                      Chemotion::OpenBabelService.molecule_info_from_molfile(molfile, render_svg: false)
                    end
      return if babel_info[:inchikey].present?

      raise ToolError, ["invalid #{smiles ? 'SMILES' : 'molfile'}", failure_reason].compact.join(' ')
    end

    def inchikey
      babel_info[:inchikey]
    end

    def formula
      babel_info[:formula]
    end

    def canonical_smiles
      babel_info[:cano_smiles].presence || babel_info[:smiles]
    end

    def molecular_weight
      babel_info[:mol_wt]&.round(4)
    end

    # Read-only lookup, for previews.
    def existing_molecule
      return find_by_smiles if smiles

      Molecule.find_by(inchikey: inchikey, is_partial: babel_info[:is_partial].present?, sum_formular: formula)
    end

    # Finds or creates the molecule. A new one's PubChem lookup is left to the caller, as the API defers it too.
    # @return [Molecule]
    def find_or_create!
      molecule = if smiles
                   find_or_create_by_smiles
                 else
                   Molecule.find_or_create_by_molfile(molfile, defer_pubchem_lookup: true)
                 end
      molecule || raise(ToolError, "no molecule could be built from #{smiles || 'the molfile'}")
    end

    private

    # OpenBabel's own messages, e.g. "Invalid SMILES string: 1 unmatched ring bonds."
    def failure_reason
      log = babel_info[:ob_log] || {}
      lines = (Array(log[:error]) + Array(log[:warning])).filter_map do |entry|
        entry.lines.map(&:strip).reject(&:empty?).last
      end
      "(#{lines.join('; ')})" if lines.any?
    end

    def find_by_smiles
      Molecule.find_by(inchikey: inchikey, is_partial: false, sum_formular: formula)
    end

    def find_or_create_by_smiles
      find_by_smiles || Molecule.find_or_create_by_molfile(molfile_for_smiles, defer_pubchem_lookup: true, **babel_info)
    end

    # RDKit's 2D layout first, PubChem's second, OpenBabel's own as the fallback.
    def molfile_for_smiles
      rdkit_molfile || pubchem_molfile || babel_info[:molfile]
    end

    def rdkit_molfile
      RdkitExtensionService.smiles_to_ctab(smiles)
    rescue StandardError => e
      Rails.logger.error("[MCP] RDKit failed on SMILES #{smiles}: #{e.message}")
      nil
    end

    def pubchem_molfile
      molfile = Chemotion::PubchemService.molfile_from_smiles(smiles)
      molfile && Chemotion::OpenBabelService.molfile_clear_hydrogens(molfile)
    rescue StandardError => e
      Rails.logger.error("[MCP] PubChem failed on SMILES #{smiles}: #{e.message}")
      nil
    end
  end
end
