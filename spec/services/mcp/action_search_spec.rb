# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::ActionSearch do
  let(:user) { create(:person) }

  def action(**attributes)
    AgentAction.create!({ user: user, tool_name: 'update_sample', write: true, status: 'succeeded' }.merge(attributes))
  end

  def found(**filters)
    described_class.new(AgentAction.for_user(user), filters).relation.order(:id).to_a
  end

  describe 'text' do
    let!(:aspirin) { action(arguments: { 'name' => 'Acetylsalicylic acid (Aspirin)' }) }
    let!(:flask) { action(arguments: { 'name' => 'Flask B' }, error: 'Sample not found') }

    it 'requires every word, folded, anywhere in the text' do
      expect([found(q: 'ASPIRIN acetyl'), found(q: 'aspirin flask')]).to eq [[aspirin], []]
    end

    it 'folds accents of the query' do
      expect(found(q: 'Aspírin')).to eq [aspirin]
    end

    it 'finds errors and tool names' do
      expect([found(q: 'not found'), found(q: 'update_sample').size]).to eq [[flask], 2]
    end

    it 'takes LIKE wildcards literally' do
      expect(found(q: 'a%d')).to eq []
    end

    it 'ignores one-letter words' do
      expect(found(q: 'b').size).to eq 2
    end
  end

  describe 'columns' do
    it 'narrows by tool, status and writes' do
      kept = action(tool_name: 'create_samples', status: 'failed')
      action(tool_name: 'create_samples')
      action(status: 'failed')
      action(tool_name: 'create_samples', status: 'failed', write: false)
      expect(found(tool_name: 'create_samples', status: 'failed', write_only: true)).to eq [kept]
    end

    it 'takes a list of values' do
      kept = [action(tool_name: 'get_sample'), action(tool_name: 'get_reaction')]
      action
      expect(found(tool_name: %w[get_sample get_reaction])).to eq kept
    end
  end

  describe 'dates' do
    let!(:old) { action(created_at: Time.zone.parse('2026-03-01 12:00')) }
    let!(:day) { action(created_at: Time.zone.parse('2026-03-02 23:30')) }
    let!(:late) { action(created_at: Time.zone.parse('2026-03-03 00:30')) }

    it 'covers the whole of a date-only to' do
      expect(found(from: '2026-03-02', to: '2026-03-02')).to eq [day]
    end

    it 'takes times' do
      expect(found(from: '2026-03-02T23:45:00')).to eq [late]
    end

    it 'bounds the ids by the actions outside the range' do
      sql = described_class.new(AgentAction.for_user(user), from: '2026-03-02', to: '2026-03-02').relation.to_sql
      expect(sql).to include(%("agent_actions"."id" >= #{old.id + 1}), %("agent_actions"."id" < #{late.id}))
    end

    it 'rejects a malformed date' do
      expect { found(from: 'yesterday') }.to raise_error(described_class::InvalidFilter, /from must be/)
    end
  end

  it 'keeps an action saved out of id order within the slack' do
    action(created_at: Time.zone.parse('2026-03-02 00:00:30'))
    inside = action(created_at: Time.zone.parse('2026-03-01 23:59:50'))
    expect(found(to: '2026-03-01')).to eq [inside]
  end

  describe 'element' do
    let(:collection) { create(:collection, user: user) }
    let(:sample) { create(:sample, creator: user, collections: [collection]) }
    let(:analysis) do
      create(:analysis_container, parent: sample.container.children.find_by(container_type: 'analyses'))
    end
    let(:other) { create(:sample, creator: user, collections: [collection]) }

    def changed(type, id)
      action(record_changes: [{ 'type' => type, 'id' => id, 'action' => 'created' }])
    end

    it 'finds the actions on the element, its analyses, files and comments' do
      dataset = create(:container, container_type: 'dataset', parent: analysis)
      attachment = create(:attachment, attachable: dataset)
      comment = create(:comment, user: user, commentable: sample, section: 'sample_properties', content: 'ok')
      expected = [changed('Sample', sample.id), changed('Container', analysis.id),
                  changed('Attachment', attachment.id), changed('Comment', comment.id)]
      changed('Sample', other.id)
      expect(found(element_type: 'sample', element_id: sample.id)).to eq expected
    end

    it 'finds the analyses below a root container that has no container_type' do
      kept = changed('Container', analysis.id)
      sample.container.update_columns(container_type: nil) # rubocop:disable Rails/SkipsModelValidations
      expect(found(element_type: 'sample', element_id: sample.id)).to eq [kept]
    end

    it 'still finds the action of a deleted analysis' do
      kept = changed('Container', analysis.id)
      analysis.destroy
      expect(found(element_type: 'sample', element_id: sample.id)).to eq [kept]
    end

    it 'rejects an unknown element type' do
      expect { found(element_type: 'vessel', element_id: 1) }
        .to raise_error(described_class::InvalidFilter, /element_type must be one of/)
    end
  end

  describe '#match' do
    let(:record) { action(arguments: { 'name' => 'Flask B' }, error: 'Benzaldehyde not found') }

    it 'marks the whole query in the first field that holds it' do
      expect(described_class.new(AgentAction.all, q: 'not found').match(record))
        .to eq(field: 'error', snippet: 'Benzaldehyde [[not found]]')
    end

    it 'falls back to the first word that occurs' do
      expect(described_class.new(AgentAction.all, q: 'flask benzaldehyde').match(record))
        .to eq(field: 'arguments', snippet: '[[Flask]] B')
    end
  end
end
