# frozen_string_literal: true

module Mcp
  # Base class of an MCP tool. A subclass declares itself with +tool+ and implements #call.
  class Tool
    class << self
      attr_reader :tool_name, :title, :description, :input_schema, :annotations

      # @param read_only [Boolean] false for any tool that writes; clients use it to ask for approval
      def tool(name, description:, input_schema:, read_only: true, destructive: false)
        @tool_name = name
        @title = name.humanize
        @description = description
        @input_schema = { type: 'object', properties: {}, additionalProperties: false }.merge(input_schema)
        @annotations = { title: @title, readOnlyHint: read_only, destructiveHint: destructive, openWorldHint: false }
      end

      def definition
        { name: tool_name, title: title, description: description, inputSchema: input_schema,
          annotations: annotations }
      end
    end

    attr_reader :user, :permissions, :changes
    # Set while the call runs as a rolled-back proposal preview, so a tool can skip work outside the database.
    attr_writer :previewing

    def initialize(user:, permissions: Permissions.unrestricted)
      @user = user
      @permissions = permissions
      @changes = []
    end

    # @param arguments [Hash{String => Object}] the tool arguments as sent by the client
    # @return [Hash, Array] JSON-serialisable result
    def call(arguments)
      raise NotImplementedError
    end

    private

    def previewing?
      @previewing == true
    end

    # Every record a write tool creates or updates must be reported here; the agent action log and revert rely on it.
    # @param action [Symbol] :created, :updated, or :added_to_collection (pass collection_id: in extra)
    def changed!(record, action, extra = {})
      @changes << { type: record.class.name, id: record.id, action: action.to_s }.merge(extra)
      permissions.collection_created!(record) if record.is_a?(Collection) && action.to_s == 'created'
      record
    end

    def fetch_arg!(arguments, key)
      value = arguments[key.to_s]
      raise ToolError, "Missing required argument: #{key}" if value.nil? || value == ''

      value
    end

    # Both checks apply: the user's own access, then the agent token's restrictions.
    def readable!(element)
      return element if ElementPolicy.new(user, element).read? && permissions.element_readable?(element)

      raise ToolError, "No read access to #{element.class.name} #{element.id}"
    end

    def updatable!(element)
      return element if ElementPolicy.new(user, element).update? && permissions.element_writable?(element)

      raise ToolError, "No write access to #{element.class.name} #{element.id}"
    end

    def readable_collection!(collection_id)
      collection = Collection.resolve_for(user, collection_id, scope: :accessible_for)
      return collection if collection && permissions.collection_readable?(collection)

      raise ToolError, "Collection #{collection_id} not found or not readable"
    end

    def writable_collection!(collection_id)
      collection = Collection.resolve_for(user, collection_id, scope: :writable_by)
      return collection if collection && permissions.collection_writable?(collection)

      raise ToolError, "Collection #{collection_id} not found or not writable"
    end

    # Ids of every collection this user can access and this agent may read.
    def readable_collection_ids
      permissions.readable_collection_ids(Collection.accessible_for(user).reorder(nil).pluck(:id))
    end

    def ensure_can_create_collection!
      raise ToolError, 'This agent token may not create collections' unless permissions.create_collections_allowed?
    end
  end
end
