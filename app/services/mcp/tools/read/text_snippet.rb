# frozen_string_literal: true

module Mcp
  module Tools
    module Read
      # Finds a query in free text and cuts a short snippet around it with the match marked by [[ ]].
      module TextSnippet
        WIDTH = 200
        BEFORE = 70

        Match = Struct.new(:tier, :snippet)

        module_function

        # @param tokens [Array<String>] folded query words
        # @param phrase [String] folded query with single spaces
        # @return [Match, nil] tier 0 = whole phrase, 1 = all words as whole words, 2 = substrings only
        def find(text, phrase, tokens)
          flat = text.to_s.gsub(/\s+/, ' ').strip
          return if flat.empty?

          folded = TextFold.fold(flat)
          found = locate(folded, phrase, tokens)
          return unless found

          source = folded.length == flat.length ? flat : folded
          Match.new(found[:tier], cut(source, found[:start], found[:length]))
        end

        def locate(folded, phrase, tokens)
          whole = ->(word) { /(?<![[:alnum:]])#{Regexp.escape(word)}(?![[:alnum:]])/ }
          at = folded =~ whole.call(phrase)
          return { tier: 0, start: at, length: phrase.length } if at

          words = tokens.map { |token| folded =~ whole.call(token) }
          return earliest(1, tokens, words) if words.all?

          substring_match(folded, phrase, tokens)
        end

        def earliest(tier, tokens, positions)
          first = positions.index(positions.min)
          { tier: tier, start: positions[first], length: tokens[first].length }
        end

        def substring_match(folded, phrase, tokens)
          at = folded.index(phrase)
          return { tier: 2, start: at, length: phrase.length } if at

          positions = tokens.map { |token| folded.index(token) }
          earliest(2, tokens, positions) if positions.all?
        end

        # Cuts about WIDTH characters around the match, widened to whole words.
        def cut(text, start, length)
          from = word_start(text, [start - BEFORE, 0].max)
          to = word_end(text, [from + WIDTH, start + length].max)
          marked = "#{text[from...start]}[[#{text[start, length]}]]#{text[(start + length)...to]}"
          "#{'...' if from.positive?}#{marked}#{'...' if to < text.length}"
        end

        def word_start(text, from)
          return from if from.zero? || text[from - 1] == ' '

          (text.rindex(' ', from) || -1) + 1
        end

        def word_end(text, to)
          return text.length if to >= text.length

          text[to] == ' ' ? to : (text.index(' ', to) || text.length)
        end
      end
    end
  end
end
