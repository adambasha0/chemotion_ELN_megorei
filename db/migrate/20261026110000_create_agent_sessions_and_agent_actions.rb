# frozen_string_literal: true

# The AI agent action log: one agent_session per MCP connection, one agent_action per tools/call.
class CreateAgentSessionsAndAgentActions < ActiveRecord::Migration[6.1]
  def change
    create_table :agent_sessions, id: :uuid do |t|
      t.references :user, null: false, foreign_key: true
      t.references :api_token, foreign_key: { on_delete: :nullify }
      t.string :client_name
      t.string :client_version
      t.string :protocol_version
      t.datetime :last_seen_at
      t.timestamps
    end

    create_table :agent_actions do |t|
      t.references :user, null: false, foreign_key: true, index: false
      t.references :agent_session, type: :uuid, foreign_key: { on_delete: :nullify }
      t.references :api_token, foreign_key: { on_delete: :nullify }, index: false
      t.string :tool_name, null: false
      t.boolean :write, null: false, default: false
      t.jsonb :arguments, null: false, default: {}
      t.jsonb :result_summary
      t.text :error
      t.string :status, null: false, default: 'pending'
      t.jsonb :record_changes, null: false, default: []
      t.string :review_state, null: false, default: 'unreviewed'
      t.datetime :reviewed_at
      t.bigint :reviewed_by_id
      t.datetime :reverted_at
      t.bigint :reverted_by_id
      t.jsonb :revert_report
      t.integer :duration_ms
      t.timestamps
      t.index %i[user_id created_at]
    end
  end
end
