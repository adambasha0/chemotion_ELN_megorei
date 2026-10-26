# frozen_string_literal: true

module Mcp
  # The Logidze history of one record, read for reverting agent actions. Hash columns are rebuilt from Logidze's
  # partial jsonb diffs the way the History tab does it (cf. Versioning::Serializers::ChangeMerging).
  class RecordHistory
    include Versioning::Serializers::ChangeMerging

    IGNORED_COLUMNS = %w[id created_at updated_at log_data].freeze

    attr_reader :record, :versions

    # @param record [ApplicationRecord] loaded with its log_data
    def initialize(record)
      @record = record
      @versions = record.log_data&.versions || []
    end

    def meta(index)
      @versions[index].data['m'] || {}
    end

    # @return [Integer, nil] index of the first version the agent action wrote
    def first_index_of(action_id)
      indexes_of(action_id).first
    end

    def last_index_of(action_id)
      indexes_of(action_id).last
    end

    # The record's columns that the versions from +index+ on changed.
    def columns_changed_since(index)
      columns = @versions[index..].flat_map { |version| version.changes.keys }.uniq - IGNORED_COLUMNS
      columns.select { |column| record.has_attribute?(column) }
    end

    # The record's columns that the versions of the agent action changed.
    def columns_written_by(action_id)
      columns = indexes_of(action_id).flat_map { |index| @versions[index].changes.keys }.uniq - IGNORED_COLUMNS
      columns.select { |column| record.has_attribute?(column) }
    end

    # Whether the column now holds the value it had right after version +index+.
    def holds?(column, index)
      comparable(value_at(column, index)) == comparable(record[column])
    end

    # The column's value right after version +index+, cast like the column.
    def value_at(column, index)
      raw = @versions[0..index].reduce(nil) do |state, version|
        version.changes.key?(column) ? merge_change(column, state, version.changes[column]) : state
      end
      record.class.type_for_attribute(column).deserialize(raw)
    end

    # Whether the logged history ends in the record's current value, i.e. it can be trusted to restore the column.
    def complete?(column)
      comparable(value_at(column, @versions.size - 1)) == comparable(record[column])
    end

    private

    def indexes_of(action_id)
      @indexes_of ||= {}
      @indexes_of[action_id] ||= @versions.each_index.select do |index|
        meta(index)['source'] == 'mcp' && meta(index)['agent_action_id'] == action_id
      end
    end

    def comparable(value)
      JSON.parse({ value: value }.to_json)['value']
    end
  end
end
