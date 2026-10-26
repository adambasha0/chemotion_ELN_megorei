# frozen_string_literal: true

# Indexes for the activity log's cursor pagination, badge counts, proposal expiry and per-token filter.
class AddAuditIndexesToAgentActions < ActiveRecord::Migration[6.1]
  def change
    add_index :agent_actions, %i[user_id id]
    add_index :agent_actions, :user_id, where: "review_state = 'unreviewed'",
                                        name: 'index_agent_actions_on_user_id_unreviewed'
    add_index :agent_actions, %i[user_id expires_at], where: "status = 'pending'",
                                                      name: 'index_agent_actions_on_user_id_pending'
    add_index :agent_actions, %i[api_token_id id]
  end
end
