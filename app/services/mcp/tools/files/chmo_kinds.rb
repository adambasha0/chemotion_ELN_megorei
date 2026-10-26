# frozen_string_literal: true

module Mcp
  module Tools
    module Files
      # Maps an analysis kind as people write it ("1H NMR", "MS", "CHMO:0000593") to the CHMO term the ELN stores,
      # "CHMO:0000593 | 1H nuclear magnetic resonance spectroscopy (1H NMR)", from the ontology list the analysis
      # kind selector offers (cf. Chemotion::OlsTermsAPI 'list' with edited terms).
      module ChmoKinds
        Term = Struct.new(:value, :term_id, :title, :abbreviation, :synonyms, keyword_init: true)
        SUGGESTIONS = 5
        # The kinds the ELN offers as shortcuts (cf. chmoConversions in OlsComponent.js); they win a tie, so "MS" is
        # mass spectrometry rather than magnetic bead extraction.
        COMMON_TERM_IDS = %w[
          CHMO:0000593 CHMO:0000595 CHMO:0000470 CHMO:0001075 CHMO:0000497 CHMO:0001009 CHMO:0000630 CHMO:0001007
          CHMO:0000156
        ].freeze

        class << self
          # @return [String] the stored form of the kind
          # @raise [ToolError] for an unknown or ambiguous kind, naming candidates
          def resolve!(input)
            key = normalize(input)
            raise Mcp::ToolError, 'kind must not be blank' if key.empty?

            tiers(key).each do |matches|
              common = matches.select { |term| COMMON_TERM_IDS.include?(term.term_id) }
              matches = common if common.size == 1
              return matches.first.value if matches.size == 1
              raise Mcp::ToolError, ambiguous_message(input, matches) if matches.size > 1
            end
            raise Mcp::ToolError, unknown_message(input)
          end

          # "1H NMR" for the stored "CHMO:0000593 | 1H nuclear magnetic resonance spectroscopy (1H NMR)".
          delegate :label, to: 'Mcp::Tools::Analysis::AnalysisKinds'

          def terms
            path = ontology_file
            return [] unless path

            mtime = File.mtime(path)
            @terms = nil unless @terms_source == [path, mtime]
            @terms_source = [path, mtime]
            @terms ||= load_terms(path)
          end

          private

          # Exact matches, strongest first: the stored value or CHMO id, the abbreviation, the title, a synonym.
          def tiers(key)
            term_id = key[/\A[a-z]+:\d+/]
            [
              terms.select { |term| normalize(term.value) == key || term.term_id.downcase == term_id },
              terms.select { |term| normalize(term.abbreviation) == key },
              terms.select { |term| title_names(term).include?(key) },
              terms.select { |term| term.synonyms.any? { |synonym| normalize(synonym) == key } },
            ]
          end

          def title_names(term)
            [normalize(term.title), normalize(strip_abbreviation(term.title))]
          end

          def ambiguous_message(input, matches)
            "kind #{input.inspect} matches several analysis kinds; pass one of: " \
              "#{matches.first(SUGGESTIONS).map { |term| describe(term) }.join('; ')}"
          end

          def unknown_message(input)
            candidates = suggestions(normalize(input))
            hint = candidates.any? ? " Did you mean: #{candidates.map { |term| describe(term) }.join('; ')}?" : ''
            "kind #{input.inspect} is not an analysis kind of the ELN's CHMO list.#{hint} " \
              'Common kinds: 1H NMR, 13C NMR, MS, IR, EA, GCMS, HPLC, TLC; a CHMO id such as CHMO:0000593 also ' \
              'works.'
          end

          def describe(term)
            "#{term.title} = #{term.term_id}"
          end

          def suggestions(key)
            dictionary = terms.flat_map { |term| names_of(term) }.uniq
            spelled = DidYouMean::SpellChecker.new(dictionary: dictionary).correct(key)
            words = key.split
            terms.select do |term|
              names_of(term).any? { |name| spelled.include?(name) || words.all? { |word| name.include?(word) } }
            end.first(SUGGESTIONS)
          end

          def names_of(term)
            names = [term.abbreviation, term.title, strip_abbreviation(term.title), *term.synonyms]
            names.compact.map { |name| normalize(name) }.uniq
          end

          def strip_abbreviation(title)
            title.to_s.sub(/\s*\([^()]*\)\z/, '')
          end

          def normalize(text)
            text.to_s.downcase.squish
          end

          # The site's edited list when an admin has curated one, else the shipped default.
          def ontology_file
            [Rails.public_path.join('ontologies', 'chmo.edited.json'),
             Rails.public_path.join('ontologies_default', 'chmo.default.edited.json')].find(&:file?)
          end

          def load_terms(path)
            nodes = JSON.parse(File.read(path, encoding: 'bom|utf-8')).fetch('ols_terms', [])
            flatten(nodes).filter_map { |node| term(node) }.uniq(&:value)
          end

          def flatten(nodes)
            Array(nodes).flat_map { |node| [node, *flatten(node['children'])] }
          end

          # Cf. the kind normalisation of ContainerComponent#handleInputChange: "<id> | <title>".
          def term(node)
            return unless selectable?(node)

            term_id, title = node['value'].to_s.split('|', 2).map(&:strip)
            return if title.blank? || term_id.to_s.exclude?(':')

            Term.new(value: "#{term_id} | #{title}", term_id: term_id, title: title,
                     abbreviation: node['synonym'].presence || title[/\(([^()]+)\)\z/, 1],
                     synonyms: node['search'].to_s.split('|', 3)[2].to_s.split(',').map(&:strip).compact_blank)
          end

          def selectable?(node)
            node['selectable'] != false && node['is_enabled'] != false
          end
        end
      end
    end
  end
end
