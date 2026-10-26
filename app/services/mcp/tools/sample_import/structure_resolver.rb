# frozen_string_literal: true

module Mcp
  module Tools
    module SampleImport
      # A row's structure from its molfile, else SMILES, else CAS looked up online, as Import::ImportSamples tries them.
      # Parsing is OpenBabel only (Mcp::Structure.parse!): no Molecule row is created until the samples are.
      class StructureResolver
        MAX_CAS_LOOKUPS = 50
        Result = Struct.new(:structure, :source, :problems, :cas_smiles, keyword_init: true)

        def initialize
          @cas_cache = {}
        end

        # @param molfile [String, nil] an SDF record's CTAB or a molfile cell
        # @return [Result] structure nil when nothing was given or nothing resolved; problems lists what failed
        def resolve(molfile:, smiles:, cas:)
          problems = []
          [['molfile', molfile], ['smiles', smiles]].each do |source, value|
            next if value.nil?

            structure = parse(source, value, problems)
            return Result.new(structure: structure, source: source, problems: problems) if structure
          end
          from_cas(cas, problems)
        end

        # A molfile with atoms; an SDF record of a structureless sample still carries an empty one.
        def self.atoms?(molfile)
          text = molfile.to_s
          v3000 = text[/^M\s+V30\s+COUNTS\s+(\d+)/, 1]
          count = v3000 || text.lines[3].to_s[0, 3]
          count.to_i.positive?
        end

        private

        def parse(source, value, problems)
          if source == 'molfile' && Chemotion::MolfilePolymerSupport.has_polymer_content?(value)
            problems << 'molfile: polymer structures (PolymersList) are not supported here; use the ELN import'
            return
          end
          Structure.parse!(source.to_sym => source == 'smiles' ? sanitize_smiles(value) : value)
        rescue ToolError => e
          problems << "#{source}: #{e.message}"
          nil
        end

        # Cf. Import::ImportSamples#sanitize_smiles_for_ob: control characters and a BOM from Excel.
        def sanitize_smiles(smiles)
          smiles.to_s.encode('UTF-8', invalid: :replace, undef: :replace).gsub(/\p{C}+/, ' ').strip
        end

        def from_cas(cas, problems)
          return Result.new(problems: problems) if cas.nil?

          smiles = cas_smiles(cas)
          if smiles.is_a?(Symbol)
            problems << cas_problem(cas, smiles)
            return Result.new(problems: problems)
          end
          structure = parse('smiles', smiles, problems)
          Result.new(structure: structure, source: structure && 'cas', problems: problems, cas_smiles: smiles)
        end

        # @return [String, Symbol] the SMILES, or :not_found / :limit
        def cas_smiles(cas)
          return @cas_cache[cas] if @cas_cache.key?(cas)
          return :limit if @cas_cache.size >= MAX_CAS_LOOKUPS

          @cas_cache[cas] = lookup(cas)
        end

        def lookup(cas)
          Chemotion::CasLookupService.fetch_by_cas(cas)&.dig(:smiles).presence || :not_found
        rescue StandardError => e
          Rails.logger.warn("[MCP] CAS lookup failed for #{cas}: #{e.message}")
          :not_found
        end

        def cas_problem(cas, reason)
          return "cas: no structure found for #{cas}" if reason == :not_found

          "cas: at most #{MAX_CAS_LOOKUPS} CAS numbers are looked up per call; give a SMILES or import fewer rows"
        end
      end
    end
  end
end
