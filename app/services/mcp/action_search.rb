# frozen_string_literal: true

module Mcp
  # Filters an agent action log for the activity view, its CSV export and the search_agent_activity tool.
  # Text words must all occur in searchable_text (cf. ActionSearchText); every filter narrows the result.
  class ActionSearch
    class InvalidFilter < ArgumentError; end

    MAX_QUERY = 200
    MAX_WORDS = 8
    MIN_WORD = 2
    COLUMN_FILTERS = %i[tool_name status review_state api_token_id agent_session_id].freeze
    # API::ELEMENT_CLASS keys of the elements with integer ids; record_changes names them by class.
    ELEMENT_TYPES = %w[sample reaction research_plan wellplate screen cell_line device_description
                       sequence_based_macromolecule_sample].freeze
    # ids follow created_at up to the skew between concurrent inserts; the slack keeps id bounds safe.
    ID_BOUND_SLACK = 1.minute
    # The fields a match is shown from; tool and client are on every row anyway.
    SNIPPET_FIELDS = %w[arguments result preview error rejection_reason].freeze

    attr_reader :words

    # @param actions [ActiveRecord::Relation<AgentAction>] the actions the caller may see
    # @param filters [Hash] q, write_only, the COLUMN_FILTERS (a value or a list), from and to (ISO 8601; a date-only
    #   to covers that day), element_type (one of ELEMENT_TYPES) and element_id
    # @raise [InvalidFilter] for a malformed date or an unknown element type
    def initialize(actions, filters = {})
      @actions = actions
      @filters = filters.to_h.symbolize_keys
      @words = words_of(@filters[:q])
      @from = time(:from)
      @to = time(:to, end_of_day: true)
      @element = element_records
    end

    # @return [ActiveRecord::Relation<AgentAction>] unordered
    def relation
      scope = narrowed(@actions)
      scope = dated(scope)
      scope = scope.where('agent_actions.record_changes @> ANY (ARRAY[?]::jsonb[])', @element) if @element
      @words.reduce(scope) do |result, word|
        result.where('agent_actions.searchable_text LIKE ?', "%#{ActiveRecord::Base.sanitize_sql_like(word)}%")
      end
    end

    # Where the words occur, e.g. in the arguments: the whole query first, else its first word that occurs.
    # @return [Hash, nil] field and a snippet with the match marked [[like this]]
    def match(action)
      return if @words.empty?

      fields = ActionSearchText.fields(action, nil).select { |field| SNIPPET_FIELDS.include?(field.first) }
      hit = first_hit(fields, @words.join(' '), @words) ||
            @words.lazy.filter_map { |word| first_hit(fields, word, [word]) }.first
      hit && { field: hit.first, snippet: hit.last }
    end

    private

    def narrowed(scope)
      scope = scope.writes if @filters[:write_only]
      @filters.slice(*COLUMN_FILTERS).compact_blank.reduce(scope) do |result, (column, value)|
        result.where(column => value)
      end
    end

    def words_of(query)
      folded = Tools::Read::TextFold.fold(query.to_s.first(MAX_QUERY))
      folded.split(/\s+/).select { |word| word.length >= MIN_WORD }.uniq.first(MAX_WORDS)
    end

    def time(key, end_of_day: false)
      value = @filters[key]
      return if value.blank?

      time = Time.zone.iso8601(value.to_s)
      end_of_day && value.to_s.match?(/\A\d{4}-\d{2}-\d{2}\z/) ? time.end_of_day : time
    rescue ArgumentError
      raise InvalidFilter, "#{key} must be an ISO 8601 date or time"
    end

    # The date range, plus id bounds from the nearest actions outside it, so that a scan in id order stops early.
    def dated(scope)
      scope = scope.where(created_at: @from..) if @from
      scope = scope.where(created_at: ..@to) if @to
      low = @from && id_before(@from - ID_BOUND_SLACK)
      high = @to && id_after(@to + ID_BOUND_SLACK)
      scope = scope.where(id: (low + 1)..) if low
      scope = scope.where(id: ...high) if high
      scope
    end

    def id_before(time)
      @actions.where(created_at: ...time).order(created_at: :desc, id: :desc).pick(:id)
    end

    def id_after(time)
      @actions.where(created_at: time..).order(:created_at, :id).pick(:id)
    end

    # @return [Array<String>, nil] record_changes probes for the element and the analyses, files and comments on it
    def element_records
      type = @filters[:element_type].to_s
      return if type.empty?

      raise InvalidFilter, "element_type must be one of: #{ELEMENT_TYPES.join(', ')}" if ELEMENT_TYPES.exclude?(type)

      klass = API::ELEMENT_CLASS[type]
      id = Integer(@filters[:element_id], exception: false) || raise(InvalidFilter, 'element_id must be an integer')
      owned_records(klass.name, id).map { |record_type, record_id| [{ type: record_type, id: record_id }].to_json }
    end

    def owned_records(type, id)
      containers = container_ids(type, id)
      attachments = Attachment.unscoped.where(attachable_type: 'Container', attachable_id: containers)
                              .or(Attachment.unscoped.where(attachable_type: type, attachable_id: id)).pluck(:id)
      comments = Comment.where(commentable_type: type, commentable_id: id).pluck(:id)
      [[type, id]] + containers.map { |cid| ['Container', cid] } + attachments.map { |aid| ['Attachment', aid] } +
        comments.map { |cid| ['Comment', cid] }
    end

    # Every container below the element's root, deleted ones too: a reverted analysis keeps its action. The root is
    # the container that names the element; some roots have no container_type.
    def container_ids(type, id)
      sql = <<~SQL.squish
        WITH RECURSIVE tree AS (
          SELECT id FROM containers WHERE containable_type = ? AND containable_id = ?
          UNION SELECT containers.id FROM containers JOIN tree ON containers.parent_id = tree.id
        ) SELECT id FROM tree
      SQL
      ActiveRecord::Base.connection.select_values(ActiveRecord::Base.sanitize_sql_array([sql, type, id])).map(&:to_i)
    end

    def first_hit(fields, phrase, tokens)
      fields.each do |name, text|
        found = Tools::Read::TextSnippet.find(text, phrase, tokens)
        return [name, found.snippet] if found
      end
      nil
    end
  end
end
