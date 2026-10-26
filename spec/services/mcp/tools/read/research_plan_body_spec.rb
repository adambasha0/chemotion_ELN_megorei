# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Read::ResearchPlanBody do
  describe '.convert' do
    it 'maps each field type to a compact entry and drops empty text' do
      body = [
        { 'type' => 'richtext', 'title' => 'Aim', 'value' => { 'ops' => [{ 'insert' => "Goal\n" }] } },
        { 'type' => 'richtext', 'value' => { 'ops' => [{ 'insert' => "\n" }] } },
        { 'type' => 'reaction', 'value' => { 'reaction_id' => 7 } },
        { 'type' => 'image', 'value' => { 'file_name' => 'scheme.png', 'public_name' => 'secret-uuid' } },
        { 'type' => 'ketcher', 'value' => {} },
      ]

      expect(described_class.convert(body)).to eq [
        { type: 'text', title: 'Aim', text: 'Goal' }, { type: 'reaction', id: 7 },
        { type: 'image', file_name: 'scheme.png' }, { type: 'ketcher' }
      ]
    end

    it 'turns a table into columns and rows and truncates long ones' do
      rows = Array.new(60) { |i| { 'pos' => "A#{i}", 'name' => "S#{i}" } }
      body = [{ 'type' => 'table', 'title' => 'Plate',
                'value' => { 'columns' => [{ 'field' => 'pos', 'headerName' => 'Position' }, { 'field' => 'name' }],
                             'rows' => rows } }]

      table = described_class.convert(body).first

      expect(table).to include(type: 'table', title: 'Plate', columns: %w[Position name], rows_total: 60)
      expect(table[:rows].size).to eq 50
      expect(table[:rows].first).to eq %w[A0 S0]
    end
  end
end
