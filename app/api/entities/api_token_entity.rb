# frozen_string_literal: true

module Entities
  class ApiTokenEntity < Grape::Entity
    expose :id
    expose :name
    expose :expires_at do |token|
      token.expires_at&.to_i
    end

    expose :revoked do |token|
      token.revoked_at.present?
    end

    expose :agent_permissions
    expose :agent_token?, as: :is_agent_token
    expose :agent_collections
    expose :last_used_at do |token|
      token.last_used_at&.to_i
    end
    expose :connected_app, if: ->(token, _options) { token.connected_app? } do |token|
      client = token.oauth_client
      { name: client.display_name, client_uri: client.client_uri }
    end

    private

    # The selected collections; label is nil once a collection is gone or no longer accessible.
    def agent_collections
      items = object.agent_permissions&.dig('collections', 'items') || []
      ids = ApiToken.agent_collection_ids(object.agent_permissions)
      return [] if ids.empty?

      labels = Collection.accessible_for(object.user).where(id: ids).reorder(nil).pluck(:id, :label).to_h
      items.map { |item| { id: item['id'], label: labels[item['id']], access: item['access'] } }
    end
  end
end
