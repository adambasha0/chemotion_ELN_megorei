# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'QuillToPlainText' do
  subject(:lib) { Chemotion::QuillToPlainText }

  describe 'convert' do
    let(:delta_ops) do
      [
        { insert: "Hello\n" },
        { insert: 'This is colorful', attributes: { color: '#f00' } },
      ]
    end
    let(:plain_text) do
      "Hello\nThis is colorful"
    end

    it 'converts a quill delta ops as ruby array to plain text' do
      expect(lib.convert(delta_ops)).to match(plain_text)
    end

    it 'converts a quill delta ops as ruby json string to plain text' do
      expect(lib.convert(delta_ops.to_json)).to match(plain_text)
    end
  end

  describe 'convert empty array' do
    let(:delta_ops) do
      []
    end
    let(:plain_text) do
      ''
    end

    it 'converts a quill delta ops as ruby array to plain text' do
      expect(lib.convert(delta_ops)).to match(plain_text)
    end

    it 'converts a quill delta ops as ruby json string to plain text' do
      expect(lib.convert(delta_ops.to_json)).to match(plain_text)
    end
  end

  describe 'convert empty delta' do
    let(:delta_ops) do
      "{\"ops\":[{\"insert\":\"\"}]}"
    end
    let(:delta_ops_multi) do
      "{\"ops\":[{\"insert\":\"\"},{\"insert\":\"\"}]}"
    end
    let(:plain_text) do
      ''
    end

    it 'converts a quill delta ops as ruby array to plain text' do
      expect(lib.convert(delta_ops)).to match(plain_text)
    end

    it 'converts a quill delta ops as ruby json string to plain text' do
      expect(lib.convert(JSON.parse(delta_ops))).to match(plain_text)
    end

    it 'converts a quill delata with multiple empty inserts' do
      expect(lib.convert(JSON.parse(delta_ops_multi))).to match(plain_text)
    end
  end

  describe 'convert long delta' do
    let(:delta_ops) do
      "{\"ops\":[{\"insert\":\"#{'a' * 10_000}\"}]}"
    end
    let(:plain_text) do
      'a' * 10_000
    end

    it 'converts a long quill delta ops to plain text' do
      expect(lib.convert(delta_ops)).to match(plain_text)
    end
  end

  describe 'blank_content?' do
    [
      nil,
      '',
      {},
      { 'ops' => [] },
      { 'ops' => [{ 'insert' => "\n" }] },
      { 'ops' => [{ 'insert' => "\n", 'attributes' => { 'header' => 1 } }] },
      { 'ops' => [{ 'insert' => '' }, { 'insert' => "\n" }] },
      { 'ops' => [{ 'insert' => " \t\u00a0\n" }] },
      [{ 'insert' => "\n" }],
      '{"ops":[{"insert":"","attributes":{"bold":true}},{"insert":"\\n"}]}',
    ].each do |content|
      it "treats #{content.inspect} as blank" do
        expect(lib.blank_content?(content)).to be true
      end
    end

    [
      { 'ops' => [{ 'insert' => "x\n" }] },
      { 'ops' => [{ 'insert' => "\n" }, { 'insert' => "x\n" }] },
      { 'ops' => [{ 'insert' => { 'image' => 'data:image/png;base64,AAAA' } }, { 'insert' => "\n" }] },
      '{"ops":[{"insert":"x\\n"}]}',
      'not json',
    ].each do |content|
      it "treats #{content.inspect} as content" do
        expect(lib.blank_content?(content)).to be false
      end
    end
  end

  describe 'hardening' do
    let(:pids) { [] }

    def alive?(pid)
      Process.kill(0, pid)
      true
    rescue Errno::ESRCH
      false
    end

    before do
      allow(Open3).to receive(:popen3).and_wrap_original do |original, *args, **kwargs|
        original.call(*args, **kwargs).tap { |process| pids << process[3].pid }
      end
    end

    context 'when the delta is over MAX_INPUT_SIZE' do
      let(:text) { 'a' * (Chemotion::QuillToPlainText::MAX_INPUT_SIZE + 1) }
      let(:delta) { { 'ops' => [{ 'insert' => text }, { 'insert' => { 'image' => 'data:image/png;base64,AAAA' } }] } }

      it 'converts it in Ruby without a node process' do
        expect(lib.convert(delta)).to eq "#{text} "
        expect(pids).to be_empty
      end
    end

    context 'when the node process hangs' do
      let(:hanging) do
        Chemotion::MetaSchmooze.new(
          root: Rails.root.to_s,
          schmooze_methods: { convert: ->(_) { 'function(){ return new Promise(function(){}); }' } },
        )
      end

      before do
        allow(Chemotion::MetaSchmooze).to receive(:timeout).and_return(2)
        allow(Chemotion::QuillToPlainText).to receive(:new).and_return(hanging)
        allow(Rails.logger).to receive(:warn)
      end

      it 'kills it and falls back to the Ruby conversion' do
        delta = [{ insert: "Hello\n" }, { insert: { formula: 'x' } }, { insert: 'world' }]

        expect(lib.convert(delta)).to eq "Hello\n world"
        expect(Rails.logger).to have_received(:warn).with(/took over 2 s; converted in Ruby instead/)
        expect(pids).to all(satisfy { |pid| !alive?(pid) })
      end
    end

    context 'when called from several threads at once' do
      it 'converts each delta with its own process and leaves none running' do
        results = Array.new(6) do |index|
          Thread.new { lib.convert([{ insert: "text #{index}" }]) }
        end.map(&:value)

        expect(results).to eq(Array.new(6) { |index| "text #{index}" })
        expect(pids.size).to eq 6
        expect(pids).to all(satisfy { |pid| !alive?(pid) })
      end
    end
  end
end
