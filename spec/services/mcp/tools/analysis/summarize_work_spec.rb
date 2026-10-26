# frozen_string_literal: true

require 'rails_helper'
require_relative 'support/analysis_fixtures'

RSpec.describe Mcp::Tools::Analysis::SummarizeWork do
  include_context 'with mcp analysis fixtures'

  let(:no_analysis) { create(:root_container) }
  let(:aldehyde) { sample_for('O=Cc1ccccc1', name: 'benzaldehyde') }
  let(:product) do
    sample_for('O=C(/C=C/c1ccccc1)c1ccccc1', name: 'chalcone', real_amount_value: 1.5, real_amount_unit: 'g')
  end
  let!(:recent) do
    reaction_with(name: 'Aldol', status: 'Successful', temperature: temperature('25'), duration: '2 Hour(s)',
                  materials: { starting_material: [[aldehyde, 1.0]], product: [[product, 0.728]] })
  end

  def summary(arguments = {})
    tool_data('summarize_work', arguments)
  end

  describe 'counts and window' do
    let!(:touched_later) { backdate(own_reaction, created: 30.days.ago, updated: 1.day.ago) }
    let!(:old) { backdate(own_reaction, created: 20.days.ago) }

    def own_reaction
      create(:reaction, creator: user, collections: [own_collection])
    end

    it 'counts reactions created and updated in the last 7 days' do
      data = summary

      expect(data[:counts][:reaction]).to eq(created: 1, updated: 1)
      expect(data[:reactions].to_h { |item| [item[:id], item[:activity]] })
        .to eq(recent.id => 'created', touched_later.id => 'updated')
    end

    it 'uses since and until, with a date-only until including that day' do
      day = old.created_at.to_date.iso8601

      data = summary('since' => day, 'until' => day)

      expect(data[:reactions].pluck(:id)).to eq [old.id]
      expect(data[:window]).to include(since: "#{day}T00:00:00Z", until: "#{day}T23:59:59Z")
    end

    it 'counts samples as the ELN sample list does' do
      reactant = create(:sample, creator: user, collections: [own_collection])
      create(:reactions_reactant_sample, reaction: recent, sample: reactant)

      expect(summary[:counts][:sample]).to eq(created: 2, updated: 0)
    end

    it 'rejects a malformed date' do
      expect(tool_error('summarize_work', 'since' => 'last week')).to include('ISO 8601')
    end
  end

  describe 'reactions' do
    it 'reports conditions with units and products with yield and analyses by kind' do
      item = summary[:reactions].find { |entry| entry[:id] == recent.id }

      expect(item).to include(status: 'Successful', temperature: { value: 25.0, unit: '°C' },
                              duration: { value: 2.0, unit: 'h' }, starting_materials: ['benzaldehyde'])
      expect(item[:products]).to eq [{ sample_id: product.id, short_label: product.short_label, name: 'chalcone',
                                       yield_percent: 72.8, isolated: { value: 1500, unit: 'mg' },
                                       analyses: { '13C NMR': 1 } }]
    end

    it 'leaves out reactions another user created unless created_by_me is false' do
      share(foreign_collection)
      foreign = create(:reaction, creator: other_user, collections: [foreign_collection])

      expect(summary[:reactions].pluck(:id)).not_to include(foreign.id)
      expect(summary('created_by_me' => false)[:reactions].pluck(:id)).to include(foreign.id)
    end

    it 'skips collections shared with a restricted detail level and reports them' do
      share(foreign_collection, reaction: 5)
      create(:reaction, creator: other_user, collections: [foreign_collection])

      data = summary('created_by_me' => false)

      expect(data[:reactions].pluck(:id)).to eq [recent.id]
      expect(data[:skipped_restricted_collections]).to eq [foreign_collection.id]
    end

    it 'limits the digest to collection_id' do
      elsewhere = create(:collection, user: user)
      create(:reaction, creator: user, collections: [elsewhere])

      expect(summary('collection_id' => own_collection.id)[:reactions].pluck(:id)).to eq [recent.id]
    end

    it 'cuts long lists and gives the full count' do
      stub_const("#{Mcp::Tools::Analysis::WorkDigest}::LIST_CAP", 1) # interpolation autoloads the class first
      create(:reaction, creator: user, collections: [own_collection])

      data = summary

      expect(data[:reactions].size).to eq 1
      expect(data[:truncated]).to include(reactions: 2)
    end
  end

  describe 'open items' do
    let(:bare_product) { sample_for('CCO', name: 'ethanol', container: no_analysis) }
    let!(:planned) do
      reaction_with(status: 'Planned', materials: { starting_material: [[sample_for('C', name: 'methane'), 1.0]] })
    end
    let!(:unlabelled) do
      reaction_with(status: '', materials: { starting_material: [[sample_for('CC', name: 'ethane'), 1.0]],
                                             product: [[bare_product, nil]] })
    end

    it 'lists reactions without status and those still planned or running' do
      items = summary[:open_items]

      expect(items[:reactions_without_status].pluck(:id)).to eq [unlabelled.id]
      expect(items[:reactions_planned_or_running]).to eq [{ id: planned.id, short_label: planned.short_label,
                                                            status: 'Planned' }]
    end

    it 'lists products without analysis or yield, but not those of planned reactions' do
      items = summary[:open_items]

      expect(items[:products_without_analysis]).to eq [{ sample_id: bare_product.id,
                                                         short_label: bare_product.short_label,
                                                         reaction_id: unlabelled.id }]
      expect(items[:products_without_yield].pluck(:sample_id)).to eq [bare_product.id]
    end

    it 'does not expect a yield from an interaction reaction' do
      ligand = sample_for('CCCO', name: 'propanol')
      reaction_with(reaction_type: 'interaction', materials: { starting_material: [[sample_for('CCC'), 1.0]],
                                                               product: [[ligand, nil]] })

      expect(summary[:open_items][:products_without_yield].pluck(:sample_id)).to eq [bare_product.id]
    end

    it 'lists samples without any amount' do
      empty = create(:sample, creator: user, collections: [own_collection], target_amount_value: nil)

      expect(summary[:open_items][:samples_without_amount].pluck(:id)).to eq [empty.id]
    end
  end
end
