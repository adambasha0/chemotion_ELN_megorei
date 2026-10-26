# frozen_string_literal: true

module Mcp
  module Tools
    module Write
      # Cf. Chemotion::CommentAPI 'Create a comment', whose steps #create! follows.
      class AddComment < WriteTool
        include CommentHelpers

        MODELS = { 'sample' => Sample, 'reaction' => Reaction, 'research_plan' => ResearchPlan,
                   'wellplate' => Wellplate }.freeze
        MAX_LENGTH = 5000

        tool 'add_comment',
             description: <<~TEXT.squish,
               Add a comment to a sample, reaction, research plan or wellplate the user may edit, as a comment typed
               in the ELN: it is shown under the user's name and the collection owners are notified. By default it
               is attached to the element header; section names another part of the element, e.g. analyses or
               scheme. Existing entries are not changed. Use it for review remarks, e.g. a finding of check_entries,
               and only after the user agreed to the wording.
             TEXT
             input_schema: {
               properties: {
                 element_type: { type: 'string', enum: MODELS.keys },
                 id: { type: 'integer', description: 'Id of the element to comment on' },
                 content: { type: 'string', description: "Comment text, plain text, at most #{MAX_LENGTH} characters" },
                 section: { type: 'string', default: 'header',
                            description: 'header (default) or a section of the element, e.g. properties, analyses' },
               },
               required: %w[element_type id content],
             },
             read_only: false

        def call(arguments)
          check_arguments(arguments)
          type = type_at(arguments)
          id = id_at(arguments, 'id', required: true)
          content = content_at(arguments)
          section = section_at(arguments, type)
          raise_if_invalid!

          element = find_updatable!(MODELS.fetch(type), id)
          comment = ActiveRecord::Base.transaction { create!(element, content, section) }
          changed!(comment, :created)
          result(type, element, comment)
        end

        private

        def type_at(arguments)
          type = string_at(arguments, 'element_type', required: true)
          return type if type.nil? || MODELS.key?(type)

          invalid('element_type', "must be one of: #{MODELS.keys.join(', ')}")
        end

        def content_at(arguments)
          content = string_at(arguments, 'content', required: true)
          return content if content.nil? || content.size <= MAX_LENGTH

          invalid('content', "must have at most #{MAX_LENGTH} characters")
        end

        # @return [String, nil] the section value the UI stores, e.g. reaction_header
        def section_at(arguments, type)
          name = string_at(arguments, 'section') || 'header'
          return unless type

          sections = Comment.public_send("#{type}_sections")
          value = name == 'header' ? Comment.header_sections.fetch(type) : sections[name]
          value || invalid('section', "must be header or one of: #{sections.keys.join(', ')}")
        end

        def create!(element, content, section)
          comment = Comment.create!(
            content: content, commentable: element, section: section, created_by: user.id, submitter: user.name,
          )
          notify_collection_owners(user, element)
          comment
        end

        def result(type, element, comment)
          label = element.try(:short_label)
          { id: comment.id, section: comment.section, content: comment.content,
            element: { type: type, id: element.id, short_label: label, name: element.try(:name) }.compact }
        end
      end
    end
  end
end
