# frozen_string_literal: true

# Propose-then-apply mode: a write tool call of a propose-mode agent token is stored for the user to approve.
class AddProposalsToAgentActions < ActiveRecord::Migration[6.1]
  def change
    change_table :agent_actions, bulk: true do |t|
      t.jsonb :proposal_preview
      t.datetime :expires_at
      t.text :rejection_reason
      t.bigint :approved_by_id
      t.datetime :approved_at
    end
  end
end
