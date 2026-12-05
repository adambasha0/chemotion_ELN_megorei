# frozen_string_literal: true

require 'schmooze'

module Chemotion
  # MetaSchmooze is autoloaded via the superclass reference (Zeitwerk).
  class QuillToPlainText < MetaSchmooze
    extend QuillUtils

    # Larger deltas (mostly inline images) are converted in Ruby, without a node process.
    MAX_INPUT_SIZE = 1.megabyte

    class << self
      private

      def convert_input(input)
        if input.bytesize > MAX_INPUT_SIZE
          Rails.logger.info("QuillToPlainText: #{input.bytesize} byte delta (> #{MAX_INPUT_SIZE}) converted in Ruby")
          return convert_in_ruby(input)
        end

        super
      rescue MetaSchmooze::TimeoutError => e
        Rails.logger.warn("QuillToPlainText: #{e.message}; converted in Ruby instead")
        convert_in_ruby(input)
      end

      # Same text as quill-delta-to-plaintext: the string inserts joined, each embed (image, formula...)
      # as a space. Ops without an insert, which the node package refuses, are left out.
      def convert_in_ruby(input)
        JSON.parse(input).sum('') do |operation|
          insert = operation.is_a?(Hash) ? operation['insert'] : nil
          next '' if insert.nil?

          insert.is_a?(String) ? insert : ' '
        end
      end
    end

    def initialize(schmooze_methods: {}, schmooze_dependencies: {}, root: Rails.root.to_s, env: {}, var: {})
      super
      @root = root
      @env = env
      @schmooze_dependencies = schmooze_dependencies.merge(delta: 'quill-delta-to-plaintext', fs: 'fs')
      @schmooze_methods = schmooze_methods.merge(
        convert: lambda { |delta_ops = '[]'|
          "function(){   return delta(#{delta_ops}); } "
        },
        convert_from_file: lambda { |file_path|
          <<~FUNCTION
            function(){
              return delta(JSON.parse(fs.readFileSync('#{file_path}', 'utf8')));
            }
          FUNCTION
        },
      )
      compose_schmooze_class
      compose_schmooze_methods(var)
    end
  end
end
