# frozen_string_literal: true

module Mcp
  # Shortens the bulky parts of an agent action for the activity list; GET /agent_actions/:id has them in full.
  module ListPreview
    ARGUMENTS_BYTES = 1024
    STRING_CHARS = 120
    ARRAY_ITEMS = 3
    CHANGES = 10
    MAX_DEPTH = 3

    module_function

    # @return [Array(Object, Boolean)] the arguments, shortened when their JSON exceeds ARGUMENTS_BYTES, and whether
    #   they were shortened
    def arguments(arguments)
      return [arguments, false] if arguments.to_json.bytesize <= ARGUMENTS_BYTES

      [shorten(arguments, 0), true]
    end

    # @return [Array] the first CHANGES change entries
    def changes(changes)
      Array(changes).first(CHANGES)
    end

    # The proposal preview with its changes cut like an action's, and their full count as changes_total.
    def proposal_preview(preview)
      return preview unless preview.is_a?(Hash) && preview['changes'].is_a?(Array)

      preview.merge('changes' => changes(preview['changes']), 'changes_total' => preview['changes'].size)
    end

    # Long strings are cut, arrays keep their first items plus a count of the rest, deeper nesting is elided.
    def shorten(value, depth)
      case value
      when String then value.truncate(STRING_CHARS)
      when Array then shorten_array(value, depth)
      when Hash then depth >= MAX_DEPTH ? '{…}' : value.transform_values { |item| shorten(item, depth + 1) }
      else value
      end
    end

    def shorten_array(array, depth)
      items = array.first(ARRAY_ITEMS).map { |item| shorten(item, depth + 1) }
      array.size > ARRAY_ITEMS ? items + ["… #{array.size - ARRAY_ITEMS} more"] : items
    end
  end
end
