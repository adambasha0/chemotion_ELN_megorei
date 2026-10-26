# frozen_string_literal: true

module Mcp
  module Tools
    module Read
      # Case- and accent-folding shared by the SQL candidate filter (and its trigram indexes) and the Ruby snippet code.
      # Only single-character mappings, so folded text keeps its length.
      module TextFold
        GROUPS = {
          'a' => 'àáâãäåāăą', 'c' => 'çćč', 'd' => 'ď', 'e' => 'èéêëēěę', 'g' => 'ğ', 'i' => 'ìíîïīı',
          'l' => 'ł', 'n' => 'ñńň', 'o' => 'òóôõöøōő', 'r' => 'ř', 's' => 'śşšß', 't' => 'ť',
          'u' => 'ùúûüūůű', 'y' => 'ýÿ', 'z' => 'źżž'
        }.freeze
        FROM = GROUPS.values.join.freeze
        TO = GROUPS.flat_map { |base, chars| [base] * chars.length }.join.freeze

        module_function

        def fold(text)
          text.to_s.downcase.tr(FROM, TO)
        end

        # SQL for the folded value of +column+; migration 20261027130000 indexes the same expression.
        def sql(column)
          "translate(lower(COALESCE(#{column}, '')), '#{FROM}', '#{TO}')"
        end
      end
    end
  end
end
