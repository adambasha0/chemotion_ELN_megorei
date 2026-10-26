# frozen_string_literal: true

module Mcp
  module Tools
    module Write
      # Finds the records that model callbacks change next to the ones a tool writes, e.g. a reaction and the
      # equivalents of its materials when one material's amount changes, so they are reported and can be reverted.
      # A record counts as changed when its Logidze version moved while the write ran.
      module SideEffects
        private

        # Rows of +relations+ that the block creates are left out: they belong to records reported as created.
        # @param relations [Array<ActiveRecord::Relation>] Logidze-tracked records the write may reach
        # @return [Array(Object, Array<ActiveRecord::Base>)] the block's result and the records it changed
        def with_side_effects(relations)
          before = relations.map { |relation| logidze_versions(relation) }
          result = yield
          [result, relations.zip(before).flat_map { |relation, versions| changed_since(relation, versions) }]
        end

        # What a sample save reaches through Sample's after_save callbacks: the reactions it is in and their
        # material rows.
        def reaction_relations(sample_ids)
          reaction_ids = ReactionsSample.where(sample_id: sample_ids).distinct.pluck(:reaction_id)
          [
            Sample.where(id: sample_ids),
            Reaction.where(id: reaction_ids),
            ReactionsSample.where(reaction_id: reaction_ids),
          ]
        end

        def report_side_effects(records)
          records.each do |record|
            next if changes.any? { |change| change[:type] == record.class.name && change[:id] == record.id }

            changed!(record, :updated)
          end
        end

        def logidze_versions(relation)
          relation.pluck(:id, Arel.sql("#{relation.klass.quoted_table_name}.log_data->>'v'")).to_h
        end

        # A material row is reported as a ReactionsSample, the type its history and revert go by.
        def changed_since(relation, versions)
          ids = logidze_versions(relation).filter_map do |id, version|
            id if versions.key?(id) && versions[id] != version
          end
          relation.klass.where(id: ids).order(:id).map { |record| record.becomes(relation.klass) }
        end
      end
    end
  end
end
