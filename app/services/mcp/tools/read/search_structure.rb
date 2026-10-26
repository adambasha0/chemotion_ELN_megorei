# frozen_string_literal: true

module Mcp
  module Tools
    module Read
      # Structure search over samples (and the reactions they occur in), on the ELN's own fingerprint and
      # substructure scopes so results match the ELN's structure search.
      class SearchStructure < ReadTool
        MODES = %w[substructure similarity exact].freeze
        RESULT_TYPES = %w[sample reaction].freeze
        DEFAULT_THRESHOLD = 0.7
        DEFAULT_STRUCTURE_LIMIT = 20

        tool 'search_structure',
             description: <<~TEXT.squish,
               Find samples by chemical structure: "have we made anything with this scaffold?". Give smiles or
               molfile and a mode: substructure (default; samples that contain the query as a fragment),
               similarity (Tanimoto fingerprint similarity of at least threshold, default 0.7, best first; very
               small molecules have too few fingerprint bits and return nothing) or exact (same InChIKey,
               stereochemistry included). Returns samples with short_label, name, molecule formula, IUPAC name,
               SMILES, similarity where applicable and the reactions they occur in with their role (starting
               material, reactant, product, solvent). element_types reaction returns the reactions instead, each
               listing the matching samples. Only collections the user and token may read at full detail are
               searched; restricted ones are listed in skipped_restricted_collections.
             TEXT
             input_schema: {
               properties: {
                 smiles: { type: 'string', description: 'Query structure as SMILES (SMARTS is not supported)' },
                 molfile: { type: 'string', description: 'Query structure as MDL molfile; used instead of smiles' },
                 mode: { type: 'string', enum: MODES, default: 'substructure' },
                 threshold: { type: 'number', minimum: 0.1, maximum: 1, default: DEFAULT_THRESHOLD,
                              description: 'Minimum Tanimoto similarity, similarity mode only' },
                 element_types: { type: 'array', items: { type: 'string', enum: RESULT_TYPES },
                                  description: 'Default both; reaction alone returns reactions' },
                 collection_id: { type: 'integer', description: 'Restrict the search to this collection' },
                 limit: { type: 'integer', minimum: 1, maximum: MAX_LIMIT, default: DEFAULT_STRUCTURE_LIMIT },
               },
             },
             read_only: true

        def call(arguments)
          mode = mode_arg!(arguments)
          molfile = molfile_arg!(arguments)
          threshold = threshold_arg!(arguments)
          types = types_arg!(arguments)
          limit = [integer_arg(arguments, 'limit', default: DEFAULT_STRUCTURE_LIMIT, min: 1), MAX_LIMIT].min
          sample_ids, reaction_ids, skipped = permitted(arguments, types)
          matches = matches_for(mode, molfile, threshold, sample_ids)
          result = build_result(matches, types, limit, reaction_ids, mode)
          skipped.any? ? result.merge(skipped_restricted_collections: skipped) : result
        end

        private

        def mode_arg!(arguments)
          mode = arguments['mode'] || MODES.first
          return mode if MODES.include?(mode)

          raise ToolError, "mode must be one of: #{MODES.join(', ')}"
        end

        def types_arg!(arguments)
          given = arguments['element_types']
          return RESULT_TYPES if given.nil?
          return given.uniq if given.is_a?(Array) && given.any? && (given - RESULT_TYPES).empty?

          raise ToolError, "element_types must be a non-empty list of: #{RESULT_TYPES.join(', ')}"
        end

        def threshold_arg!(arguments)
          raw = arguments['threshold']
          return DEFAULT_THRESHOLD if raw.nil?

          value = Float(raw, exception: false)
          return value if value && value >= 0.1 && value <= 1

          raise ToolError, 'threshold must be a number between 0.1 and 1'
        end

        def molfile_arg!(arguments)
          molfile = arguments['molfile'].presence
          smiles = arguments['smiles'].presence
          raise ToolError, 'Give smiles or molfile' unless molfile || smiles
          raise ToolError, 'smiles and molfile must be strings' unless [molfile, smiles].compact.all?(String)

          molfile = molfile ? molfile.rstrip : molfile_from_smiles!(smiles.strip)
          raise ToolError, 'molfile has no atoms' unless atom_count(molfile).positive?

          Fingerprint.standardized_molfile(molfile)
        end

        def molfile_from_smiles!(smiles)
          molfile = Chemotion::OpenBabelService.smiles_to_molfile(smiles)
          return molfile if atom_count(molfile).positive?

          raise ToolError, "Could not parse SMILES: #{smiles.first(80)}"
        rescue StandardError => e
          raise e if e.is_a?(ToolError)

          raise ToolError, "Could not parse SMILES: #{smiles.first(80)}"
        end

        # Atom count from the counts line of a V2000 or V3000 molfile; 0 when it cannot be read.
        def atom_count(molfile)
          lines = molfile.to_s.lines
          counts = lines.find { |line| line.match?(/V2000\s*\z/) }
          return counts[0, 3].to_i if counts

          lines.find { |line| line.include?('COUNTS') }.to_s[/COUNTS\s+(\d+)/, 1].to_i
        end

        def scope_collection_id(arguments)
          return if arguments['collection_id'].blank?

          readable_collection!(id_arg!(arguments, 'collection_id')).id
        end

        # @return [Array(Array<Integer>, Array<Integer>, Array<Integer>)] sample and reaction collection ids, skipped
        def permitted(arguments, types)
          scope_id = scope_collection_id(arguments)
          readable = scope_id ? [scope_id] : readable_collection_ids
          wanted = (%w[sample] + types).uniq
          allowed = wanted.index_with do |type|
            full = full_detail_collection_ids(type)
            scope_id ? full & [scope_id] : full
          end
          [allowed['sample'], allowed['reaction'].to_a, wanted.flat_map { |type| readable - allowed[type] }.uniq.sort]
        end

        # @return [Array<Array(Integer, Float)>] sample ids with their similarity (nil unless similarity mode)
        def matches_for(mode, molfile, threshold, collection_ids)
          scope = elements_in('sample', collection_ids)
          case mode
          when 'similarity' then similar(scope, molfile, threshold)
          when 'exact' then exact(scope, molfile)
          else substructure(scope, molfile)
          end
        end

        def substructure(scope, molfile)
          scope.search_by_fingerprint_sub(molfile).order(updated_at: :desc, id: :desc).pluck(:id).map { |id| [id, nil] }
        end

        def similar(scope, molfile, threshold)
          scope.search_by_fingerprint_sim(molfile, threshold).order('samples.id').pluck('samples.id', 'tanimoto')
        end

        def exact(scope, molfile)
          inchikey = Chemotion::OpenBabelService.inchikey_from_molfile(molfile)
          raise ToolError, 'Could not compute an InChIKey for the structure' if inchikey.blank?

          scope.joins(:molecule).where(molecules: { inchikey: inchikey }).order(updated_at: :desc, id: :desc)
               .pluck(:id).map { |id| [id, 1.0] }
        end

        def build_result(matches, types, limit, reaction_ids, mode)
          ordered = mode == 'similarity' ? matches.sort_by { |id, sim| [-sim.to_f, id] } : matches
          roles = roles_for(ordered.map(&:first), reaction_ids)
          result = { mode: mode, total_samples: ordered.size, limit: limit }
          if types.include?('sample')
            result[:samples] = sample_entries(ordered.first(limit), roles, types.include?('reaction'))
          else
            result[:reactions] = reaction_entries(roles, limit)
          end
          result
        end

        # @return [Hash{Integer => Array<ReactionsSample>}] reactions_samples by sample id, readable reactions only
        def roles_for(sample_ids, reaction_ids)
          readable = elements_in('reaction', reaction_ids).select(:id)
          ReactionsSample.where(sample_id: sample_ids, reaction_id: readable).includes(:reaction).group_by(&:sample_id)
        end

        def sample_entries(matches, roles, with_reactions)
          samples = Sample.where(id: matches.map(&:first)).includes(:molecule).index_by(&:id)
          matches.filter_map do |id, similarity|
            sample = samples[id]
            sample && prune(structure_entry(sample, similarity, with_reactions ? roles[id] : nil))
          end
        end

        def structure_entry(sample, similarity, links)
          molecule = sample.molecule
          { type: 'sample', id: sample.id, short_label: sample.short_label, name: sample.name,
            formula: molecule&.sum_formular, iupac_name: molecule&.iupac_name, smiles: molecule&.cano_smiles,
            similarity: similarity&.round(3),
            reactions: links&.map { |link| reaction_ref(link) } }
        end

        def reaction_ref(link)
          { type: 'reaction', id: link.reaction_id, short_label: link.reaction.short_label,
            name: link.reaction.name, role: reaction_role(link) }
        end

        def reaction_entries(roles, limit)
          roles.values.flatten.group_by(&:reaction).first(limit).map do |reaction, links|
            prune(type: 'reaction', id: reaction.id, short_label: reaction.short_label, name: reaction.name,
                  matching_samples: links.map { |link| { id: link.sample_id, role: reaction_role(link) } })
          end
        end
      end
    end
  end
end
