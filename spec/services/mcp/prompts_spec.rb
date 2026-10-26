# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Prompts do
  let(:user) { create(:person) }
  let(:permissions) { Mcp::Permissions.unrestricted }
  let(:server) { Mcp::Server.new(user: user) }

  def rpc(method, params = {})
    server.handle('jsonrpc' => '2.0', 'id' => 1, 'method' => method, 'params' => params)
  end

  before { allow(Mcp::Permissions).to receive(:for_token).and_return(permissions) }

  it 'announces the prompts capability' do
    expect(rpc('initialize')[:result][:capabilities]).to include(prompts: { listChanged: false })
  end

  it 'lists every prompt with its arguments' do
    prompts = rpc('prompts/list')[:result][:prompts]
    expect(prompts.pluck(:name)).to eq %w[
      weekly_report experimental_section plan_next_experiment safety_check register_samples notebook_check pi_digest
    ]
  end

  it 'refers only to tools the server offers' do
    tool_names = Mcp::Tools.all.map(&:tool_name)
    referenced = described_class.all.flat_map do |prompt|
      prompt.new.render('reaction_id' => '1').dig(:messages, 0, :content, :text).scan(/\b[a-z]+(?:_[a-z]+)+\b/)
    end
    tool_like = referenced.uniq.grep(/\A(get|list|create|update|find|summarize|check|add|reaction)_/)
    expect(tool_like.reject { |name| name.end_with?('_id', '_ids') })
      .to all(be_in(tool_names))
  end

  it 'renders a prompt with its arguments' do
    params = { 'name' => 'experimental_section', 'arguments' => { 'reaction_id' => '97' } }
    result = rpc('prompts/get', params)[:result]
    expect(result[:messages].first)
      .to include(role: 'user', content: include(text: include('reaction 97 in ACS style')))
  end

  it 'renders notebook_check for a collection and date' do
    arguments = { 'collection' => '51', 'since' => '2026-10-01' }
    text = rpc('prompts/get', 'name' => 'notebook_check', 'arguments' => arguments)
           .dig(:result, :messages, 0, :content, :text)

    expect(text).to include('check_entries with collection_id 51 and since 2026-10-01', 'add_comment',
                            'Only after I agree')
  end

  it 'renders pi_digest with the number of days' do
    text = rpc('prompts/get', 'name' => 'pi_digest', 'arguments' => { 'days' => '14', 'collection' => '53' })
           .dig(:result, :messages, 0, :content, :text)

    expect(text).to include('last 14 days', 'collection_id 53', "since #{14.days.ago.to_date}", 'summarize_work',
                            'check_entries')
    expect(rpc('prompts/get', 'name' => 'pi_digest')[:result][:messages][0][:content][:text]).to include('last 7 days')
  end

  it 'rejects a missing required argument' do
    error = rpc('prompts/get', 'name' => 'safety_check', 'arguments' => {})[:error]
    expect(error).to include(code: Mcp::Server::INVALID_PARAMS, message: include('reaction_id'))
  end

  it 'rejects an unknown prompt' do
    expect(rpc('prompts/get', 'name' => 'nope')[:error][:code]).to eq Mcp::Server::INVALID_PARAMS
  end

  context 'with a read-only agent token' do
    before { allow(permissions).to receive(:write_allowed?).and_return(false) }

    it 'hides prompts that write' do
      expect(rpc('prompts/list')[:result][:prompts].pluck(:name)).not_to include('register_samples')
    end

    it 'refuses to render them' do
      expect(rpc('prompts/get', 'name' => 'register_samples')[:error][:code]).to eq Mcp::Server::INVALID_PARAMS
    end
  end
end
