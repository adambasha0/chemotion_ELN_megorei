# frozen_string_literal: true

require 'rails_helper'

# The fence reads api_tokens.agent_permissions alone; chemotion_mcp's own specs cover /api/v1/mcp.
describe API do
  let(:user) { create(:person) }
  let(:agent_token) do
    user.api_tokens.create!(name: 'agent').tap do |token|
      permissions = { 'access' => 'read', 'collections' => { 'mode' => 'all', 'items' => [] } }
      token.update_column(:agent_permissions, permissions) # rubocop:disable Rails/SkipsModelValidations
    end
  end

  def bearer(token)
    { 'Authorization' => "Bearer #{token.plain_token}" }
  end

  context 'with an agent token' do
    it 'refuses a normal route' do
      get '/api/v1/collections', headers: bearer(agent_token)
      expect(response).to have_http_status(:forbidden)
    end

    it 'refuses a public route' do
      get '/api/v1/public/ping', headers: bearer(agent_token)
      expect(response).to have_http_status(:forbidden)
    end
  end

  it 'lets a classic token reach normal routes' do
    get '/api/v1/collections', headers: bearer(user.api_tokens.create!(name: 'classic'))
    expect(response).to have_http_status(:ok)
  end

  context 'with a browser session that also sends an agent token' do
    include_context 'api request authorization context'

    it 'authenticates by the session, unrestricted' do
      get '/api/v1/collections', headers: bearer(agent_token)
      expect(response).to have_http_status(:ok)
    end
  end
end
