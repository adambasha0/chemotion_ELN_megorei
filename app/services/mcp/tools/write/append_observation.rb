# frozen_string_literal: true

module Mcp
  module Tools
    module Write
      # Adds a time-stamped paragraph to a reaction's observation; the text itself is dictated or typed on the client.
      class AppendObservation < WriteTool
        MAX_LENGTH = 4000
        STAMP_FORMAT = '%Y-%m-%d %H:%M'
        SOURCE = 'AI agent'

        tool 'append_observation',
             description: <<~TEXT.squish,
               Append a note to the observation of a reaction the user may edit, as a new paragraph that starts with a
               time stamp and "(AI agent)", e.g. "2026-10-26 14:32 (AI agent): solution turned yellow". Existing
               observation text is never changed or removed. Use it to record what the chemist said or typed at the
               bench; pass the words as given, without adding interpretation. observed_at is when it was observed
               (ISO 8601, default now).
             TEXT
             input_schema: {
               properties: {
                 id: { type: 'integer', description: 'Reaction id' },
                 text: { type: 'string', description: "Plain text of the note, at most #{MAX_LENGTH} characters" },
                 observed_at: { type: 'string',
                                description: 'When it was observed, ISO 8601, e.g. 2026-10-26T14:32:00+01:00' },
               },
               required: %w[id text],
             },
             read_only: false

        def call(arguments)
          check_arguments(arguments)
          id = id_at(arguments, 'id', required: true)
          text = text_at(arguments)
          time = time_at(arguments)
          raise_if_invalid!

          reaction = find_updatable!(Reaction, id)
          line = "#{time.strftime(STAMP_FORMAT)} (#{SOURCE}): #{text}"
          append!(reaction, line)
          changed!(reaction, :updated)
          result(reaction, line)
        end

        private

        def text_at(arguments)
          text = string_at(arguments, 'text', required: true)
          return text if text.nil? || text.size <= MAX_LENGTH

          invalid('text', "must have at most #{MAX_LENGTH} characters")
        end

        def time_at(arguments)
          raw = string_at(arguments, 'observed_at')
          return Time.zone.now if raw.nil?

          Time.iso8601(raw)
        rescue ArgumentError
          invalid('observed_at', 'must be an ISO 8601 time, e.g. 2026-10-26T14:32:00+01:00')
        end

        # The row is locked so a note typed in the ELN at the same time is not lost.
        def append!(reaction, line)
          ActiveRecord::Base.transaction do
            reaction.lock!
            reaction.update!(observation: appended(reaction.observation, line), updated_at: Time.current)
          end
        end

        # @return [Hash] the Quill delta with +line+ as a new last paragraph
        def appended(observation, line)
          observation = {} unless observation.is_a?(Hash)
          ops = Array(observation['ops']).grep(Hash).map(&:deep_dup)
          ops = [] if blank_ops?(ops)
          ops << { 'insert' => "\n" } unless ops.empty? || ops.last['insert'].to_s.end_with?("\n")
          observation.merge('ops' => ops + [{ 'insert' => "#{line.chomp}\n" }])
        end

        def blank_ops?(ops)
          ops.all? { |op| op['insert'].is_a?(String) && op['insert'].strip.empty? }
        end

        def result(reaction, line)
          { element: { type: 'reaction', id: reaction.id, short_label: reaction.short_label,
                       name: reaction.name }.compact,
            appended: line, observation: Read::QuillText.to_text(reaction.observation['ops']) }
        end
      end
    end
  end
end
