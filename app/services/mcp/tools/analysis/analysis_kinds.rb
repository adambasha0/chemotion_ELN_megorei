# frozen_string_literal: true

module Mcp
  module Tools
    module Analysis
      # Counts the analyses (containers of type 'analysis') of samples by their kind.
      module AnalysisKinds
        module_function

        UNSPECIFIED = 'unspecified'

        # @param sample_ids [Array<Integer>]
        # @return [Hash{Integer => Hash{String => Integer}}] sample id => { kind label => number of analyses }
        def by_sample(sample_ids)
          return {} if sample_ids.empty?

          counts = Container.where(container_type: 'analysis')
                            .joins('INNER JOIN container_hierarchies hierarchy ' \
                                   'ON hierarchy.descendant_id = containers.id AND hierarchy.generations = 2')
                            .joins('INNER JOIN containers roots ON roots.id = hierarchy.ancestor_id')
                            .where(roots: { containable_type: 'Sample', containable_id: sample_ids, deleted_at: nil })
                            .group('roots.containable_id', Arel.sql("containers.extended_metadata -> 'kind'"))
                            .count
          counts.each_with_object({}) do |((sample_id, kind), count), result|
            kinds = (result[sample_id] ||= Hash.new(0))
            kinds[label(kind)] += count
          end
        end

        # The ontology term as the ELN shows it, e.g. "CHMO:0000593 | 1H nuclear magnetic resonance spectroscopy
        # (1H NMR)" becomes "1H NMR": the part after "|", shortened to its abbreviation in parentheses.
        def label(kind)
          text = kind.to_s.split('|', 2).last.to_s.strip
          return UNSPECIFIED if text.empty?

          text[/\(([^()]+)\)\z/, 1] || text
        end
      end
    end
  end
end
