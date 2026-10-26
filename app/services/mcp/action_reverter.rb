# frozen_string_literal: true

module Mcp
  # Undoes the record changes of one AgentAction, last change first, each record in its own transaction. A record
  # that anyone but this agent session changed since is reported as a conflict and left untouched.
  class ActionReverter
    class Conflict < StandardError; end
    class Skipped < StandardError; end

    include AnalysisFileRevert

    # Records without history that are not elements: reverting their creation deletes them.
    STANDALONE = [Collection, Comment].freeze

    # @param action [AgentAction]
    # @param user [User] the user reverting, who owns the action
    def initialize(action, user)
      @action = action
      @user = user
    end

    # @return [Array<Hash>] per change: type, id, action, outcome (reverted | conflict | skipped) and message
    def call
      report = with_revert_meta { @action.record_changes.reverse.map { |change| revert(change) } }
      save_state(report)
      report
    end

    private

    def revert(change)
      entry = change.slice('type', 'id', 'action')
      message = ActiveRecord::Base.transaction(requires_new: true) { revert_change(change) }
      entry.merge('outcome' => 'reverted', 'message' => message)
    rescue Skipped => e
      entry.merge('outcome' => 'skipped', 'message' => e.message)
    rescue Conflict, ActiveRecord::ActiveRecordError => e
      entry.merge('outcome' => 'conflict', 'message' => e.message)
    rescue StandardError => e
      Rails.logger.error("[MCP] revert of action #{@action.id} failed: #{e.class}: #{e.message}")
      entry.merge('outcome' => 'conflict', 'message' => "#{e.class}: #{e.message}")
    end

    def revert_change(change)
      return revert_added_to_collection(change) if change['action'] == 'added_to_collection'

      klass = record_class(change['type'])
      raise Skipped, "#{change['type']} changes cannot be reverted here" if klass.nil?
      return revert_created_standalone(klass, change['id']) if STANDALONE.include?(klass) && created?(change)

      record = scope(klass).find_by(id: change['id'])
      raise Skipped, 'The record no longer exists' if record.nil?

      created?(change) ? revert_created(record) : revert_updated(record)
    end

    def created?(change)
      change['action'] == 'created'
    end

    def revert_created_standalone(klass, id)
      klass == Collection ? revert_created_collection(id) : revert_created_comment(id)
    end

    def record_class(type)
      return Attachment if type == 'Attachment'

      (STANDALONE + API::ELEMENT_CLASS.values).find { |klass| klass.name == type } ||
        (VersionRevertPolicy::OWNING_ELEMENTS.key?(type) ? type.constantize : nil)
    end

    def scope(klass)
      scope = klass.respond_to?(:with_deleted) ? klass.with_deleted : klass.all
      klass.respond_to?(:has_logidze?) ? scope.with_log_data : scope
    end

    def revert_updated(record)
      raise Skipped, "#{record.class.name} changes have no history to revert from" unless logged?(record)

      authorize_update!(record)
      history = RecordHistory.new(record)
      first = history.first_index_of(@action.id)
      raise Skipped, 'No recorded change by this action' if first.nil?
      raise Skipped, 'Created by this action; revert its creation instead' if first.zero?

      ensure_only_agent_versions!(history, first)
      restore!(record, history, first)
      later_actions_message(history, first)
    end

    def restore!(record, history, first)
      history.columns_changed_since(first).each do |column|
        raise Conflict, "#{column} was changed outside the recorded history" unless history.complete?(column)

        record[column] = history.value_at(column, first - 1)
      end
      raise Skipped, 'Already reverted' unless record.changed?

      save_record!(record)
    end

    # Removes the element from that one collection like "Remove from collection" does, if it is still there.
    def revert_added_to_collection(change)
      ui_key, klass = API::ELEMENT_CLASS.find { |_key, element_class| element_class.name == change['type'] }
      raise Skipped, "#{change['type']} changes cannot be reverted here" if klass.nil?
      raise Skipped, 'It is no longer in the collection' unless in_collection?(klass, change)

      Usecases::Collections::RemoveElements.new(@user).perform!(
        collection_id: change['collection_id'], ui_state: { ui_key => { checkedIds: [change['id']] } },
      )
      raise Conflict, 'It is still used by a reaction or wellplate there' if in_collection?(klass, change)

      nil
    rescue Usecases::Collections::Errors::InsufficientPermissionError => e
      raise Conflict, e.message
    end

    def in_collection?(klass, change)
      join = klass.collections_element_class
      join.exists?(join.element_foreign_key => change['id'], collection_id: change['collection_id'])
    end

    def revert_created(record)
      return revert_created_analysis_file(record) if analysis_file_record?(record)

      raise Skipped, 'Already deleted' if record.try(:deleted_at).present?
      raise Skipped, "Reverting a created #{record.class.name} is not supported" unless element?(record)
      raise Conflict, 'You may not delete it' unless ElementPolicy.new(@user, record).destroy?

      ensure_unchanged_since_creation!(record)
      ensure_deletable!(record)
      join = record.class.collections_element_class
      join.delete_in_collection([record.id], Collection.where(user_id: @user.id).pluck(:id))
      join.update_tag_by_element_ids([record.id])
      record.destroy!
      nil
    end

    def revert_created_collection(id)
      collection = Collection.with_deleted.find_by(id: id)
      raise Skipped, 'The collection no longer exists' if collection.nil?
      raise Skipped, 'Already deleted' if collection.deleted_at.present?
      raise Conflict, 'Not your collection' unless collection.user_id == @user.id && !collection.is_locked
      raise Conflict, 'The collection is not empty' unless empty_collection?(collection)
      raise Conflict, 'The collection is shared' if collection.collection_shares.exists?

      collection.destroy!
      nil
    end

    # Comments have no history; one the user edited or resolved since is kept.
    def revert_created_comment(id)
      comment = Comment.find_by(id: id)
      raise Skipped, 'The comment no longer exists' if comment.nil?
      raise Conflict, 'Not your comment' unless comment.created_by == @user.id
      raise Conflict, 'The comment was changed after the agent added it' if comment.updated_at > comment.created_at

      comment.destroy!
      nil
    end

    def empty_collection?(collection)
      joins = Collection.reflect_on_all_associations(:has_many)
                        .select { |assoc| assoc.name.to_s.start_with?('collections_') }
      collection.children.none? && joins.none? { |assoc| collection.public_send(assoc.name).exists? }
    end

    def element?(record)
      API::ELEMENT_CLASS.value?(record.class)
    end

    def logged?(record)
      record.class.respond_to?(:has_logidze?) && record.log_data.present?
    end

    def authorize_update!(record)
      owners = VersionRevertPolicy::OWNING_ELEMENTS.fetch(record.class.name, ->(own) { [own] }).call(record)
      return if owners.all? { |owner| owner && ElementPolicy.new(@user, owner).update? }

      raise Conflict, 'You may not edit it'
    end

    def ensure_unchanged_since_creation!(record)
      if logged?(record)
        ensure_only_agent_versions!(RecordHistory.new(record), 0)
      elsif record.updated_at > @action.updated_at
        raise Conflict, 'Changed after the agent created it'
      end
    end

    # A sample still used by a reaction or wellplate stays, as in "Remove from all collections".
    def ensure_deletable!(record)
      raise Conflict, 'It is in a collection of another user' if record.collections.where.not(user_id: @user.id).exists?
      return unless record.is_a?(Sample)
      raise Conflict, 'It is used in a reaction' if ReactionsSample.exists?(sample_id: record.id)
      raise Conflict, 'It is used in a wellplate' if Well.exists?(sample_id: record.id)
    end

    def ensure_only_agent_versions!(history, first)
      foreign = (first...history.versions.size).reject { |index| own_version?(history.meta(index)) }
      return if foreign.empty?

      raise Conflict, "Changed by #{changed_by(history.meta(foreign.last))} after the agent"
    end

    def changed_by(meta)
      return 'an agent of another session' if meta['source'] == 'mcp'

      User.with_deleted.find_by(id: meta['_r'])&.name || 'a background process'
    end

    # Versions this action, a later action of its session, or a revert of one of them wrote.
    def own_version?(meta)
      %w[mcp agent_revert].include?(meta['source']) && own_action_ids.include?(meta['agent_action_id'])
    end

    def own_action_ids
      @own_action_ids ||= own_actions.where(id: @action.id..).pluck(:id)
    end

    # The action's session; a client that keeps no session is grouped by its token instead.
    def own_actions
      return AgentAction.where(agent_session_id: @action.agent_session_id) if @action.agent_session_id
      return AgentAction.where(id: @action.id) unless @action.api_token_id

      AgentAction.where(api_token_id: @action.api_token_id, agent_session_id: nil)
    end

    def later_actions_message(history, first)
      later = (first...history.versions.size).filter_map do |index|
        meta = history.meta(index)
        meta['agent_action_id'] if meta['source'] == 'mcp' && meta['agent_action_id'] != @action.id
      end.uniq
      "Also undid the later changes of #{later.map { |id| "action ##{id}" }.join(', ')}" if later.any?
    end

    # Validates only the reverted attributes, cf. Versioning::Reverters::BaseReverter#save_record!.
    def save_record!(record)
      record.validate
      unchanged = record.errors.attribute_names - record.changed.map(&:to_sym)
      unchanged.each { |attribute| record.errors.delete(attribute) }
      raise ActiveRecord::RecordInvalid, record if record.errors.any?

      record.save!(validate: false)
    end

    def with_revert_meta
      Logidze.with_responsible!(@user.id, 'source' => 'agent_revert', 'agent_action_id' => @action.id)
      yield
    ensure
      Logidze.clear_responsible!
    end

    # Nothing reverted and only conflicts keeps the review state; the report still says why. Entries of History
    # reverts (cf. HistoryRevertSync) stay in front of it.
    def save_state(report)
      history_entries = Array(@action.revert_report).select { |entry| entry.is_a?(Hash) && entry['via'] }
      attributes = { revert_report: history_entries + report }
      state = revert_state(report.pluck('outcome'))
      attributes.merge!(review_state: state, reverted_at: Time.current, reverted_by_id: @user.id) if state
      @action.update!(attributes)
    end

    def revert_state(outcomes)
      return 'reverted' if outcomes.exclude?('conflict')

      'partially_reverted' if outcomes.include?('reverted') || @action.review_state == 'partially_reverted'
    end
  end
end
