# frozen_string_literal: true

module Mcp
  module Tools
    module Analysis
      # Base of the analysis tools. Same access rule as the read tools: only elements of collections the user may
      # read at full detail for that element type, within the agent token's collections.
      class AnalysisTool < Read::ReadTool
        private

        def full_ids(type)
          @full_ids ||= {}
          @full_ids[type] ||= full_detail_collection_ids(type)
        end

        # Readable collections skipped because one of +types+ is shared with them at a restricted detail level.
        def skipped_restricted(types, within: nil)
          readable = within ? readable_collection_ids & within : readable_collection_ids
          full = types.map { |type| full_ids(type) }.reduce(:&)
          (readable - full).sort
        end

        # Reactions whose samples are readable at full detail too; the others are listed without their materials,
        # cf. GetReaction.
        def materials_visible(reaction_ids)
          CollectionsReaction.where(reaction_id: reaction_ids, collection_id: full_ids('sample'))
                             .distinct.pluck(:reaction_id).to_set
        end

        # Nested reaction entry for tools that list reactions of different chemistry.
        def reaction_entry(reaction, materials, visible)
          entry = {
            id: reaction.id, short_label: reaction.short_label, name: reaction.name, status: reaction.status,
            created: reaction.created_at.to_date.iso8601
          }.merge(ReactionMaterials.conditions(reaction))
          return entry.merge(materials_withheld: true) unless visible.include?(reaction.id)

          entries = materials.entries(reaction.id)
          entries[:solvents] = [{ name: reaction.solvent }] if entries[:solvents].empty? && reaction.solvent.present?
          entry.merge(entries)
        end

        # A reaction readable with its materials at full detail, cf. GetReaction.
        def full_detail_reaction!(id)
          reaction = find_readable!(Reaction, id)
          return reaction if full_detail_levels!(reaction)[Sample] >= FULL_DETAIL

          raise ToolError, "The materials of reaction #{id} are shared with a restricted detail level; they are not " \
                           'available through MCP'
        end

        # The reaction's scheme, if its variations can be screened here.
        def screenable_scheme!(reaction)
          scheme = Doe::Scheme.new(reaction)
          reason = scheme.unsupported
          raise ToolError, "Reaction #{reaction.id} cannot be screened here: #{reason}" if reason

          scheme
        end

        def reaction_reference(reaction)
          { type: 'reaction', id: reaction.id, short_label: reaction.short_label, name: reaction.name }
        end

        def bounded_integer(arguments, key, default:, range:)
          value = arguments[key].nil? ? default : Integer(arguments[key].to_s, exception: false)
          return value if value && range.cover?(value)

          raise ToolError, "#{key} must be an integer from #{range.begin} to #{range.end}"
        end

        def boolean_arg(arguments, key, default:)
          value = arguments[key].nil? ? default : arguments[key]
          return value if [true, false].include?(value)

          raise ToolError, "#{key} must be true or false"
        end

        def enum_arg(arguments, key, values)
          value = arguments[key] || values.first
          return value if values.include?(value)

          raise ToolError, "#{key} must be one of: #{values.join(', ')}"
        end
      end
    end
  end
end
