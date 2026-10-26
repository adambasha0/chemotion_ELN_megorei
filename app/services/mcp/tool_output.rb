# frozen_string_literal: true

module Mcp
  # A tool result with its own MCP content blocks (e.g. an image) next to the structured data.
  class ToolOutput
    attr_reader :content, :structured

    # @param content [Array<Hash>] MCP content blocks, e.g. { type: 'image', data: <base64>, mimeType: 'image/png' }
    # @param structured [Hash] what the action log records and structuredContent carries; never binary data
    def initialize(content:, structured: {})
      @content = content
      @structured = structured
    end

    def self.image(png_data, structured = {})
      new(content: [{ type: 'image', data: Base64.strict_encode64(png_data), mimeType: 'image/png' },
                    { type: 'text', text: JSON.generate(structured) }],
          structured: structured)
    end

    def to_result
      { content: content, structuredContent: structured, isError: false }
    end
  end
end
