# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Analysis::Units do
  describe '.reaction_temperature' do
    def converted(text, unit = '°C', data = [])
      described_class.reaction_temperature('userText' => text, 'valueUnit' => unit, 'data' => data)
    end

    it 'converts numbers, ranges and other units to °C and keeps free text' do
      expect([converted('25'), converted('20-25'), converted('373.15', 'K'), converted('212', '°F')]).to eq [
        { value: 25.0, unit: '°C' }, { min: 20.0, max: 25.0, unit: '°C' }, { value: 100.0, unit: '°C' },
        { value: 100.0, unit: '°C' }
      ]
      expect(converted('reflux')).to eq(text: 'reflux')
    end

    it 'falls back to the range of the temperature profile' do
      expect(converted('', '°C', [{ 'value' => '0' }, { 'value' => '40' }])).to eq(min: 0.0, max: 40.0, unit: '°C')
    end
  end

  it 'converts durations to hours' do
    expect(['30 Minute(s)', '2 Day(s)', 'overnight'].map { |text| described_class.reaction_duration(text) })
      .to eq [{ value: 0.5, unit: 'h' }, { value: 48.0, unit: 'h' }, { text: 'overnight' }]
  end

  it 'converts amounts to milli units and drops empty ones' do
    expect([described_class.amount(0.0015, 'g'), described_class.amount(2, 'μmol'), described_class.amount(0, 'l')])
      .to eq [{ value: 1.5, unit: 'mg' }, { value: 0.002, unit: 'mmol' }, nil]
  end
end
