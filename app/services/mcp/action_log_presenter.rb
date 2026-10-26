# frozen_string_literal: true

module Mcp
  # JSON of the AI agent activity view: actions whose changes carry a label and a collection the user can open the
  # record in, and the sessions they belong to.
  class ActionLogPresenter
    # @param user [User] the viewer, who owns the actions
    def initialize(user)
      @user = user
    end

    def action(action)
      actions([action]).first
    end

    # @param actions [Enumerable<AgentAction>]
    # @param preview [Boolean] shorten arguments and changes for the list (cf. ListPreview)
    def actions(actions, preview: false)
      actions = actions.to_a
      @preview = preview
      resolve(actions.flat_map { |action| listed_changes(action) })
      @proposal_tokens = proposal_tokens(actions)
      actions.map { |action| action_json(action) }
    end

    # @param changes [Array<Hash>] record_changes entries
    # @return [Array<Hash>] the entries with label and collection_id, as in an action's changes
    def change_entries(changes)
      resolve(changes)
      changes.map { |change| change_json(change) }
    end

    # @param sessions [Enumerable<AgentSession>]
    def sessions(sessions)
      sessions = sessions.to_a
      counts = AgentAction.where(agent_session_id: sessions.map(&:id)).group(:agent_session_id, :write).count
      sessions.map { |session| session_json(session, counts) }
    end

    private

    def resolve(changes)
      @refs = record_refs(changes)
      @collection_labels = Collection.with_deleted.where(id: changes.pluck('collection_id').compact.uniq)
                                     .pluck(:id, :label).to_h
    end

    def listed_changes(action)
      @preview ? ListPreview.changes(action.record_changes) : action.record_changes
    end

    def action_json(action)
      arguments, truncated = @preview ? ListPreview.arguments(action.arguments) : [action.arguments, false]
      {
        id: action.id, tool_name: action.tool_name, write: action.write,
        status: action.expired? ? 'expired' : action.status,
        review_state: action.review_state, created_at: action.created_at, duration_ms: action.duration_ms,
        arguments: arguments, arguments_truncated: truncated, result_summary: action.result_summary,
        error: action.error, changes: listed_changes(action).map { |change| change_json(change) },
        changes_total: action.record_changes.size, agent_session_id: action.agent_session_id,
        client_name: action.agent_session&.client_name, api_token_id: action.api_token_id
      }.merge(review_json(action))
    end

    def review_json(action)
      preview = @preview ? ListPreview.proposal_preview(action.proposal_preview) : action.proposal_preview
      {
        reviewed_at: action.reviewed_at, reverted_at: action.reverted_at, revert_report: action.revert_report,
        proposal_preview: preview, expires_at: action.expires_at,
        rejection_reason: action.rejection_reason, approved_by: action.approved_by&.name,
        approved_at: action.approved_at
      }.merge(approval_json(action))
    end

    # A proposal says whether approving can also set its tool to auto on its token ("always allow").
    def approval_json(action)
      return {} unless action.proposal?

      tool = Tools.find(action.tool_name)
      token = @proposal_tokens[action.api_token_id]
      allowable = tool && token&.agent_token? && Permissions.for_token(token).approval_for(tool) != :off
      { tool_title: tool&.title, can_always_allow: allowable.present? }
    end

    def proposal_tokens(actions)
      ids = actions.select(&:proposal?).filter_map(&:api_token_id).uniq
      ids.empty? ? {} : ApiToken.active.where(id: ids, user_id: @user.id).index_by(&:id)
    end

    # An added_to_collection entry names the collection it was added to, and its label.
    def change_json(change)
      ref = @refs.fetch([change['type'], change['id']], {})
      json = {
        type: change['type'], id: change['id'], action: change['action'],
        label: ref[:label] || "#{change['type']} #{change['id']}", collection_id: ref[:collection_id]
      }
      json.merge!(ref.slice(:target_type, :target_id))
      return json unless change['action'] == 'added_to_collection'

      json.merge(collection_id: change['collection_id'], collection_label: @collection_labels[change['collection_id']])
    end

    def session_json(session, counts)
      writes = counts.fetch([session.id, true], 0)
      {
        id: session.id, client_name: session.client_name, client_version: session.client_version,
        created_at: session.created_at, last_seen_at: session.last_seen_at,
        api_token_id: session.api_token_id, api_token_name: session.api_token&.name,
        action_count: writes + counts.fetch([session.id, false], 0), write_count: writes
      }
    end

    # @return [Hash{Array(String, Integer) => Hash}] label and collection_id per [type, id]
    def record_refs(changes)
      changes.group_by { |change| change['type'] }.each_with_object({}) do |(type, typed), refs|
        ids = typed.pluck('id').uniq
        klass = record_class(type)
        refs.merge!(comment_refs(ids)) if type == 'Comment'
        refs.merge!(typed_refs(klass, ids)) if klass
      end
    end

    # A comment is labelled and opened by the element it is on: "Comment" + "on reaction R-12".
    def comment_refs(ids)
      comments = Comment.where(id: ids).to_a
      targets = comments.group_by(&:commentable_type).each_with_object({}) do |(type, typed), refs|
        klass = record_class(type)
        refs.merge!(typed_refs(klass, typed.map(&:commentable_id).uniq)) if klass
      end
      comments.to_h do |comment|
        type = comment.commentable_type
        target = targets.fetch([type, comment.commentable_id], {})
        [['Comment', comment.id], { label: "on #{type.underscore.humanize(capitalize: false)} #{target[:label]}".strip,
                                    collection_id: target[:collection_id], target_type: type,
                                    target_id: comment.commentable_id }]
      end
    end

    def typed_refs(klass, ids)
      records = klass.respond_to?(:with_deleted) ? klass.with_deleted.where(id: ids) : klass.where(id: ids)
      collection_ids = klass == Collection ? readable_collection_ids(ids) : element_collection_ids(klass, ids)
      records.to_h do |record|
        [[klass.name, record.id], { label: label(record), collection_id: collection_ids[record.id] }]
      end
    end

    def record_class(type)
      return Collection if type == 'Collection'

      API::ELEMENT_CLASS.values.find { |klass| klass.name == type }
    end

    def label(record)
      return record.label if record.is_a?(Collection)

      record.try(:short_label).presence || record.try(:name).presence
    end

    def readable_collections
      Collection.accessible_for(@user).unscope(:order).select(:id)
    end

    def readable_collection_ids(ids)
      Collection.where(id: ids).where(id: readable_collections).pluck(:id).index_with { |id| id }
    end

    # One readable collection per element: the user's own before shared ones, a regular one before "All".
    def element_collection_ids(klass, ids)
      join = klass.collections_element_class
      return {} if join.nil?

      foreign_key = join.element_foreign_key
      rows = join.joins(:collection).where(foreign_key => ids, collection_id: readable_collections)
                 .pluck(foreign_key, 'collections.id', 'collections.user_id', 'collections.is_locked')
      rows.group_by(&:first).transform_values do |candidates|
        candidates.min_by { |_, id, owner_id, locked| [owner_id == @user.id ? 0 : 1, locked ? 1 : 0, id] }[1]
      end
    end
  end
end
