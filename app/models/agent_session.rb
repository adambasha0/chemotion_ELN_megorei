# frozen_string_literal: true

# == Schema Information
#
# Table name: agent_sessions
#
#  id               :uuid             not null, primary key
#  client_name      :string
#  client_version   :string
#  last_seen_at     :datetime
#  protocol_version :string
#  created_at       :datetime         not null
#  updated_at       :datetime         not null
#  api_token_id     :bigint
#  user_id          :bigint           not null
#
# Indexes
#
#  index_agent_sessions_on_api_token_id  (api_token_id)
#  index_agent_sessions_on_user_id       (user_id)
#
# Foreign Keys
#
#  fk_rails_...  (api_token_id => api_tokens.id) ON DELETE => nullify
#  fk_rails_...  (user_id => users.id)
#

# One MCP connection of an AI agent acting for a user. Its id is the Mcp-Session-Id the client echoes.
class AgentSession < ApplicationRecord
  belongs_to :user
  belongs_to :api_token, optional: true
  has_many :agent_actions, dependent: :nullify

  scope :for_user, ->(user) { where(user_id: user.id) }
end
