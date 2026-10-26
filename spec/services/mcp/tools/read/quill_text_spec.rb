# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Read::QuillText do
  def text(ops)
    described_class.to_text(ops)
  end

  describe '.to_text' do
    it 'joins inserts and keeps line breaks' do
      expect(text([{ 'insert' => 'Line one' }, { 'insert' => "\n" }, { 'insert' => "Line two\n" }]))
        .to eq "Line one\nLine two"
    end

    it 'prefixes headers, lists and quotes' do
      ops = [
        { 'insert' => 'Title' }, { 'insert' => "\n", 'attributes' => { 'header' => 2 } },
        { 'insert' => 'one' }, { 'insert' => "\n", 'attributes' => { 'list' => 'ordered' } },
        { 'insert' => 'two' }, { 'insert' => "\n", 'attributes' => { 'list' => 'ordered' } },
        { 'insert' => 'dot' }, { 'insert' => "\n", 'attributes' => { 'list' => 'bullet' } },
        { 'insert' => 'said' }, { 'insert' => "\n", 'attributes' => { 'blockquote' => true } }
      ]

      expect(text(ops)).to eq "## Title\n1. one\n2. two\n- dot\n> said"
    end

    it 'ignores inline formatting and names embeds' do
      ops = [{ 'insert' => 'bold', 'attributes' => { 'bold' => true } }, { 'insert' => { 'image' => 'x' } }]

      expect(text(ops)).to eq 'bold[image]'
    end

    it 'returns an empty string for anything that is not a delta' do
      expect([text(nil), text('x'), text([nil, 1])]).to all(eq(''))
    end
  end
end
