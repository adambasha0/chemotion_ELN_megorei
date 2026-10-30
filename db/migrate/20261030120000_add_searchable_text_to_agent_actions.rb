# frozen_string_literal: true

# Search of the AI agent action log: folded text with a trigram index (cf. Mcp::ActionSearchText), and a GIN index
# for the actions that changed a given record (record_changes @> ...).
class AddSearchableTextToAgentActions < ActiveRecord::Migration[6.1]
  disable_ddl_transaction!

  BATCH_SIZE = 1000

  # Without AgentAction's callbacks, which would refresh the text row by row.
  class Action < ActiveRecord::Base
    self.table_name = 'agent_actions'
  end

  class Session < ActiveRecord::Base
    self.table_name = 'agent_sessions'
  end

  def up
    add_column :agent_actions, :searchable_text, :text unless column_exists?(:agent_actions, :searchable_text)
    backfill
    add_index :agent_actions, :searchable_text, using: :gin, opclass: :gin_trgm_ops, algorithm: :concurrently,
                                                name: 'index_agent_actions_on_searchable_text_trgm', if_not_exists: true
    add_index :agent_actions, :record_changes, using: :gin, opclass: :jsonb_path_ops, algorithm: :concurrently,
                                               if_not_exists: true
  end

  def down
    remove_index :agent_actions, name: 'index_agent_actions_on_record_changes', algorithm: :concurrently,
                                 if_exists: true
    remove_index :agent_actions, name: 'index_agent_actions_on_searchable_text_trgm', algorithm: :concurrently,
                                 if_exists: true
    remove_column :agent_actions, :searchable_text
  end

  private

  def backfill
    Action.reset_column_information
    say_with_time 'Filling agent_actions.searchable_text' do
      Action.where(searchable_text: nil).in_batches(of: BATCH_SIZE).sum { |batch| fill(batch) }
    end
  end

  # @return [Integer] the number of rows filled
  def fill(batch)
    actions = batch.select(:id, :agent_session_id, :tool_name, :write, :arguments, :result_summary,
                           :proposal_preview, :error, :rejection_reason).to_a
    clients = Session.where(id: actions.filter_map(&:agent_session_id)).pluck(:id, :client_name).to_h
    values = actions.map do |action|
      "(#{action.id}, #{connection.quote(Mcp::ActionSearchText.build(action, clients[action.agent_session_id]))})"
    end
    connection.update(<<~SQL.squish)
      UPDATE agent_actions SET searchable_text = v.text
      FROM (VALUES #{values.join(', ')}) AS v(id, text) WHERE agent_actions.id = v.id
    SQL
  end
end
