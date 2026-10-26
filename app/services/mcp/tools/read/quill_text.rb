# frozen_string_literal: true

module Mcp
  module Tools
    module Read
      # Quill delta to plain text; line formats (header, list, quote) become markdown-style prefixes.
      module QuillText
        LIST_PREFIXES = { 'bullet' => '- ', 'checked' => '[x] ', 'unchecked' => '[ ] ' }.freeze

        module_function

        def to_text(ops)
          return '' unless ops.is_a?(Array)

          lines = []
          current = +''
          ops.grep(Hash).each do |op|
            attributes = op['attributes'].is_a?(Hash) ? op['attributes'] : {}
            tokens(op['insert']).each do |token|
              if token == "\n"
                lines << format_line(current, attributes, lines)
                current = +''
              else
                current << token
              end
            end
          end
          lines << current unless current.empty?
          lines.join("\n").strip
        end

        def tokens(insert)
          insert.is_a?(String) ? insert.scan(/\n|[^\n]+/) : [embed_text(insert)]
        end

        def embed_text(embed)
          return '[embed]' unless embed.is_a?(Hash)

          embed.key?('image') ? '[image]' : "[#{embed.keys.first}]"
        end

        def format_line(text, attributes, previous_lines)
          return text if text.empty?

          "#{'  ' * attributes['indent'].to_i}#{line_prefix(attributes, previous_lines)}#{text}"
        end

        def line_prefix(attributes, previous_lines)
          header = attributes['header'].to_i
          return "#{'#' * header} " if header.positive?
          return '> ' if attributes['blockquote']
          return "#{ordered_number(previous_lines)}. " if attributes['list'] == 'ordered'

          LIST_PREFIXES.fetch(attributes['list'], '')
        end

        def ordered_number(previous_lines)
          previous_lines.reverse.take_while { |line| line.match?(/\A\s*\d+\. /) }.size + 1
        end
      end
    end
  end
end
