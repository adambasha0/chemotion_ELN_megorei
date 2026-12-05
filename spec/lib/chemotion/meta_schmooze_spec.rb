# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Chemotion::MetaSchmooze do
  let(:pids) { [] }
  let(:schmooze) do
    described_class.new(
      root: Rails.root.to_s,
      schmooze_methods: {
        answer: 'function(){ return 42; }',
        hang: 'function(){ return new Promise(function(){}); }',
      },
    )
  end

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

  it 'returns the answer and stops the node process' do
    expect(schmooze.answer).to eq 42
    expect(pids).to contain_exactly(satisfy { |pid| !alive?(pid) })
  end

  context 'when the node process does not answer in time' do
    before { allow(described_class).to receive(:timeout).and_return(2) }

    it 'raises a TimeoutError and kills the process' do
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      expect { schmooze.hang }.to raise_error(described_class::TimeoutError, /hang took over 2 s/)
      expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 5
      expect(pids).to contain_exactly(satisfy { |pid| !alive?(pid) })
    end
  end
end
