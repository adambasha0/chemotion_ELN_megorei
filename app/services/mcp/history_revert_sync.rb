# frozen_string_literal: true

module Mcp
  # Keeps agent actions in step with reverts made in the History tab. Each action whose changes a History revert
  # touched gets its review state recomputed from the records' current values, and the revert in its revert_report.
  class HistoryRevertSync
    # @param changes [Array<Hash>] the History revert payload: klass_name, db_id and fields ({ name, value })
    # @param user [User] the user who reverted
    def self.call(changes, user)
      new(changes, user).call
    rescue StandardError => e
      Rails.logger.error("[MCP] agent action sync after a History revert failed: #{e.class}: #{e.message}")
    end

    def initialize(changes, user)
      @fields = Array(changes).each_with_object(Hash.new { |hash, key| hash[key] = [] }) do |change, fields|
        names = Array(change['fields']).map { |field| field['name'].to_s.split('.').first }
        fields[[change['klass_name'].to_s, change['db_id'].to_i]].concat(names)
      end
      @user = user
    end

    def call
      return [] if @fields.empty?

      candidates.select { |action| touched?(action) }.each { |action| sync!(action) }
    end

    private

    def candidates
      @fields.keys.map { |type, id| AgentAction.writes.where('record_changes @> ?', [{ type: type, id: id }].to_json) }
             .reduce(:or).where.not(status: %w[pending running]).order(:id).to_a
    end

    # Whether the revert left a column the action wrote at the action's value or at the value before it, so a
    # revert of a later change of the same column leaves earlier actions alone. A record the action created counts
    # when the revert deleted or restored it (an analysis or dataset).
    def touched?(action)
      action.record_changes.any? do |change|
        names = @fields[[change['type'], change['id']]]
        next false if names.empty?

        case change['action']
        when 'created' then names.include?('deleted_at')
        when 'updated' then touched_columns?(action, change, names)
        end
      end
    end

    def touched_columns?(action, change, names)
      state = record_state(action, change)
      state && names.any? { |name| touched_column?(state, name) }
    end

    # A field not named after a column (cf. the History serializers' field definitions) counts as touching.
    def touched_column?(state, name)
      return true unless state[:record].has_attribute?(name)
      return false unless state[:columns].include?(name)

      state[:history].holds?(name, state[:first] - 1) || state[:history].holds?(name, state[:last])
    end

    def sync!(action)
      states = action.record_changes.filter_map { |change| state_of(action, change) }
      review_state = review_state_for(action, states)
      entry = { 'via' => 'history', 'user_id' => @user.id, 'at' => Time.current.iso8601 }
      action.update!(review_state: review_state, revert_report: Array(action.revert_report) + [entry],
                     **reverted_attributes(review_state))
    end

    def reverted_attributes(review_state)
      return { reverted_at: nil, reverted_by_id: nil } unless review_state.in?(%w[reverted partially_reverted])

      { reverted_at: Time.current, reverted_by_id: @user.id }
    end

    def review_state_for(action, states)
      return action.review_state if states.empty?
      return 'reverted' if states.all?(:reverted)
      return 'partially_reverted' if states.any? { |state| state != :applied }

      action.reviewed_at ? 'accepted' : 'unreviewed'
    end

    # @return [Symbol, nil] :reverted, :partial or :applied; nil when it cannot be told
    def state_of(action, change)
      case change['action']
      when 'created' then created_state(change)
      when 'added_to_collection' then membership_state(change)
      else updated_state(action, change)
      end
    end

    def updated_state(action, change)
      state = record_state(action, change)
      return if state.nil? || state[:columns].empty?

      back = state[:columns].count { |column| state[:history].holds?(column, state[:first] - 1) }
      return :applied if back.zero?

      back == state[:columns].size ? :reverted : :partial
    end

    def created_state(change)
      klass = change['type'].safe_constantize
      return unless klass.is_a?(Class) && klass < ApplicationRecord

      scope = klass.respond_to?(:with_deleted) ? klass.with_deleted : klass.all
      record = scope.find_by(id: change['id'])
      record.nil? || record.try(:deleted_at).present? ? :reverted : :applied
    end

    def membership_state(change)
      klass = API::ELEMENT_CLASS.values.find { |element_class| element_class.name == change['type'] }
      join = klass&.collections_element_class
      return if join.nil?

      in_collection = join.exists?(join.element_foreign_key => change['id'], collection_id: change['collection_id'])
      in_collection ? :applied : :reverted
    end

    # The record's history and the columns the action changed in it, memoized per action and record.
    def record_state(action, change)
      @record_states ||= {}
      key = [action.id, change['type'], change['id']]
      return @record_states[key] if @record_states.key?(key)

      @record_states[key] = load_record_state(action, change)
    end

    def load_record_state(action, change)
      record = logged_record(change)
      history = record && RecordHistory.new(record)
      first = history&.first_index_of(action.id)
      return if first.nil? || first.zero?

      { record: record, history: history, first: first, last: history.last_index_of(action.id),
        columns: history.columns_written_by(action.id) }
    end

    def logged_record(change)
      klass = change['type'].safe_constantize
      return unless klass.is_a?(Class) && klass.respond_to?(:has_logidze?)

      (klass.respond_to?(:with_deleted) ? klass.with_deleted : klass).with_log_data.find_by(id: change['id'])
    end
  end
end
