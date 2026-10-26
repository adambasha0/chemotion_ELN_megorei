# frozen_string_literal: true

require 'rails_helper'

# The file tools under a token in propose mode: a rolled-back preview first, the real run on approval.
RSpec.describe 'MCP file tools in propose mode' do # rubocop:disable RSpec/DescribeClass
  include_context 'with mcp file tools'

  let(:token) do
    user.api_tokens.create!(name: 'agent', agent_permissions: { access: 'write', collections: { mode: 'all' },
                                                                write_mode: 'propose' })
  end
  let(:spectrum) { staged_upload('spectra_file.jdx') }
  let(:spectra_runs) { [] }

  def approve(action)
    Mcp::ProposalApprover.new(action.reload, user).call
  end

  def propose_analysis
    call_tool('create_analysis', 'id' => sample.id, 'kind' => '1H NMR', 'attachments' => [spectrum.identifier],
                                 'inline_files' => [{ 'filename' => 'peaks.txt', 'content_text' => "7.26 s\n" }])
    AgentAction.order(:id).last
  end

  before do
    sample
    spectrum
    allow_any_instance_of(Attachment).to receive(:generate_spectrum) { spectra_runs << :run } # rubocop:disable RSpec/AnyInstance
  end

  it 'previews create_analysis without writing, processing or deleting the upload', :aggregate_failures do
    expect { propose_analysis }
      .to not_change(Container, :count).and(not_change(Attachment, :count)).and(not_change(Delayed::Job, :count))

    action = AgentAction.order(:id).last
    expect(action).to have_attributes(status: 'pending', record_changes: [])
    expect(action.proposal_preview['changes'].pluck('type'))
      .to eq %w[Container Container Attachment Attachment]
    expect(spectrum.reload).to have_attributes(attachable_id: nil, aasm_state: 'queueing')
    expect(spectrum.attachment.exists?).to be true
    expect(spectra_runs).to be_empty
  end

  it 'creates the analysis with the same upload once approved, and the action can be reverted', :aggregate_failures do
    action = propose_analysis

    expect(approve(action)).to be true

    expect(action.reload).to have_attributes(status: 'succeeded', review_state: 'accepted')
    expect(spectra_runs.size).to eq 1
    expect(spectrum.reload.attachable).to have_attributes(container_type: 'dataset')
    expect(spectrum.container.attachments.map(&:filename)).to contain_exactly('spectra_file.jdx', 'peaks.txt')
    expect(Mcp::ActionReverter.new(action, user).call.pluck('outcome').uniq).to eq ['reverted']
  end

  it 'gives no upload URL in the preview of request_upload, but after approval' do
    result = call_tool('request_upload', 'filename' => 'a.csv')
    action = AgentAction.order(:id).last

    expect(result[:structuredContent]).to include(status: 'pending_approval')
    expect(JSON.generate(result)).not_to include('/api/v1/mcp/uploads/')

    approve(action)

    expect(action.reload.result_summary['upload_url']).to include('/api/v1/mcp/uploads/')
  end

  it 'keeps a staged upload for longer than a proposal lives' do
    expect(Mcp::Tools::Files::StagedUpload::LIFETIME).to be > AgentAction::PROPOSAL_LIFETIME
  end
end
