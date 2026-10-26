# frozen_string_literal: true

module Mcp
  module Tools
    module Read
      class GetAnalyses < ReadTool
        ANALYSIS_TYPES = %w[sample reaction].freeze

        tool 'get_analyses',
             description: <<~TEXT.squish,
               Get the analyses of a sample (default) or reaction: for each analysis its id, name, kind (CHMO
               term as shown in the ELN, e.g. 1H NMR), status (Confirmed, Unconfirmed...), instrument, the free
               text content (where users type NMR peak lists such as "1H NMR (400 MHz, CDCl3) d 7.26 ...",
               converted to plain text), description, hyperlinks, and its datasets with attachment file names,
               content types and sizes (no file content). A reaction returns its own analyses and the ids of
               its product samples; call this tool again with element_type sample for each product to get the
               product analyses. Fails when the element is not readable or is shared with a restricted detail
               level.
             TEXT
             input_schema: {
               properties: {
                 element_type: { type: 'string', enum: ANALYSIS_TYPES, default: 'sample' },
                 id: { type: 'integer', description: 'Sample or reaction id' },
               },
               required: %w[id],
             },
             read_only: true

        def call(arguments)
          type = arguments['element_type'] || 'sample'
          unless ANALYSIS_TYPES.include?(type)
            raise ToolError, "element_type must be one of: #{ANALYSIS_TYPES.join(', ')}"
          end

          element = find_readable!(type.camelize.constantize, id_arg!(arguments))
          full_detail_levels!(element)
          result = { element_type: type, id: element.id, short_label: element.short_label, name: element.name,
                     analyses: analyses_of(element).map { |analysis| analysis_entry(analysis) } }
          result[:product_samples] = product_samples(element) if type == 'reaction'
          prune(result).merge(analyses: result[:analyses].map { |item| prune(item) })
        end

        private

        def analyses_of(element)
          root = element.container
          return [] unless root

          root.analyses.sort_by { |analysis| [analysis.extended_metadata.to_h['index'].to_i, analysis.id] }
        end

        def analysis_entry(analysis)
          metadata = analysis.extended_metadata.to_h
          kind_id, kind = metadata['kind'].to_s.split(' | ', 2)
          {
            id: analysis.id, name: analysis.name, kind: kind || kind_id, kind_id: (kind_id if kind),
            status: metadata['status'], instrument: metadata['instrument'],
            report: metadata['report'] == 'true' || nil,
            content: content_text(analysis), description: analysis.description,
            hyperlinks: parse_json(metadata['hyperlinks']),
            datasets: datasets_of(analysis).map { |dataset| dataset_entry(dataset) }
          }
        end

        def datasets_of(analysis)
          analysis.children.select { |child| child.container_type == 'dataset' }
        end

        def dataset_entry(dataset)
          {
            id: dataset.id, name: dataset.name, description: dataset.description,
            instrument: dataset.extended_metadata.to_h['instrument'],
            attachments: dataset.attachments.map { |file| attachment_entry(file) }
          }
        end

        def attachment_entry(attachment)
          { id: attachment.id, filename: attachment.filename, content_type: attachment.content_type,
            size: attachment.filesize, state: attachment.aasm_state }
        end

        # The ELN keeps the content as a Quill delta in a JSON string; plain_text_content is its rendering.
        def content_text(analysis)
          delta = parse_json(analysis.extended_metadata.to_h['content'])
          text = delta.is_a?(Hash) ? QuillText.to_text(delta['ops']) : ''
          text.presence || analysis.plain_text_content
        end

        def parse_json(raw)
          return if raw.blank?

          JSON.parse(raw)
        rescue JSON::ParserError
          nil
        end

        def product_samples(reaction)
          reaction.products.select { |sample| readable?(sample) && full_detail?(sample) }.map do |sample|
            { id: sample.id, short_label: sample.short_label, name: sample.name }
          end
        end
      end
    end
  end
end
