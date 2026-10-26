# frozen_string_literal: true

module Mcp
  module Tools
    module Analysis
      class FindSimilarReactions < AnalysisTool
        ROLE_TYPES = {
          'product' => %w[ReactionsProductSample],
          'starting_material' => %w[ReactionsStartingMaterialSample],
          'reactant' => %w[ReactionsReactantSample],
          'any' => %w[ReactionsProductSample ReactionsStartingMaterialSample ReactionsReactantSample],
        }.freeze
        MODES = %w[similarity substructure exact].freeze
        DEFAULT_THRESHOLD = 0.6
        # The ELN structure search's own lower bound, used to score substructure hits.
        SCORE_THRESHOLD = 0.01
        MAX_REACTIONS = 30
        METRIC = 'Tanimoto similarity of the OpenBabel FP2 fingerprints the ELN stores per sample, as in the ' \
                 'ELN structure search (1.0 = same fingerprint)'

        tool 'find_similar_reactions',
             description: <<~TEXT.squish,
               "Have I run this reaction before, and what worked?" Finds the user's reactions in which a structure
               (SMILES) occurs as product (default), starting material, reactant or any of these, using the ELN
               structure search: mode similarity (Tanimoto on the ELN's FP2 fingerprints, threshold default 0.6),
               substructure, or exact (same InChIKey). Returns per reaction: id, short_label, name, created_at,
               status, similarity of the best matching material, the matching material, temperature (°C), duration
               (h), solvents, conditions, all starting materials and reactants with role, equivalent, amount (mg,
               ml or mmol) and mmol, and the products with yield (%) and analyses by kind. Sorted by similarity,
               then best yield. Only reactions and samples readable at full detail are searched; collections
               shared with a restricted detail level are skipped and reported. All numbers come from the ELN.
             TEXT
             input_schema: {
               properties: {
                 smiles: { type: 'string', description: 'SMILES of the structure to look for' },
                 role: {
                   type: 'string', enum: ROLE_TYPES.keys, default: 'product',
                   description: 'Role of the structure in the reactions; any = product, starting material or reactant'
                 },
                 mode: {
                   type: 'string', enum: MODES, default: 'similarity',
                   description: 'similarity (Tanimoto >= threshold), substructure (the structure is contained) or ' \
                                'exact (same molecule)'
                 },
                 threshold: {
                   type: 'number', minimum: 0.05, maximum: 1, default: DEFAULT_THRESHOLD,
                   description: 'Minimum Tanimoto similarity for mode similarity'
                 },
                 limit: { type: 'integer', minimum: 1, maximum: MAX_REACTIONS, default: 10 },
               },
               required: %w[smiles],
             },
             read_only: true

        def call(arguments)
          structure = Mcp::Structure.parse!(smiles: smiles_arg!(arguments))
          role = enum_arg(arguments, 'role', ROLE_TYPES.keys)
          mode = enum_arg(arguments, 'mode', MODES)
          threshold = threshold_arg(arguments)
          scores = sample_scores(structure, mode, threshold)
          ranked = rank(reaction_matches(scores, role), scores)
          shown = ranked.first(limit_arg(arguments))
          prune(
            query: { smiles: structure.canonical_smiles, role: role, mode: mode,
                     threshold: mode == 'similarity' ? threshold : nil },
            similarity_metric: METRIC, matching_samples: scores.size, total_reactions: ranked.size,
            reactions: entries(shown, scores), yield_source: Yields::SOURCE,
            skipped_restricted_collections: skipped_restricted(%w[sample reaction])
          )
        end

        private

        def smiles_arg!(arguments)
          smiles = fetch_arg!(arguments, :smiles)
          raise ToolError, 'smiles must be a string' unless smiles.is_a?(String)

          smiles.strip
        end

        def threshold_arg(arguments)
          raw = arguments['threshold']
          return DEFAULT_THRESHOLD if raw.nil?

          value = Units.number(raw)
          raise ToolError, 'threshold must be a number between 0.05 and 1' unless value&.between?(0.05, 1)

          value
        end

        def limit_arg(arguments)
          [integer_arg(arguments, 'limit', default: 10, min: 1), MAX_REACTIONS].min
        end

        # @return [Hash{Integer => Float, nil}] readable sample id => similarity to the query
        def sample_scores(structure, mode, threshold)
          samples = elements_in('sample', full_ids('sample'))
          molfile = Fingerprint.standardized_molfile(structure.babel_info[:molfile].to_s)
          case mode
          when 'exact'
            samples.joins(:molecule).where(molecules: { inchikey: structure.inchikey }).pluck(:id).index_with(1.0)
          when 'substructure'
            hits = samples.search_by_fingerprint_sub(molfile).pluck(:id)
            hits.index_with(nil).merge(tanimoto(Sample.where(id: hits), molfile, SCORE_THRESHOLD))
          else tanimoto(samples, molfile, threshold)
          end
        end

        # search_by_fingerprint_sim only bounds the fingerprints' bit counts, so the cutoff is applied here.
        def tanimoto(samples, molfile, threshold)
          samples.search_by_fingerprint_sim(molfile, threshold)
                 .where(fps: { tanimoto: threshold.. })
                 .pluck(Arel.sql('samples.id'), Arel.sql('fps.tanimoto'))
                 .to_h { |id, score| [id, score.to_f.round(3)] }
        end

        # @return [Hash{Integer => Array(Integer, String)}] readable reaction id => best matching sample id and role
        def reaction_matches(scores, role)
          readable = elements_in('reaction', full_ids('reaction')).select(:id)
          links = ReactionsSample.where(sample_id: scores.keys, type: ROLE_TYPES.fetch(role), reaction_id: readable)
                                 .pluck(:reaction_id, :sample_id, :type)
          links.group_by(&:first).transform_values do |rows|
            _, sample_id, type = rows.max_by { |row| scores[row[1]] || 0 }
            [sample_id, ReactionMaterials::ROLES.fetch(type)]
          end
        end

        # Similarity first, then the best stored product equivalent, then the newest reaction.
        # @return [Array<Array(Integer, Array(Integer, String))>]
        def rank(matches, scores)
          best_yield = ReactionsProductSample.where(reaction_id: matches.keys).group(:reaction_id).maximum(:equivalent)
          matches.sort_by do |reaction_id, (sample_id, _)|
            [-(scores[sample_id] || 0), -capped_equivalent(best_yield[reaction_id]), -reaction_id]
          end
        end

        def capped_equivalent(value)
          value = value.to_f
          value.nan? ? 0 : [value, 1.0].min
        end

        def entries(ranked, scores)
          reactions = Reaction.where(id: ranked.map(&:first)).index_by(&:id)
          visible = materials_visible(reactions.keys)
          materials = ReactionMaterials.new(visible.to_a)
          ranked.map do |reaction_id, (sample_id, role)|
            matched = materials.of(reaction_id).find { |item| item.sample_id == sample_id }
            { id: reaction_id, similarity: scores[sample_id], matched: matched_entry(matched, role, materials) }
              .merge(reaction_entry(reactions.fetch(reaction_id), materials, visible))
          end
        end

        def matched_entry(item, role, materials)
          return { role: role } unless item

          sample = item.sample
          { role: role, sample_id: sample.id, name: materials.name(sample), smiles: materials.smiles(sample) }
        end
      end
    end
  end
end
