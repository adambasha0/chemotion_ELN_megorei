# frozen_string_literal: true

require 'rails_helper'

# Reverting create_analysis and attach_files through Mcp::ActionReverter (cf. Mcp::AnalysisFileRevert).
RSpec.describe Mcp::AnalysisFileRevert do
  include_context 'with mcp file tools'

  let(:session) { AgentSession.create!(user: user, client_name: 'Claude Code') }
  let(:server) { Mcp::Server.new(user: user, api_token: token, session: session) }

  def revert(action)
    Mcp::ActionReverter.new(action.reload, user).call
  end

  def create_analysis(files = [staged_upload.identifier])
    data = tool_data('create_analysis', 'id' => sample.id, 'kind' => '1H NMR', 'attachments' => files)
    [AgentAction.order(:id).last, Container.find(data[:analysis][:id])]
  end

  it 'removes the analysis, its dataset and its files', :aggregate_failures do
    tag_before = sample.reload.tag.taggable_data['analyses']
    action, analysis = create_analysis
    dataset = analysis.children.first
    attachment = dataset.attachments.first
    stored = attachment.attachment

    report = revert(action)

    expect(report.pluck('type', 'outcome')).to eq [
      %w[Attachment reverted], %w[Container reverted], %w[Container reverted]
    ]
    expect(Container.where(id: [analysis.id, dataset.id])).to be_empty
    expect(Attachment.where(id: attachment.id)).to be_empty
    expect(stored.exists?).to be false
    expect(action.reload.review_state).to eq 'reverted'
    expect(sample.reload.tag.taggable_data['analyses']).to eq tag_before
  end

  it 'records the revert in the history of the analysis' do
    action, analysis = create_analysis

    revert(action)

    meta = Container.with_deleted.with_log_data.find(analysis.id).log_data.versions.last.data['m']
    expect(meta).to include('source' => 'agent_revert', 'agent_action_id' => action.id)
  end

  it 'removes only the files attach_files added, and keeps the dataset it added them to' do
    analysis = analyses_of(sample).first
    dataset = create(:container, parent: analysis, container_type: 'dataset', name: 'raw')
    own = create(:attachment, attachable: dataset, created_by: user.id)
    tool_data('attach_files', 'analysis_id' => analysis.id, 'dataset_id' => dataset.id,
                              'attachments' => [staged_upload.identifier])

    report = revert(AgentAction.order(:id).last)

    expect(report.pluck('type', 'outcome')).to eq [%w[Attachment reverted]]
    expect(dataset.reload.attachments).to eq [own]
  end

  it 'keeps an analysis someone added a file to since, and says why', :aggregate_failures do
    action, analysis = create_analysis
    create(:attachment, attachable: analysis.children.first, created_by: user.id)

    report = revert(action)

    expect(report.last).to include('type' => 'Container', 'id' => analysis.id, 'outcome' => 'conflict')
    expect(report.find { |entry| entry['id'] == analysis.children.first.id })
      .to include('outcome' => 'conflict', 'message' => 'It holds files added after the agent')
    expect(Container.exists?(analysis.id)).to be true
    expect(action.reload.review_state).to eq 'partially_reverted'
  end

  it 'keeps an analysis a user edited since' do
    action, analysis = create_analysis
    as_request_by(user) { analysis.update!(name: 'renamed by a person') }

    report = revert(action)

    expect(report.last).to include('id' => analysis.id, 'outcome' => 'conflict',
                                   'message' => a_string_including('Changed by'))
  end

  it 'refuses a revert by someone who may no longer edit the sample' do
    action, analysis = create_analysis
    CollectionsSample.where(sample: sample).delete_all

    report = revert(action)

    expect(report.pluck('outcome').uniq).to eq ['conflict']
    expect(Container.exists?(analysis.id)).to be true
  end

  def as_request_by(person)
    Logidze.with_responsible!(person.id)
    yield
  ensure
    Logidze.clear_responsible!
  end
end
