# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::DeepLinks do
  subject(:links) { described_class.new(user, Mcp::Permissions.unrestricted) }

  let(:user) { create(:person) }
  let(:collection) { create(:collection, user: user) }
  let(:sample) { create(:sample, creator: user, collections: [collection]) }
  let(:root) { Rails.application.config.root_url.to_s.chomp('/') }

  it 'links an element that names its type' do
    result = links.decorate({ id: sample.id, type: 'sample' })
    expect(result[:url]).to eq "#{root}/mydb/collection/#{collection.id}/sample/#{sample.id}"
  end

  it 'links list items by the element_type of their parent' do
    result = links.decorate({ 'element_type' => 'sample', 'items' => [{ 'id' => sample.id }] })
    expect(result['items'].first['url']).to end_with "/sample/#{sample.id}"
  end

  it 'leaves an element without a collection the user can open unlinked' do
    foreign = create(:sample, creator: create(:person))
    expect(links.decorate({ id: foreign.id, type: 'sample' })).not_to have_key(:url)
  end

  it 'respects the agent token restrictions' do
    permissions = Mcp::Permissions.unrestricted
    allow(permissions).to receive(:readable_collection_ids).and_return([])
    result = described_class.new(user, permissions).decorate({ id: sample.id, type: 'sample' })
    expect(result).not_to have_key(:url)
  end
end
