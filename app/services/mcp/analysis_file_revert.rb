# frozen_string_literal: true

module Mcp
  # Reverts the analyses, datasets and files an agent added (cf. Tools::Files), as part of ActionReverter: deleted
  # like the analyses tab deletes them on save (cf. Usecases::Containers::UpdateDatamodel), files first, so an
  # analysis or dataset is only removed once the agent's files in it are gone and nobody added anything else.
  module AnalysisFileRevert
    REVERTIBLE_CONTAINERS = %w[analysis dataset analyses].freeze

    private

    def analysis_file_record?(record)
      record.is_a?(Attachment) || record.is_a?(Container)
    end

    def revert_created_analysis_file(record)
      skipped!('Already deleted') if record.deleted_at.present?

      element = analysis_file_element(record)
      conflict!('You may not edit it') unless element && ElementPolicy.new(@user, element).update?

      ensure_only_agent_versions_since_action!(record)
      record.is_a?(Attachment) ? record.destroy! : destroy_container!(record, element)
      nil
    end

    def analysis_file_element(record)
      container = record.is_a?(Attachment) ? record.container : record
      skipped!("Reverting a created #{record.class.name} is not supported here") unless revertible?(container)

      VersionRevertPolicy.container_element(container)
    end

    def revertible?(container)
      container.is_a?(Container) && REVERTIBLE_CONTAINERS.include?(container.container_type)
    end

    # An uploaded file existed before the action linked it; only versions from the action on count.
    def ensure_only_agent_versions_since_action!(record)
      history = RecordHistory.new(record)
      first = history.first_index_of(@action.id)
      conflict!('No recorded change by this action') if first.nil?

      ensure_only_agent_versions!(history, first)
    end

    def destroy_container!(container, element)
      conflict!('It holds files added after the agent') if container.attachments.exists?
      conflict!('It holds datasets added after the agent') if container.children.exists?

      container.destroy!
      element.update_tag!(analyses_tag: true) if element.is_a?(Sample)
    end

    def conflict!(message)
      raise ActionReverter::Conflict, message
    end

    def skipped!(message)
      raise ActionReverter::Skipped, message
    end
  end
end
