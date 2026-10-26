# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Mcp::Tools::Files::AttachFiles do
  include_context 'with mcp file tools'

  let(:analysis) { analyses_of(sample).first }

  def attach(arguments)
    tool_data('attach_files', { 'analysis_id' => analysis.id }.merge(arguments))
  end

  def datasets
    analysis.reload.children.where(container_type: 'dataset')
  end

  it 'adds the files to a new dataset named after the analysis', :aggregate_failures do
    data = attach('attachments' => [staged_upload.identifier])

    dataset = datasets.find(data[:dataset][:id])
    expect(dataset).to have_attributes(name: analysis.name)
    expect(dataset.attachments.map(&:filename)).to eq ['upload.csv']
    expect(data[:dataset]).to include(created: true)
    expect(AgentAction.last.record_changes.pluck('type', 'action'))
      .to eq [%w[Container created], %w[Attachment created]]
  end

  it 'adds to an existing dataset by name or id without reporting the dataset' do
    existing = create(:container, parent: analysis, container_type: 'dataset', name: 'raw data')

    attach('dataset_name' => 'raw data', 'attachments' => [staged_upload.identifier])
    attach('dataset_id' => existing.id, 'inline_files' => [{ 'filename' => 'b.csv', 'content_text' => "x,y\n" }])

    expect(existing.reload.attachments.map(&:filename)).to contain_exactly('upload.csv', 'b.csv')
    expect(AgentAction.last.record_changes.pluck('type')).to eq ['Attachment']
  end

  it 'creates a dataset with a name that does not exist yet' do
    data = attach('dataset_name' => 'second run', 'attachments' => [staged_upload.identifier])

    expect(data[:dataset]).to include(name: 'second run', created: true)
  end

  it 'refuses a dataset of another analysis' do
    other = create(:container, container_type: 'dataset')

    expect(tool_error('attach_files', 'analysis_id' => analysis.id, 'dataset_id' => other.id,
                                      'attachments' => [staged_upload.identifier]))
      .to include("is not a dataset of analysis #{analysis.id}")
  end

  it 'requires at least one file' do
    expect(tool_error('attach_files', 'analysis_id' => analysis.id)).to include('give at least one upload_id')
  end

  it "refuses an analysis of another user's sample, as if it did not exist" do
    foreign = create(:sample, creator: other_user, collections: [create(:collection, user: other_user)])
    foreign_analysis = analyses_of(foreign).first

    expect(tool_error('attach_files', 'analysis_id' => foreign_analysis.id,
                                      'attachments' => [staged_upload.identifier]))
      .to eq "Analysis #{foreign_analysis.id} not found or not writable"
    expect(tool_error('attach_files', 'analysis_id' => 0, 'attachments' => [staged_upload.identifier]))
      .to include('analysis_id: must be a positive integer id')
  end

  it 'refuses a container that is not an analysis' do
    expect(tool_error('attach_files', 'analysis_id' => analysis.parent.id,
                                      'attachments' => [staged_upload.identifier]))
      .to include('not found or not writable')
  end
end
