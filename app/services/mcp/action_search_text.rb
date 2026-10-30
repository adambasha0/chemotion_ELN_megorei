# frozen_string_literal: true

module Mcp
  # The text an agent action is found by (agent_actions.searchable_text). Read calls keep tool, arguments and error
  # only, as their stored results are truncated previews. File data, URLs and token-like strings are left out.
  module ActionSearchText
    MAX_LENGTH = 2000
    # Arguments that carry file data rather than text, e.g. inline_files[].content_text.
    FILE_KEYS = %w[content_text molfile].freeze
    # Tools whose results hold credentials, e.g. the signed upload URL of request_upload.
    UNSEARCHED_RESULTS = %w[request_upload].freeze
    DATA_URL = %r{\bdata:[\w.+-]+/[\w.+-]+[^\s,]*,\S*}i.freeze
    URL = %r{\b[a-z][a-z0-9+.-]*://\S*}i.freeze
    API_TOKEN = /chemtoken_\S*/.freeze
    TOKEN_LIKE = %r{[A-Za-z0-9+/=_-]{40,}}.freeze

    module_function

    # @param action [#tool_name, #write, #arguments, #result_summary, #proposal_preview, #error, #rejection_reason]
    # @param client_name [String, nil] the name the agent's session reported
    # @return [String] folded text, at most MAX_LENGTH characters
    def build(action, client_name)
      text = fields(action, client_name).map(&:last).join(' ')
      Tools::Read::TextFold.fold(text).first(MAX_LENGTH)
    end

    # @return [Array<Array(String, String)>] field name and its cleaned, unfolded text, in search order
    def fields(action, client_name)
      fields = [['tool', action.tool_name], ['client', client_name], ['arguments', strings(action.arguments)]]
      if action.write && UNSEARCHED_RESULTS.exclude?(action.tool_name)
        fields << ['result', strings(action.result_summary)] << ['preview', strings(action.proposal_preview)]
      end
      fields << ['error', action.error] << ['rejection_reason', action.rejection_reason]
      fields.filter_map do |name, value|
        text = clean(value.to_s).first(MAX_LENGTH)
        [name, text] unless text.empty?
      end
    end

    # String values of a JSON value, depth first and without the file data keys.
    def strings(value)
      case value
      when Hash then strings(value.reject { |key, _| FILE_KEYS.include?(key.to_s) }.values)
      when Array then value.map { |item| strings(item) }.join(' ')
      when String then value
      else ''
      end
    end

    def clean(text)
      text = text.gsub(DATA_URL, ' ').gsub(URL, ' ').gsub(API_TOKEN, ' ')
      text.gsub(TOKEN_LIKE) { |run| token_like?(run) ? ' ' : run }.squish
    end

    # Encoded data and secrets mix cases and digits; long chemical names and labels rarely do.
    def token_like?(run)
      run.match?(/\d/) && run.match?(/[a-z]/) && run.match?(/[A-Z]/)
    end
  end
end
