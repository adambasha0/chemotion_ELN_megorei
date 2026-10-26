# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Files::GetFile do
  include_context 'with mcp file tools'

  let(:analysis) { analyses_of(sample).first }
  let(:dataset) { create(:container, parent: analysis, container_type: 'dataset', name: 'run 1') }

  def file(trait = nil, owner: user, on: dataset, **attributes)
    create(:attachment, *[trait].compact, attachable: on, created_by: owner.id, **attributes)
  end

  def download_claims(url)
    Mcp::Tools::Files::SignedUrl.verify(:download, url.split('/').last)
  end

  it 'returns a small text file inline with where it belongs' do
    attachment = file(:with_csv_file)

    result = call_tool('get_file', 'attachment_id' => attachment.id)

    expect(result[:content].last).to eq(type: 'text', text: Rails.root.join('spec/fixtures/upload.csv').read)
    expect(result[:structuredContent]).to include(
      id: attachment.id, filename: 'upload.csv', size: attachment.filesize,
      analysis: include(id: analysis.id), dataset: { id: dataset.id, name: 'run 1' },
      element: include(type: 'sample', id: sample.id, url: a_string_including("/sample/#{sample.id}"))
    )
    expect(result[:structuredContent]).not_to have_key(:download_url)
  end

  it 'returns a small image as an image block' do
    attachment = file(:with_png_image)

    result = call_tool('get_file', 'attachment_id' => attachment.id)

    expect(result[:content].first).to include(type: 'image', mimeType: 'image/png',
                                              data: Base64.strict_encode64(attachment.read_file))
  end

  it 'returns a download URL for anything else' do
    attachment = file(:with_pdf)

    data = tool_data('get_file', 'attachment_id' => attachment.id)

    expect(data[:download_url]).to include('/api/v1/mcp/files/')
    expect(download_claims(data[:download_url]))
      .to eq('user_id' => user.id, 'api_token_id' => token.id, 'attachment_id' => attachment.id)
  end

  it 'returns text over 64 KB as a download URL' do
    attachment = file(:with_csv_file)
    allow_any_instance_of(Attachment).to receive(:filesize).and_return(64.kilobytes + 1) # rubocop:disable RSpec/AnyInstance

    expect(tool_data('get_file', 'attachment_id' => attachment.id)).to have_key(:download_url)
  end

  describe 'access' do
    it "refuses another user's file and a staged upload with the message of a missing one" do
      foreign = create(:sample, creator: other_user, collections: [create(:collection, user: other_user)])
      foreign_file = file(:with_csv_file, owner: other_user, on: analyses_of(foreign).first)

      expect(tool_error('get_file', 'attachment_id' => foreign_file.id))
        .to eq "Attachment #{foreign_file.id} not found or not readable"
      expect(tool_error('get_file', 'attachment_id' => staged_upload.id)).to include('not found or not readable')
      expect(tool_error('get_file', 'attachment_id' => 0)).to include('attachment_id must be an integer >= 1')
    end

    it 'refuses a file of a sample shared below full detail' do
      owner_collection = create(:collection, user: other_user)
      shared = create(:sample, creator: other_user, collections: [owner_collection])
      create(:collection_share, collection: owner_collection, shared_with: user, permission_level: 0,
                                sample_detail_level: 3)
      shared_file = file(:with_csv_file, owner: other_user, on: analyses_of(shared).first)

      expect(tool_error('get_file', 'attachment_id' => shared_file.id)).to include('not found or not readable')
    end

    it 'refuses a file outside the collections of the token' do
      narrow = user.api_tokens.create!(
        name: 'narrow',
        agent_permissions: { access: 'read', collections: { mode: 'selected',
                                                            items: [{ id: create(:collection, user: user).id,
                                                                      access: 'read' }] } },
      )
      attachment = file(:with_csv_file)

      expect(tool_error('get_file', { 'attachment_id' => attachment.id },
                        as: Mcp::Server.new(user: user, api_token: narrow))).to include('not found or not readable')
    end
  end
end
