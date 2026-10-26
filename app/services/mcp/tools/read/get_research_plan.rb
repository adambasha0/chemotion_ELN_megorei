# frozen_string_literal: true

module Mcp
  module Tools
    module Read
      class GetResearchPlan < ReadTool
        tool 'get_research_plan',
             description: <<~TEXT.squish,
               Get one research plan by id: name, short_label and its body as an ordered list of fields. Rich
               text fields are returned as plain text (headings and lists as markdown-style prefixes), tables as
               columns and rows (first 50 rows), linked samples and reactions as {type, id} to pass to
               get_sample or get_reaction, images by file name. Fails when the plan is not readable or is shared
               with a restricted detail level.
             TEXT
             input_schema: {
               properties: { id: { type: 'integer', description: 'Research plan id' } },
               required: %w[id],
             },
             read_only: true

        def call(arguments)
          plan = find_readable!(ResearchPlan, id_arg!(arguments))
          full_detail_levels!(plan)
          prune(
            Mcp::Serializers.research_plan(plan).merge(short_label: plan.short_label,
                                                       body: ResearchPlanBody.convert(plan.body)),
          )
        end
      end
    end
  end
end
