# frozen_string_literal: true

require 'rails_helper'

RSpec.describe McpStagedUploadCleanupJob do
  include_context 'with mcp file tools'

  it 'deletes uploads no tool linked within 8 days, with their files', :aggregate_failures do
    old = staged_upload
    old.update_columns(created_at: 9.days.ago) # rubocop:disable Rails/SkipsModelValidations
    stored = old.attachment
    recent = staged_upload
    linked = staged_upload
    linked.update!(attachable: analyses_of(sample).first)
    linked.update_columns(created_at: 9.days.ago) # rubocop:disable Rails/SkipsModelValidations
    inbox = create(:attachment, attachable: nil, attachable_type: 'Container', created_by: user.id,
                                created_for: user.id, created_at: 9.days.ago)

    expect(described_class.perform_now).to eq 1

    expect(Attachment.with_deleted.where(id: old.id)).to be_empty
    expect(stored.exists?).to be false
    expect(Attachment.where(id: [recent.id, linked.id, inbox.id]).count).to eq 3
  end
end
