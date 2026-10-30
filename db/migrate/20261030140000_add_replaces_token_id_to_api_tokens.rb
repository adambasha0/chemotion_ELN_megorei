# frozen_string_literal: true

# The token a manual agent token replaced; the replacement continues its agent action history.
class AddReplacesTokenIdToApiTokens < ActiveRecord::Migration[6.1]
  def change
    add_reference :api_tokens, :replaces_token, foreign_key: { to_table: :api_tokens, on_delete: :nullify }
  end
end
