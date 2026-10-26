# frozen_string_literal: true

module Mcp
  module Tools
    module Read
      # Turns a research plan body (an array of typed fields) into compact, readable entries.
      module ResearchPlanBody
        MAX_TABLE_ROWS = 50

        module_function

        def convert(body)
          Array(body).grep(Hash).filter_map { |field| convert_field(field) }
        end

        def convert_field(field)
          value = hash_value(field['value'])
          entry = case field['type']
                  when 'richtext' then richtext(field, value)
                  when 'table' then table(field, value)
                  when 'image' then { type: 'image', file_name: value['file_name'] }
                  when 'sample', 'reaction' then { type: field['type'], id: value["#{field['type']}_id"] }
                  else { type: field['type'] }
                  end
          entry&.compact
        end

        def hash_value(raw)
          raw.is_a?(Hash) ? raw : {}
        end

        def richtext(field, value)
          text = QuillText.to_text(value['ops'])
          { type: 'text', title: field['title'], text: text } unless text.empty?
        end

        def table(field, value)
          columns = Array(value['columns']).grep(Hash)
          rows = Array(value['rows']).grep(Hash)
          result = {
            type: 'table', title: field['title'],
            columns: columns.map { |column| column['headerName'] || column['field'] },
            rows: rows.first(MAX_TABLE_ROWS).map { |row| table_row(row, columns) }
          }
          result[:rows_total] = rows.size if rows.size > MAX_TABLE_ROWS
          result
        end

        def table_row(row, columns)
          columns.map { |column| row[column['field'] || column['colId']] }
        end
      end
    end
  end
end
