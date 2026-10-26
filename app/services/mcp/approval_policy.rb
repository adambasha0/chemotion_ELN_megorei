# frozen_string_literal: true

module Mcp
  # Per write tool approval of an agent token, set in agent_permissions['approval']['tools']: auto runs a call
  # directly, ask turns it into a proposal, off hides and refuses the tool. Cf. Permissions#approval_for.
  module ApprovalPolicy
    CHOICES = %w[auto ask off].freeze
    # What the token settings suggest when a user switches to per-tool approval; other write tools suggest ask.
    RECOMMENDED = {
      'create_collection' => 'auto',
      'create_samples' => 'auto',
      'create_reaction' => 'auto',
      'create_research_plan' => 'auto',
      'scale_reaction' => 'auto',
      'update_sample' => 'ask',
      'update_reaction' => 'ask',
      'create_variation_screen' => 'ask',
      'add_elements_to_collection' => 'ask',
      'add_comment' => 'auto',
      'request_upload' => 'auto',
      'create_analysis' => 'auto',
      'import_samples' => 'ask',
      'append_observation' => 'ask',
    }.freeze
    SUMMARY_LENGTH = 160

    def self.write_tools
      Tools.all.reject { |tool| tool.annotations[:readOnlyHint] }
    end

    def self.write_tool_names
      write_tools.map(&:tool_name)
    end

    def self.recommended(tool_name)
      RECOMMENDED.fetch(tool_name, 'ask')
    end

    # @return [Array<Hash>] the write tools as the token settings list them
    def self.catalog
      write_tools.map do |tool|
        { name: tool.tool_name, title: tool.title, description: summary(tool.description),
          recommended: recommended(tool.tool_name) }
      end
    end

    # The first sentence of a tool description.
    def self.summary(description)
      description.to_s.split(/(?<=\.)\s/, 2).first.to_s.truncate(SUMMARY_LENGTH)
    end

    # Sets +tool_name+ to auto on +api_token+, re-read under a row lock so a concurrent edit is not lost.
    def self.allow_always!(api_token, tool_name)
      api_token.with_lock do
        updated = api_token.agent_permissions.deep_dup
        approval = updated['approval'].is_a?(Hash) ? updated['approval'] : {}
        tools = approval['tools'].is_a?(Hash) ? approval['tools'] : {}
        updated['approval'] = approval.merge('tools' => tools.merge(tool_name => 'auto'))
        api_token.update!(agent_permissions: updated)
      end
    end
  end
end
