# frozen_string_literal: true

require 'rails_helper'

describe Mcp::Server do
  describe 'tools/call over the rate limit' do
    let(:user) { create(:person) }
    let(:token) { user.api_tokens.create!(name: 'agent') }
    let(:server) { described_class.new(user: user, api_token: token) }
    let(:runs) { [] }
    let(:write_tool) do
      runs = self.runs
      Class.new(Mcp::Tool) do
        tool 'write_it', description: 'Write', read_only: false, input_schema: {}

        define_method(:call) do |_arguments|
          runs << :write_it
          {}
        end
      end
    end

    before do
      stub_const('ENV', ENV.to_h.merge('MCP_RATE_LIMIT_CALLS' => '3', 'MCP_RATE_LIMIT_WRITES' => '1'))
      allow(Mcp::Tools).to receive(:find).and_call_original
      allow(Mcp::Tools).to receive(:find).with('write_it').and_return(write_tool)
    end

    def message(method, params = {})
      { 'jsonrpc' => '2.0', 'id' => 1, 'method' => method, 'params' => params }
    end

    def call_tool(name)
      server.handle(message('tools/call', 'name' => name, 'arguments' => {})).fetch(:result)
    end

    it 'answers a call over the limit with an error result and neither runs nor records it' do
      call_tool('write_it')
      result = nil
      expect { result = call_tool('write_it') }.not_to change(AgentAction, :count)
      expect(runs).to eq [:write_it]
      expect(result).to match(isError: true, content: [{ type: 'text', text: include('at most 1 write tool calls') }])
    end

    it 'counts reads and writes against the call limit' do
      call_tool('write_it')
      2.times { call_tool('list_collections') }
      expect(call_tool('list_collections')[:content].first[:text]).to include('at most 3 tool calls')
    end

    it 'does not count initialize, tools/list or ping' do
      server.handle([message('initialize'), message('tools/list'), message('ping')] * 2)
      expect(Array.new(3) { call_tool('list_collections')[:isError] }).to all(be false)
    end
  end
end
