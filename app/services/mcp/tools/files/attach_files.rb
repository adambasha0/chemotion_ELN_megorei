# frozen_string_literal: true

module Mcp
  module Tools
    module Files
      # Adds files to an existing analysis, in a new dataset or one it already has, as the dataset modal does on save.
      class AttachFiles < FileTool
        tool 'attach_files',
             description: <<~TEXT.squish,
               Add files to an existing analysis of a sample, reaction or research plan (analysis ids come from
               get_analyses or create_analysis). The files go into a new dataset, or into an existing dataset given by
               dataset_id, or by dataset_name when the analysis has a dataset of that name (else a new dataset gets
               that name). Files: for each file call request_upload, upload the bytes to the returned upload_url with
               HTTP (curl), then pass the upload_ids in attachments; if you cannot make HTTP requests, pass small
               text files (CSV, JCAMP-DX, at most 256 KB each) in inline_files. Raw data such as JCAMP-DX is
               processed by the ELN as if a user had added it. All or nothing.
             TEXT
             input_schema: {
               properties: {
                 analysis_id: { type: 'integer', description: 'Id of the analysis (not of a dataset)' },
                 dataset_id: { type: 'integer', description: 'Existing dataset of the analysis to add the files to' },
                 dataset_name: { type: 'string', description: 'Existing dataset name to add to, or the new name' },
               }.merge(FILE_FIELDS),
               required: %w[analysis_id],
             },
             read_only: false

        def call(arguments)
          check_arguments(arguments)
          analysis_id = id_at(arguments, 'analysis_id', required: true)
          dataset_id = id_at(arguments, 'dataset_id')
          dataset_name = string_at(arguments, 'dataset_name')
          invalid('dataset_name', 'give dataset_id or dataset_name, not both') if dataset_id && dataset_name
          files = parse_files(arguments, required: true)
          raise_if_invalid!

          analysis, element = find_analysis!(analysis_id)
          with_attachments(files) do |attachments|
            ActiveRecord::Base.transaction { attach!(analysis, element, dataset_id, dataset_name, attachments) }
          end
        end

        private

        # Same message for a missing and an inaccessible analysis, so ids cannot be probed.
        def find_analysis!(id)
          analysis = Container.find_by(id: id, container_type: 'analysis')
          element = analysis && VersionRevertPolicy.container_element(analysis)
          raise ToolError unless ELEMENT_MODELS.value?(element.class)

          [analysis, updatable!(element)]
        rescue ToolError
          raise ToolError, "Analysis #{id} not found or not writable"
        end

        def attach!(analysis, element, dataset_id, dataset_name, attachments)
          dataset, created = dataset_for!(analysis, dataset_id, dataset_name)
          files = attach_to_dataset!(dataset, element, attachments)
          {
            element: element_entry(element), analysis: { id: analysis.id, name: analysis.name },
            dataset: { id: dataset.id, name: dataset.name, created: created,
                       attachments: files.map { |file| attachment_entry(file) } }
          }
        end

        # @return [Array(Container, Boolean)] the dataset and whether it is new
        def dataset_for!(analysis, dataset_id, dataset_name)
          datasets = analysis.children.where(container_type: 'dataset')
          if dataset_id
            dataset = datasets.find_by(id: dataset_id)
            raise ToolError, "Dataset #{dataset_id} is not a dataset of analysis #{analysis.id}" unless dataset

            return [dataset, false]
          end

          existing = dataset_name && datasets.order(:id).find_by(name: dataset_name)
          existing ? [existing, false] : [new_dataset!(analysis, dataset_name || analysis.name), true]
        end
      end
    end
  end
end
