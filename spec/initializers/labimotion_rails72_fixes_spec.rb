# frozen_string_literal: true

require 'rails_helper'

# config/initializers/labimotion_rails72_fixes.rb works around two labimotion 2.3.4 bugs under Rails 7.2.
# TEMPORARY: remove together with the initializer once labimotion is fixed upstream.
# rubocop:disable RSpec/DescribeClass
RSpec.describe 'labimotion Rails 7.2 workarounds' do
  describe 'Labimotion::ElementsSample#sample' do
    let(:user) { create(:person) }
    let(:sample) { create(:sample, creator: user) }
    let(:element) { create(:element, creator: user) }
    let!(:link) { Labimotion::ElementsSample.create!(element_id: element.id, sample_id: sample.id) }

    it 'points at ::Sample, not at the module Labimotion::Sample' do
      expect(Labimotion::ElementsSample.reflect_on_association(:sample).klass).to eq(Sample)
    end

    it 'reads the sample of a link' do
      expect(link.reload.sample).to eq(sample)
    end

    it 'reads the samples of a generic element through its links' do
      expect(element.reload.samples).to contain_exactly(sample)
    end

    it 'keeps a single presence check on the sample' do
      orphan = Labimotion::ElementsSample.new(element_id: element.id)
      orphan.valid?
      expect(orphan.errors.where(:sample).size).to be <= 1
    end
  end

  describe 'Labimotion::DatasetKlass.find_by_mode' do
    let(:term) { 'CHMO:0000595' }
    let!(:assigned) { klass('CHMO:0000001', term => { 'mode' => 'assigned' }) }
    let!(:inferred) { klass('CHMO:0000002', term => { 'mode' => 'inferred' }) }

    before { klass('CHMO:0000003', 'CHMO:0000999' => { 'mode' => 'assigned' }) }

    def klass(ols_term_id, super_class_of)
      create(:dataset_klass, ols_term_id: ols_term_id, super_class_of: super_class_of)
    end

    it 'finds the templates assigned to a term without PG::IndeterminateDatatype' do
      expect(Labimotion::DatasetKlass.find_assigned_templates(term).to_a).to contain_exactly(assigned)
    end

    it 'finds the templates inferred for a term' do
      expect(Labimotion::DatasetKlass.find_inferred_templates(term).to_a).to contain_exactly(inferred)
    end
  end
end
# rubocop:enable RSpec/DescribeClass
