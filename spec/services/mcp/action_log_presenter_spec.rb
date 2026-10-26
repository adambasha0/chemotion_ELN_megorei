# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::ActionLogPresenter do
  include_context 'with mcp read tools'

  let(:reaction) { create(:reaction, creator: user, collections: [own_collection]) }

  def change_entries(changes)
    described_class.new(user).change_entries(changes)
  end

  it 'labels a comment by the element it is on and links to that element' do
    comment = create(:comment, user: user, commentable: reaction, section: 'reaction_header', content: 'x')

    entry = change_entries([{ 'type' => 'Comment', 'id' => comment.id, 'action' => 'created' }]).first

    expect(entry).to include(
      type: 'Comment', label: "on reaction #{reaction.short_label}", collection_id: own_collection.id,
      target_type: 'Reaction', target_id: reaction.id
    )
  end

  it 'gives no link for a comment on an element the user cannot read' do
    foreign = create(:reaction, collections: [foreign_collection])
    comment = create(:comment, user: other_user, commentable: foreign, section: 'reaction_header', content: 'x')

    entry = change_entries([{ 'type' => 'Comment', 'id' => comment.id, 'action' => 'created' }]).first

    expect(entry[:collection_id]).to be_nil
  end

  it 'falls back to the id for a comment that no longer exists' do
    entry = change_entries([{ 'type' => 'Comment', 'id' => 0, 'action' => 'created' }]).first

    expect(entry).to include(label: 'Comment 0', collection_id: nil)
    expect(entry).not_to have_key(:target_type)
  end

  describe 'analyses and files' do
    let(:sample) { create(:sample, creator: user, collections: [own_collection]) }
    let(:analysis) { sample.reload.container.analyses.first.tap { |container| container.update!(name: 'HNMR') } }
    let(:dataset) { create(:container, parent: analysis, container_type: 'dataset', name: 'run 1') }
    let(:attachment) { create(:attachment, attachable: dataset, filename: 'spectrum.jdx', created_by: user.id) }

    def entry_for(record, action: 'created')
      change_entries([{ 'type' => record.class.name, 'id' => record.id, 'action' => action }]).first
    end

    it 'labels an analysis by its name and the element it is on, and links to that element' do
      expect(entry_for(analysis)).to include(
        type: 'Container', label: "HNMR on sample #{sample.short_label}",
        collection_id: own_collection.id, target_type: 'Sample', target_id: sample.id
      )
    end

    it 'labels a dataset as a dataset of the element' do
      expect(entry_for(dataset)).to include(
        label: "dataset run 1 on sample #{sample.short_label}", target_type: 'Sample', target_id: sample.id,
      )
    end

    it 'labels a file by its name and the element of its dataset' do
      expect(entry_for(attachment)).to include(
        type: 'Attachment', label: "spectrum.jdx on sample #{sample.short_label}",
        collection_id: own_collection.id, target_type: 'Sample', target_id: sample.id
      )
    end

    it 'still labels and links a deleted analysis, dataset and file' do
      attachment
      attachment.destroy
      dataset.destroy
      analysis.destroy

      entries = [analysis, dataset, attachment].map { |record| entry_for(record, action: 'updated') }

      expect(entries.pluck(:target_id)).to eq [sample.id] * 3
      expect(entries.pluck(:collection_id)).to eq [own_collection.id] * 3
    end

    it 'labels the analysis of a reaction by the reaction' do
      reaction = create(:reaction, creator: user, collections: [own_collection])
      root = Container.create_root_container(containable: reaction)
      reaction_analysis = root.children.first.children.create!(container_type: 'analysis', name: 'IR')

      expect(entry_for(reaction_analysis)).to include(
        label: "IR on reaction #{reaction.short_label}", target_type: 'Reaction', target_id: reaction.id,
      )
    end

    it 'gives no link for an analysis or file on an element the user cannot read' do
      foreign = create(:sample, creator: other_user, collections: [foreign_collection])
      foreign_analysis = foreign.reload.container.analyses.first
      foreign_file = create(:attachment, attachable: create(:container, parent: foreign_analysis,
                                                                        container_type: 'dataset'))

      entries = [foreign_analysis, foreign_file].map { |record| entry_for(record) }

      expect(entries.pluck(:collection_id)).to eq [nil, nil]
    end

    it 'labels a file that sits directly on an element' do
      plan = create(:research_plan, creator: user, collections: [own_collection])
      file = create(:attachment, :attached_to_research_plan, attachable: plan, filename: 'notes.pdf')

      expect(entry_for(file)).to include(label: "notes.pdf on research plan #{plan.short_label.presence || plan.name}",
                                         target_type: 'ResearchPlan', target_id: plan.id)
    end

    it 'falls back to the id for records that no longer exist' do
      entries = change_entries([{ 'type' => 'Container', 'id' => 0, 'action' => 'created' },
                                { 'type' => 'Attachment', 'id' => 0, 'action' => 'created' }])

      expect(entries.pluck(:label)).to eq ['Container 0', 'Attachment 0']
      expect(entries.pluck(:collection_id)).to eq [nil, nil]
    end
  end
end
