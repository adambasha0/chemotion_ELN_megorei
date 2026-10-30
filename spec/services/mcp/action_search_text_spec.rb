# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::ActionSearchText do
  let(:user) { create(:person) }

  def text(**attributes)
    action = AgentAction.new({ user: user, tool_name: 'update_sample', write: true }.merge(attributes))
    described_class.build(action, nil)
  end

  it 'keeps the string values of arguments, results and previews, not their keys or numbers' do
    built = text(arguments: { 'id' => 7, 'name' => 'Aspirin' }, result_summary: { 'short_label' => 'CU1-12' },
                 proposal_preview: { 'changes' => [{ 'label' => 'Flask B' }] })
    expect(built).to eq 'update_sample aspirin cu1-12 flask b'
  end

  it 'leaves out the results of read calls' do
    expect(text(write: false, result_summary: { 'name' => 'Aspirin' })).to eq 'update_sample'
  end

  it 'leaves out inline file contents and molfiles' do
    arguments = { 'inline_files' => [{ 'filename' => 'ab_1h.jdx', 'content_text' => '##TITLE=secret peaks' }],
                  'samples' => [{ 'name' => 'S1', 'molfile' => "\n  RDKit 2D\n\n  1  0  0" }] }
    expect(text(arguments: arguments)).to eq 'update_sample ab_1h.jdx s1'
  end

  it 'leaves out URLs, data URLs, API tokens and base64-like runs' do
    token = "chemtoken_#{SecureRandom.urlsafe_base64(32)}"
    blob = Base64.strict_encode64(SecureRandom.random_bytes(60))
    arguments = { 'note' => "see https://eln.example/up/#{blob}?sig=1 and #{token}",
                  'image' => "data:image/png;base64,#{blob}", 'raw' => "left #{blob} right" }
    expect(text(arguments: arguments)).to eq 'update_sample see and left right'
  end

  it 'keeps long chemical names and labels' do
    name = '1-ethyl-3-(3-dimethylaminopropyl)carbodiimide-hydrochloride-solution-in-dmf'
    expect(text(arguments: { 'name' => name, 'key' => 'XLYOFNOQVPJJNP-UHFFFAOYSA-N' }))
      .to eq "update_sample #{name} xlyofnoqvpjjnp-uhfffaoysa-n"
  end

  it 'never keeps the result of request_upload, which holds a signed URL' do
    result = { 'upload_url' => 'http://localhost/api/v1/mcp/uploads/abc', 'filename' => 'a.jdx' }
    expect(text(tool_name: 'request_upload', result_summary: result)).to eq 'request_upload'
  end

  it 'caps the text' do
    expect(text(arguments: { 'body' => 'word ' * 1000 }).length).to eq described_class::MAX_LENGTH
  end

  it 'names the fields a search can point at' do
    action = AgentAction.new(user: user, tool_name: 'add_comment', write: true, error: 'Boom',
                             arguments: { 'content' => 'Recrystallise' })
    expect(described_class.fields(action, 'Claude').map(&:first)).to eq %w[tool client arguments error]
  end
end
