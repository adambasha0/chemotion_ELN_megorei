# frozen_string_literal: true

module Mcp
  module Prompts
    # Progress report from the ELN for oneself, a supervisor or a group meeting.
    class WeeklyReport < Prompt
      prompt 'weekly_report',
             description: 'Research progress report from your ELN work in a period (default: last 7 days).',
             arguments: [
               { name: 'since', description: 'Start date, e.g. 2026-10-19 (default: 7 days ago)', required: false },
               { name: 'collection_id', description: 'Limit to one collection (default: all)', required: false },
               { name: 'audience', description: 'me, supervisor or group meeting (default: supervisor)',
                 required: false },
             ]

      private

      def text(arguments)
        <<~TEXT
          Prepare a research progress report from my Chemotion ELN.
          Scope: #{scope_line(arguments)}. Period: #{arguments['since'].presence || 'the last 7 days'} until today.
          Audience: #{arguments['audience'].presence || 'supervisor'}.

          1. Call summarize_work for this scope and period.
          2. For the up to 5 most important reactions (finished ones with products, and notable failures) call
             get_reaction, and get_analyses for their key products.
          3. Write the report with these sections:
             - Overview: 2-3 sentences with the numbers.
             - Experiments: a table of short label, reaction, key conditions, yield, status.
             - Key results and observations.
             - Problems and open items: unfinished reactions, products without analyses or yield.
             - Suggested next steps: each tied to specific reactions by short label, marked as suggestions.
          Adapt the tone: supervisor = concise and results first; group meeting = slide-style bullets; me = notes.

          Rules: use only numbers and facts from tool results and never invent yields or data; say when data is
          missing; cite every element by its short label, linked with the url from the tool result. Do not write anything to the ELN.
        TEXT
      end
    end
  end
end
