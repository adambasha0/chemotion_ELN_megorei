# frozen_string_literal: true

# OAuth 2.1 for the MCP endpoint: one grant is one agent ApiToken; codes and access/refresh tokens resolve to it.
class CreateOauthTables < ActiveRecord::Migration[6.1]
  def change
    create_table :oauth_clients do |t|
      t.string :client_id, null: false
      t.string :registration_type, null: false
      t.string :client_name
      t.string :client_uri
      t.string :application_type, null: false, default: 'web'
      t.jsonb :redirect_uris, null: false, default: []
      t.datetime :metadata_fetched_at
      t.timestamps
      t.index :client_id, unique: true
    end

    add_reference :api_tokens, :oauth_client, foreign_key: { on_delete: :nullify }
    add_column :api_tokens, :last_used_at, :datetime

    create_table :oauth_authorization_codes do |t|
      t.string :code_digest, null: false
      t.references :user, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :oauth_client, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :api_token, foreign_key: { on_delete: :nullify }, index: false
      t.string :redirect_uri, null: false
      t.string :code_challenge, null: false
      t.string :resource, null: false
      t.string :scope
      t.jsonb :agent_permissions, null: false
      t.datetime :grant_expires_at, null: false
      t.datetime :expires_at, null: false
      t.datetime :used_at
      t.timestamps
      t.index :code_digest, unique: true
    end

    create_table :oauth_tokens do |t|
      t.references :api_token, null: false, foreign_key: { on_delete: :cascade }
      t.string :token_type, null: false
      t.string :token_digest, null: false
      t.string :resource, null: false
      t.datetime :expires_at, null: false
      t.datetime :used_at
      t.datetime :revoked_at
      t.timestamps
      t.index :token_digest, unique: true
    end
  end
end
