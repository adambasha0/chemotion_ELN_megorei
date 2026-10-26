# frozen_string_literal: true

require 'rails_helper'

# The signed upload and download URLs of the MCP file tools (Mcp::Tools::Files::UploadEndpoint, DownloadEndpoint).
describe 'MCP file transfer URLs' do # rubocop:disable RSpec/DescribeClass
  include_context 'with mcp file tools'
  include_context 'with MCP agent access'

  let(:csv) { Rails.root.join('spec/fixtures/upload.csv') }

  def request_upload(as: server, filename: 'run1.csv')
    tool_data('request_upload', { 'filename' => filename }, as: as)
  end

  def put_file(url, body = File.binread(csv), headers = {})
    put url.sub(%r{\Ahttps?://[^/]+}, ''), params: body,
                                           headers: { 'Content-Type' => 'application/octet-stream' }.merge(headers)
  end

  def json
    JSON.parse(response.body)
  end

  describe 'upload' do
    it 'stores the raw body as a staged upload of the user and token, without a bearer token', :aggregate_failures do
      upload = request_upload

      put_file(upload[:upload_url])

      expect(response).to have_http_status(:created)
      expect(json).to include('upload_id' => upload[:upload_id], 'filename' => 'run1.csv', 'size' => File.size(csv),
                              'checksum' => Digest::MD5.file(csv).hexdigest)
      staged = Mcp::Tools::Files::StagedUpload.find(user: user, api_token_id: token.id, upload_id: upload[:upload_id])
      expect(staged).to have_attributes(attachable_id: nil, attachable_type: nil, created_by: user.id)
      expect(staged.read_file).to eq File.binread(csv)
    end

    it 'accepts a multipart upload with POST' do
      upload = request_upload

      post upload[:upload_url].sub(%r{\Ahttps?://[^/]+}, ''),
           params: { file: Rack::Test::UploadedFile.new(csv, 'text/csv') }

      expect(response).to have_http_status(:created)
      expect(json['size']).to eq File.size(csv)
    end

    it 'works once' do
      upload = request_upload
      put_file(upload[:upload_url])

      expect { put_file(upload[:upload_url]) }.not_to change(Attachment, :count)
      expect(response).to have_http_status(:conflict)
    end

    it 'refuses an expired URL' do
      upload = request_upload

      travel(16.minutes) { put_file(upload[:upload_url]) }

      expect(response).to have_http_status(:forbidden)
      expect(json['error']).to include('invalid or has expired', 'request_upload again')
    end

    it 'refuses a forged URL and a download URL' do
      upload = request_upload
      put_file(upload[:upload_url].sub(/.\z/) { |last| last == 'a' ? 'b' : 'a' })
      expect(response).to have_http_status(:forbidden)

      attachment = create(:attachment, :with_pdf, attachable: analyses_of(sample).first, created_by: user.id)
      put_file(tool_data('get_file', 'attachment_id' => attachment.id)[:download_url].sub('/files/', '/uploads/'))
      expect(response).to have_http_status(:forbidden)
    end

    it 'refuses a body over the size limit' do
      stub_const('ENV', ENV.to_h.merge('MCP_UPLOAD_MAX_BYTES' => '10'))
      upload = request_upload

      expect { put_file(upload[:upload_url]) }.not_to change(Attachment, :count)
      expect(response).to have_http_status(:payload_too_large)
    end

    it 'refuses an empty body' do
      put_file(request_upload[:upload_url], '')

      expect(response).to have_http_status(:bad_request)
    end

    it 'refuses the URL once the token is revoked or agent access is turned off' do
      upload = request_upload
      token.revoke!
      put_file(upload[:upload_url])
      expect(response).to have_http_status(:forbidden)

      second = request_upload(as: Mcp::Server.new(user: user))
      Matrice.find_by(name: Mcp::AgentAccess::MATRICE_NAME).update!(enabled: false)
      put_file(second[:upload_url])
      expect(response).to have_http_status(:forbidden)
    end

    it 'counts as a write call for the rate limit' do
      stub_const('ENV', ENV.to_h.merge('MCP_RATE_LIMIT_WRITES' => '1'))
      upload = request_upload # the tool call itself is the one allowed write

      put_file(upload[:upload_url])

      expect(response).to have_http_status(:too_many_requests)
    end

    it 'leaves the upload unusable for another user and another token' do
      upload = request_upload
      put_file(upload[:upload_url])
      other_token = user.api_tokens.create!(name: 'other', agent_permissions: token.agent_permissions)

      expect(tool_error('attach_files', { 'analysis_id' => analyses_of(sample).first.id,
                                          'attachments' => [upload[:upload_id]] },
                        as: Mcp::Server.new(user: user, api_token: other_token))).to include('has no uploaded file')
      expect(Mcp::Tools::Files::StagedUpload.find(user: other_user, api_token_id: token.id,
                                                  upload_id: upload[:upload_id])).to be_nil
    end

    it 'does not give an agent token access to the rest of the API' do
      get '/api/v1/collections/roots', headers: { 'Authorization' => "Bearer #{token.plain_token}" }

      expect(response).to have_http_status(:forbidden)
    end
  end

  describe 'download' do
    let(:attachment) { create(:attachment, :with_pdf, attachable: analyses_of(sample).first, created_by: user.id) }

    def download_url(as: server)
      tool_data('get_file', { 'attachment_id' => attachment.id }, as: as)[:download_url].sub(%r{\Ahttps?://[^/]+}, '')
    end

    it 'serves the file as a download, repeatedly while valid', :aggregate_failures do
      url = download_url

      2.times { get url }

      expect(response).to have_http_status(:ok)
      expect(response.body.b).to eq Rails.root.join('spec/fixtures/upload.pdf').binread
      expect(response.headers['Content-Type']).to eq 'application/octet-stream'
      expect(response.headers['X-Content-Type-Options']).to eq 'nosniff'
      expect(response.headers['Content-Disposition']).to start_with('attachment; filename="upload.pdf"')
    end

    it 'refuses an expired URL' do
      url = download_url

      travel(16.minutes) { get url }

      expect(response).to have_http_status(:forbidden)
    end

    it 'refuses once the user lost access to the element' do
      url = download_url
      CollectionsSample.where(sample: sample).delete_all

      get url

      expect(response).to have_http_status(:not_found)
    end

    it "refuses another user's URL for a file the user cannot read, and an upload URL" do
      foreign = create(:sample, creator: other_user, collections: [create(:collection, user: other_user)])
      foreign_file = create(:attachment, :with_pdf, attachable: analyses_of(foreign).first, created_by: other_user.id)
      url, = Mcp::Tools::Files::SignedUrl.generate(:download, 'user_id' => user.id, 'api_token_id' => token.id,
                                                              'attachment_id' => foreign_file.id)
      get url.sub(%r{\Ahttps?://[^/]+}, '')
      expect(response).to have_http_status(:not_found)

      get request_upload[:upload_url].sub(%r{\Ahttps?://[^/]+}, '').sub('/uploads/', '/files/')
      expect(response).to have_http_status(:forbidden)
    end
  end
end
