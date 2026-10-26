# frozen_string_literal: true

module Mcp
  module Tools
    module Read
      class GetSafetyData < ReadTool
        MAX_SAMPLES = 50
        NOTE = 'Only what this ELN stores (Chemicals tab, sample properties). missing: true means the ELN holds ' \
               'no hazard data for the sample, not that the substance is safe.'
        PROPERTY_KEYS = %w[flash_point form color solubility].freeze

        tool 'get_safety_data',
             description: <<~TEXT.squish,
               Get the safety data the ELN itself stores for samples, from the Chemicals tab: signal word, GHS
               pictograms, H and P statements, SDS file names and vendor product numbers, physical properties
               from the SDS (flash point, boiling point...), storage temperature and location, expiration date,
               mixture components, plus the sample's CAS number and top-secret flag. Pass sample_ids (up to 50)
               or a reaction_id for all its materials with their roles. Every entry has source: 'eln'; samples
               without any stored hazard data have missing: true. Treat missing as unknown, never as safe, and
               do not fill gaps from general knowledge without saying so. Samples that are not readable or are
               shared with a restricted detail level are listed in inaccessible.
             TEXT
             input_schema: {
               properties: {
                 sample_ids: { type: 'array', items: { type: 'integer' }, maxItems: MAX_SAMPLES,
                               description: 'Sample ids (use this or reaction_id)' },
                 reaction_id: { type: 'integer', description: 'Reaction id; returns all of its materials' },
               },
             },
             read_only: true

        def call(arguments)
          reaction, roles, ids = requested(arguments)
          samples = readable_samples(ids)
          chemicals = Chemical.where(sample_id: samples.map(&:id)).group_by(&:sample_id)
          prune(header(reaction, ids - samples.map(&:id))).merge(
            samples: samples.map { |sample| prune(entry(sample, chemicals[sample.id], roles[sample.id])) },
          )
        end

        private

        def header(reaction, inaccessible)
          { source: 'eln', note: NOTE, inaccessible: inaccessible,
            reaction: reaction && { id: reaction.id, short_label: reaction.short_label, name: reaction.name } }
        end

        # @return [Array(Reaction, Hash{Integer => String}, Array<Integer>)] reaction (if any), roles, sample ids
        def requested(arguments)
          reaction = reaction_for(arguments)
          return [nil, {}, sample_ids_arg(arguments)] unless reaction

          roles = material_roles(reaction)
          [reaction, roles, roles.keys]
        end

        def readable_samples(ids)
          found = Sample.where(id: ids).index_by(&:id)
          ids.filter_map { |id| found[id] }.select { |sample| readable?(sample) && full_detail?(sample) }
        end

        def reaction_for(arguments)
          given = arguments.slice('sample_ids', 'reaction_id').compact.keys
          raise ToolError, 'Pass exactly one of sample_ids or reaction_id' unless given.size == 1
          return unless given.first == 'reaction_id'

          reaction = find_readable!(Reaction, id_arg!(arguments, 'reaction_id'))
          levels = full_detail_levels!(reaction)
          return reaction if levels[Sample] >= FULL_DETAIL

          raise ToolError, "Reaction #{reaction.id} is shared with a restricted sample detail level"
        end

        def sample_ids_arg(arguments)
          ids = arguments['sample_ids']
          raise ToolError, 'sample_ids must be an array of integers' unless ids.is_a?(Array) && ids.any?
          raise ToolError, "sample_ids accepts at most #{MAX_SAMPLES} ids" if ids.size > MAX_SAMPLES

          ids.map { |id| Integer(id, exception: false) || raise(ToolError, 'sample_ids must be an array of integers') }
             .uniq
        end

        # @return [Hash{Integer => String}] sample id => role in the reaction, in reaction order
        def material_roles(reaction)
          reaction.reactions_samples.order(:position).each_with_object({}) do |item, roles|
            roles[item.sample_id] ||= reaction_role(item) if item.sample_id
          end
        end

        def entry(sample, chemicals, role)
          summary = ChemicalSummary.summarize(latest(chemicals)&.chemical_data)
          {
            id: sample.id, short_label: sample.short_label, name: sample.name, role: role,
            molecule_name: sample.molecule_name&.name, formula: sample.molecule_sum_formular,
            cas: cas(sample, latest(chemicals)), source: 'eln',
            missing: !ChemicalSummary.hazard_data?(summary),
            flags: { top_secret: sample.is_top_secret || nil, dry_solvent: sample.dry_solvent || nil },
            sample_properties: sample.xref.to_h.slice(*PROPERTY_KEYS)
          }.merge(summary)
        end

        # A sample can have several Chemicals rows; the one with hazard data, then the newest, is shown.
        def latest(chemicals)
          chemicals&.max_by do |chemical|
            [ChemicalSummary.hazard_data?(ChemicalSummary.summarize(chemical.chemical_data)) ? 1 : 0,
             chemical.updated_at.to_i]
          end
        end

        def cas(sample, chemical)
          sample.xref.to_h['cas'].presence || chemical&.cas.presence
        end
      end
    end
  end
end
