# frozen_string_literal: true

module Mcp
  # JSON of the AI agent activity view: actions whose changes carry a label and a collection the user can open the
  # record in, and the sessions they belong to.
  class ActionLogPresenter
    OWNED_TYPES = %w[Comment Container Attachment].freeze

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
        refs.merge!(owned_refs(type, ids)) if OWNED_TYPES.include?(type)
        refs.merge!(typed_refs(klass, ids)) if klass
      end
    end

    # A record that is not an element is labelled and opened by the element it belongs to: "Comment" + "on reaction
    # R-12", "Analysis" + "NMR on sample S-1" (cf. TYPE_LABELS in agentActivityUtils.js).
    def owned_refs(type, ids)
      records = owned_records(type, ids)
      owners = records.to_h { |record| [record.id, owner_of(record)] }
      targets = owner_refs(owners.values.compact)
      records.to_h do |record|
        owner = owners[record.id]
        target = targets.fetch(owner, {})
        [[type, record.id], owned_ref(record, owner, target)]
      end
    end

    def owned_records(type, ids)
      klass = type.constantize
      klass.respond_to?(:with_deleted) ? klass.with_deleted.where(id: ids).to_a : klass.where(id: ids).to_a
    end

    # @return [Array(String, Integer), nil] type and id of the element the record belongs to
    def owner_of(record)
      case record
      when Comment then [record.commentable_type, record.commentable_id]
      when Container then container_owner(record)
      when Attachment then attachment_owner(record)
      end
    end

    # Walks up through deleted containers too, so a reverted analysis still names its element.
    def container_owner(container)
      container = Container.with_deleted.find_by(id: container.parent_id) while container&.parent_id
      [container.containable_type, container.containable_id] if container&.containable_id
    end

    def attachment_owner(attachment)
      return [attachment.attachable_type, attachment.attachable_id] unless attachment.attachable_type == 'Container'

      dataset = Container.with_deleted.find_by(id: attachment.attachable_id)
      dataset && container_owner(dataset)
    end

    def owned_ref(record, owner, target)
      place = owner && "on #{owner.first.underscore.humanize(capitalize: false)} #{target[:label]}".strip
      what = case record
             when Container then container_label(record)
             when Attachment then record.filename
             end
      ref = { label: [what, place].compact.join(' '), collection_id: target[:collection_id] }
      owner ? ref.merge(target_type: owner.first, target_id: owner.last) : ref
    end

    def container_label(container)
      container.container_type == 'analysis' ? container.name : "#{container.container_type} #{container.name}".strip
    end

    def owner_refs(owners)
      owners.uniq.group_by(&:first).each_with_object({}) do |(type, pairs), refs|
        klass = record_class(type)
        refs.merge!(typed_refs(klass, pairs.map(&:last))) if klass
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
