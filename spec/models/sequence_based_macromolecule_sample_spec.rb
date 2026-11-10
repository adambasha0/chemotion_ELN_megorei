# frozen_string_literal: true

require 'rails_helper'

RSpec.describe SequenceBasedMacromoleculeSample do
  describe 'short label' do
    let(:user) { create(:person) }

    def label_for(owner)
      sample = build(:sequence_based_macromolecule_sample, short_label: nil, user: owner)
      sample.send(:auto_assign_short_label)
      sample.short_label
    end

    it 'takes the next number of the user and counts it once' do
      user.update!(counters: user.counters.merge('sequence_based_macromolecule_samples' => '4'))

      expect(label_for(user)).to eq("#{user.name_abbreviation}-sbmmS5")
      expect(user.reload.counters['sequence_based_macromolecule_samples']).to eq('5')
    end

    it 'does not repeat a number taken through another copy of the user' do
      stale_copy = User.find(user.id)
      first = label_for(user)

      expect(label_for(stale_copy)).not_to eq(first)
      expect(user.reload.counters['sequence_based_macromolecule_samples']).to eq('2')
    end

    it 'keeps a label that is already set' do
      sample = build(:sequence_based_macromolecule_sample, short_label: 'SBMM-S-7', user: user)

      expect { sample.send(:auto_assign_short_label) }
        .not_to(change { user.reload.counters['sequence_based_macromolecule_samples'] })
    end
  end
end
