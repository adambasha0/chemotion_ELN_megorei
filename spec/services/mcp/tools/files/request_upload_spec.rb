# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Files::RequestUpload do
  include_context 'with mcp file tools'

  it 'returns an upload_id and a signed one-time URL bound to the user and token', :aggregate_failures do
    data = tool_data('request_upload', 'filename' => 'AB 12/1H.jdx', 'content_type' => 'chemical/x-jcamp-dx')

    token_part = data[:upload_url].split('/uploads/').last
    claims = Mcp::Tools::Files::SignedUrl.verify(:upload, token_part)
    expect(claims).to include('user_id' => user.id, 'api_token_id' => token.id, 'upload_id' => data[:upload_id],
                              'filename' => 'AB 12-1H.jdx', 'content_type' => 'chemical/x-jcamp-dx')
    expect(data).to include(method: 'PUT', max_bytes: 50.megabytes, filename: 'AB 12-1H.jdx')
    expect(data[:curl]).to include('-X PUT', '--data-binary @AB\\ 12-1H.jdx', data[:upload_url])
    expect(Mcp::Tools::Files::SignedUrl.verify(:download, token_part)).to be_nil
  end

  it 'writes nothing and leaves an accepted action without changes' do
    expect { tool_data('request_upload', 'filename' => 'a.csv') }.not_to change(Attachment, :count)
    expect(AgentAction.last).to have_attributes(write: true, status: 'succeeded', record_changes: [],
                                                review_state: 'accepted')
  end

  it 'refuses a file larger than the limit' do
    stub_const('ENV', ENV.to_h.merge('MCP_UPLOAD_MAX_BYTES' => '1000'))

    expect(tool_error('request_upload', 'filename' => 'a.csv', 'byte_size' => 1001))
      .to include('byte_size: the file is larger than the upload limit of 1000 bytes')
  end

  it 'refuses a missing or unusable file name' do
    expect(tool_error('request_upload', 'filename' => ' ')).to include('filename: must not be blank')
    expect(tool_error('request_upload', 'filename' => '.hidden')).to include('filename: is not a usable file name')
  end

  it 'is not offered to a read-only token' do
    readonly = user.api_tokens.create!(name: 'ro', agent_permissions: { access: 'read', collections: { mode: 'all' } })

    readonly_server = Mcp::Server.new(user: user, api_token: readonly)
    expect(tool_error('request_upload', { 'filename' => 'a.csv' }, as: readonly_server))
      .to include('does not allow the tool request_upload')
  end
end
