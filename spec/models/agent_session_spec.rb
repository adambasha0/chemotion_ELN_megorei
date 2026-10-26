# frozen_string_literal: true

require 'rails_helper'

RSpec.describe AgentSession do
  let(:user) { create(:person) }

  it 'gets a uuid' do
    expect(described_class.create!(user: user).id).to match(/\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/)
  end

  it 'scopes the sessions of a user' do
    own = described_class.create!(user: user)
    described_class.create!(user: create(:person))
    expect(described_class.for_user(user)).to eq [own]
  end

  it 'keeps the api token optional' do
    expect(described_class.new(user: user)).to be_valid
  end
end
