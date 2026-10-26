# frozen_string_literal: true

module Mcp
  # Base class of an MCP prompt: a ready-made workflow the client offers as a slash command.
  class Prompt
    class << self
      attr_reader :prompt_name, :title, :description, :arguments, :requires_write

      # @param arguments [Array<Hash>] { name:, description:, required: }; MCP passes every value as a string
      # @param requires_write [Boolean] hidden from agent tokens that may not write
      def prompt(name, description:, arguments: [], requires_write: false)
        @prompt_name = name
        @title = name.humanize
        @description = description
        @arguments = arguments
        @requires_write = requires_write
      end

      def definition
        { name: prompt_name, title: title, description: description, arguments: arguments }
      end
    end

    # @param arguments [Hash{String => String}]
    # @return [Hash] the prompts/get result
    def render(arguments)
      missing = self.class.arguments.select { |arg| arg[:required] && arguments[arg[:name]].blank? }
      raise ToolError, "Missing argument: #{missing.pluck(:name).join(', ')}" if missing.any?

      {
        description: self.class.description,
        messages: [{ role: 'user', content: { type: 'text', text: text(arguments) } }],
      }
    end

    private

    def text(_arguments)
      raise NotImplementedError
    end

    def scope_line(arguments)
      collection = arguments['collection_id'].presence
      collection ? "collection #{collection}" : 'all collections you can read (call list_collections if you need names)'
    end
  end
end
