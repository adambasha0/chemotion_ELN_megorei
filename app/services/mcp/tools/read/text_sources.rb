# frozen_string_literal: true

module Mcp
  module Tools
    module Read
      # Which free-text columns search_text covers and how a raw column value becomes plain text.
      module TextSources
        YAML_CODER = ActiveRecord::Coders::YAMLColumn.new('text', Hash)

        # kind: how the raw column turns into text (plain, quill_yaml, quill_json, body)
        FIELDS = {
          'sample' => [
            { field: 'name', column: 'samples.name' },
            { field: 'description', column: 'samples.description' },
            { field: 'external_label', column: 'samples.external_label' },
            { field: 'location', column: 'samples.location' },
          ],
          'reaction' => [
            { field: 'name', column: 'reactions.name' },
            { field: 'description', column: 'reactions.description', kind: :quill_yaml },
            { field: 'observation', column: 'reactions.observation', kind: :quill_yaml },
            { field: 'conditions', column: 'reactions.conditions' },
          ],
          'research_plan' => [
            { field: 'name', column: 'research_plans.name' },
            { field: 'body', column: '(research_plans.body::text)', raw: 'research_plans.body', kind: :body },
          ],
          'analysis' => [
            { field: 'analysis_name', column: 'containers.name' },
            { field: 'analysis_description', column: 'containers.description' },
            { field: 'analysis_content', column: "(containers.extended_metadata -> 'content')", kind: :quill_json },
          ],
        }.freeze

        module_function

        # @return [Array<Array(String, String)>] text and, for research plan fields, the field title
        def texts(kind, raw)
          case kind
          when :quill_yaml then [[QuillText.to_text(YAML_CODER.load(raw)['ops']), nil]]
          when :quill_json then [[QuillText.to_text(parse_json(raw)['ops']), nil]]
          when :body then body_texts(raw)
          else [[raw.to_s, nil]]
          end
        rescue StandardError
          []
        end

        def parse_json(raw)
          parsed = JSON.parse(raw.to_s)
          parsed.is_a?(Hash) ? parsed : {}
        rescue JSON::ParserError
          {}
        end

        def body_texts(body)
          ResearchPlanBody.convert(body).filter_map do |field|
            text = field[:type] == 'table' ? field[:rows].flatten.compact.join(' ') : field[:text]
            [text, field[:title]] if text.present?
          end
        end
      end
    end
  end
end
