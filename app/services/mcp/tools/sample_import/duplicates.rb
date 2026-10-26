# frozen_string_literal: true

module Mcp
  module Tools
    module SampleImport
      # Samples that already have a structure being imported, by InChIKey: in the target collection, and in any other
      # collection the user reads at full detail and the agent token may read.
      class Duplicates
        LISTED = 5

        # @param target_ids [Array<Integer>] the target collection, or none when its samples are not readable in full
        # @param elsewhere_ids [Array<Integer>] collections to search besides the target
        def initialize(target_ids:, elsewhere_ids:)
          @target_ids = target_ids
          @elsewhere_ids = elsewhere_ids - target_ids
        end

        # @param inchikeys [Array<String>]
        # @return [Hash{String => Hash}] inchikey => { in_collection: [...], elsewhere: [...] } for keys with matches
        def find(inchikeys)
          keys = inchikeys.compact.uniq
          return {} if keys.empty?

          in_target = matches(keys, @target_ids, [])
          elsewhere = matches(keys, @elsewhere_ids, in_target.values.flatten.pluck(:id))
          (in_target.keys | elsewhere.keys).index_with do |key|
            { in_collection: in_target.fetch(key, []), elsewhere: elsewhere.fetch(key, []) }
          end
        end

        private

        def matches(keys, collection_ids, excluded_ids)
          return {} if collection_ids.empty?

          Sample.joins(:molecule)
                .where(molecules: { inchikey: keys })
                .where(id: CollectionsSample.where(collection_id: collection_ids).select(:sample_id))
                .where.not(id: excluded_ids)
                .order(:id)
                .pluck('molecules.inchikey', :id, :short_label, :name)
                .group_by(&:first)
                .transform_values { |rows| rows.map { |_, id, label, name| entry(id, label, name) } }
        end

        def entry(id, short_label, name)
          { type: 'sample', id: id, short_label: short_label, name: name.presence }.compact
        end
      end
    end
  end
end
