# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Server do
  subject(:server) { described_class.new(user: user) }

  let(:user) { create(:person) }
  let(:echo_tool) do
    Class.new(Mcp::Tool) do
      tool 'echo', description: 'Echo', input_schema: { properties: { text: { type: 'string' } } }

      def call(arguments)
        raise Mcp::ToolError, 'empty' if arguments['text'] == ''

        { text: fetch_arg!(arguments, :text) }
      end
    end
  end

  let(:rename_tool) do
    Class.new(Mcp::Tool) do
      tool 'rename', description: 'Rename', read_only: false,
                     input_schema: { properties: { id: { type: 'integer' }, name: { type: 'string' } } }

      def call(arguments)
        sample = Sample.find(arguments['id'])
        sample.update!(name: arguments['name']) if arguments['name']
        changed!(sample, :updated) if arguments['name']
        { id: sample.id, note: arguments['note'] }.compact
      end
    end
  end

  def rpc(method, params = nil, id: 1)
    message = { 'jsonrpc' => '2.0', 'id' => id, 'method' => method }
    message['params'] = params if params
    server.handle(message)
  end

  before do
    allow(Mcp::Tools).to receive_messages(all: [echo_tool], find: nil)
    allow(Mcp::Tools).to receive(:find).with('echo').and_return(echo_tool)
    allow(Mcp::Tools).to receive(:find).with('rename').and_return(rename_tool)
  end

  describe 'initialize' do
    it 'echoes a supported protocol version' do
      result = rpc('initialize', 'protocolVersion' => '2025-03-26')[:result]
      expect(result).to include(protocolVersion: '2025-03-26', capabilities: include(tools: { listChanged: false }))
    end

    it 'falls back to the latest version for an unknown one' do
      expect(rpc('initialize', 'protocolVersion' => '1999-01-01')[:result][:protocolVersion]).to eq '2025-06-18'
    end

    it 'starts an agent session with the client info' do
      client_info = { 'name' => 'Claude Code', 'version' => '2.1' }
      rpc('initialize', 'protocolVersion' => '2025-03-26', 'clientInfo' => client_info)
      expect(server.session).to have_attributes(
        user: user, client_name: 'Claude Code', client_version: '2.1', protocol_version: '2025-03-26',
      )
    end

    it 'reports the started session' do
      expect { rpc('initialize', {}) }.to change(server, :session_started?).from(false).to(true)
    end
  end

  it 'lists tool definitions' do
    tools = rpc('tools/list')[:result][:tools]
    expect(tools).to contain_exactly(include(name: 'echo', annotations: include(readOnlyHint: true)))
  end

  describe 'tools/call' do
    it 'returns text and structured content' do
      result = rpc('tools/call', 'name' => 'echo', 'arguments' => { 'text' => 'hi' })[:result]
      expect(result).to include(isError: false, structuredContent: { text: 'hi' })
    end

    it 'reports a ToolError as a tool error, not a protocol error' do
      result = rpc('tools/call', 'name' => 'echo', 'arguments' => { 'text' => '' })[:result]
      expect(result).to include(isError: true, content: [{ type: 'text', text: 'empty' }])
    end

    it 'reports a missing argument as a tool error' do
      expect(rpc('tools/call', 'name' => 'echo', 'arguments' => {})[:result][:isError]).to be true
    end

    it 'rejects an unknown tool with invalid params' do
      expect(rpc('tools/call', 'name' => 'nope')[:error][:code]).to eq described_class::INVALID_PARAMS
    end
  end

  describe 'action log' do
    let(:session) { AgentSession.create!(user: user, client_name: 'Claude Code') }
    let(:sample) { create(:sample, name: 'before', creator: user) }

    def call(name, arguments)
      rpc('tools/call', 'name' => name, 'arguments' => arguments)
      AgentAction.order(:id).last
    end

    it 'records a read-only call as an accepted action' do
      action = call('echo', 'text' => 'hi')
      expect(action).to have_attributes(
        user: user, tool_name: 'echo', write: false, status: 'succeeded', review_state: 'accepted',
        arguments: { 'text' => 'hi' }, result_summary: { 'text' => 'hi' }, error: nil, record_changes: []
      )
    end

    it 'records the duration' do
      expect(call('echo', 'text' => 'hi').duration_ms).to be >= 0
    end

    it 'records a failed call' do
      expect(call('echo', 'text' => '')).to have_attributes(status: 'failed', error: 'empty', result_summary: nil)
    end

    it 'truncates a large result' do
      summary = call('echo', 'text' => 'x' * 5000).result_summary
      expect(summary).to include('truncated' => true, 'bytes' => be > 5000)
    end

    it 'keeps at most 1 KB of a read-only result' do
      summary = call('echo', 'text' => 'x' * 2000).result_summary
      expect(summary).to include('truncated' => true, 'preview' => have_attributes(bytesize: Mcp::ToolCall::READ_SUMMARY_BYTES))
    end

    it 'keeps up to 4 KB of a write result' do
      summary = call('rename', 'id' => sample.id, 'note' => 'x' * 2000).result_summary
      expect(summary).to eq('id' => sample.id, 'note' => 'x' * 2000)
    end

    context 'when a tool returns its own content blocks' do
      before do
        image_tool = Class.new(Mcp::Tool) do
          tool 'image', description: 'Image', input_schema: {}

          def call(_arguments)
            Mcp::ToolOutput.image('PNGDATA', id: 1)
          end
        end
        allow(Mcp::Tools).to receive(:find).with('image').and_return(image_tool)
      end

      it 'answers with them' do
        content = rpc('tools/call', 'name' => 'image', 'arguments' => {})[:result][:content]
        image = { type: 'image', mimeType: 'image/png', data: Base64.strict_encode64('PNGDATA') }
        expect(content).to include(image)
      end

      it 'records only the structured data' do
        expect(call('image', {}).result_summary).to eq('id' => 1)
      end
    end

    it 'records the changes of a write call for review' do
      action = call('rename', 'id' => sample.id, 'name' => 'after')
      expect(action).to have_attributes(
        write: true, review_state: 'unreviewed',
        record_changes: [{ 'type' => 'Sample', 'id' => sample.id, 'action' => 'updated' }]
      )
    end

    it 'keeps the collection of an element added to a collection' do
      add_tool = Class.new(Mcp::Tool) do
        tool 'add', description: 'Add', read_only: false, input_schema: {}

        def call(arguments)
          changed!(Sample.find(arguments['id']), :added_to_collection, collection_id: 7)
          {}
        end
      end
      allow(Mcp::Tools).to receive(:find).with('add').and_return(add_tool)
      expect(call('add', 'id' => sample.id).record_changes).to eq [
        { 'type' => 'Sample', 'id' => sample.id, 'action' => 'added_to_collection', 'collection_id' => 7 },
      ]
    end

    it 'accepts a write call that changed nothing' do
      expect(call('rename', 'id' => sample.id)).to have_attributes(write: true, review_state: 'accepted')
    end

    context 'with a session' do
      subject(:server) { described_class.new(user: user, session: session) }

      it 'records the action in the session' do
        expect(call('echo', 'text' => 'hi').agent_session).to eq session
      end

      it 'tags the changed records with the action in their history' do
        action = call('rename', 'id' => sample.id, 'name' => 'after')
        meta = Sample.with_log_data.find(sample.id).log_data.current_version.data['m']
        expect(meta).to include(
          '_r' => user.id, 'source' => 'mcp', 'agent_action_id' => action.id,
          'agent_session_id' => session.id, 'client' => 'Claude Code'
        )
      end
    end

    it 'clears the agent meta after the call' do
      call('rename', 'id' => sample.id, 'name' => 'after')
      meta = ActiveRecord::Base.connection.select_value("SELECT current_setting('logidze.meta', true)")
      expect(meta.present? ? JSON.parse(meta) : {}).not_to include('agent_action_id')
    end

    context 'when the token does not allow the tool' do
      let(:permissions) { Mcp::Permissions.unrestricted }

      before do
        allow(Mcp::Permissions).to receive(:for_token).and_return(permissions)
        allow(permissions).to receive(:tool_allowed?).and_return(false)
      end

      it 'does not list it' do
        expect(rpc('tools/list')[:result][:tools]).to eq []
      end

      it 'answers a call with a tool error' do
        result = rpc('tools/call', 'name' => 'echo', 'arguments' => { 'text' => 'hi' })[:result]
        expect(result).to include(isError: true, content: [include(text: include('does not allow'))])
      end

      it 'records the call as failed' do
        expect(call('echo', 'text' => 'hi')).to have_attributes(status: 'failed', error: include('does not allow'))
      end
    end
  end

  it 'answers an unknown method with method not found' do
    expect(rpc('nope')[:error][:code]).to eq described_class::METHOD_NOT_FOUND
  end

  it 'does not answer notifications' do
    expect(server.handle('jsonrpc' => '2.0', 'method' => 'notifications/initialized')).to be_nil
  end

  it 'answers only the requests of a batch' do
    batch = [
      { 'jsonrpc' => '2.0', 'id' => 7, 'method' => 'ping' },
      { 'jsonrpc' => '2.0', 'method' => 'notifications/x' },
    ]
    expect(server.handle(batch)).to eq [{ jsonrpc: '2.0', id: 7, result: {} }]
  end

  it 'rejects a message without jsonrpc 2.0' do
    expect(server.handle('id' => 1, 'method' => 'ping')[:error][:code]).to eq described_class::INVALID_REQUEST
  end
end
