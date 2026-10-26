# frozen_string_literal: true

module Mcp
  # Runs one tools/call and records it as an AgentAction. The action row exists before the tool runs, so every
  # database change the tool makes carries the action's id in its Logidze meta. In propose mode a write tool only
  # runs as a rolled-back preview and the action waits for the user's approval (cf. ProposalApprover).
  class ToolCall
    SUMMARY_BYTES = 4096
    # Read-only calls are the bulk of the log and their results can be fetched again, so they keep less.
    READ_SUMMARY_BYTES = 1024
    PROPOSAL_MESSAGE = 'Nothing was written yet: the user has to approve this action in the ELN. Ids in the ' \
                       'preview are not real. Call get_action_status with the action_id for the outcome.'

    # @param tool [Class<Mcp::Tool>]
    # @param session [AgentSession, nil]
    # @param api_token [ApiToken, nil]
    def initialize(tool, user:, permissions:, session: nil, api_token: nil)
      @tool = tool
      @user = user
      @permissions = permissions
      @session = session
      @api_token = api_token
    end

    # @param arguments [Hash{String => Object}]
    # @return [Hash] an MCP CallToolResult
    def perform(arguments)
      action = start(arguments)
      return propose(action, arguments) if action.write? && @permissions.proposes?(@tool)

      execute(action, arguments)
    end

    # Runs the call for real and records the outcome in +action+: a new call, or a proposal the user approved.
    # @param approved_by [User, nil] the approving user, recorded in the Logidze meta
    def execute(action, arguments, approved_by: nil)
      @approved_by = approved_by
      started = clock
      instance = @tool.new(user: @user, permissions: @permissions)
      result, error = run(instance, action, arguments)
      finish(action, instance.changes, result, error, clock - started)
      error ? tool_error(error) : tool_result(result)
    end

    private

    def clock
      (Process.clock_gettime(Process::CLOCK_MONOTONIC) * 1000).round
    end

    def propose(action, arguments)
      started = clock
      result, error, changes = preview(@tool.new(user: @user, permissions: @permissions), action, arguments)
      return failed_preview(action, error, clock - started) if error

      preview = { 'result' => summary(result), 'changes' => changes }
      action.update!(status: 'pending', review_state: 'unreviewed', proposal_preview: preview,
                     expires_at: AgentAction::PROPOSAL_LIFETIME.from_now, duration_ms: clock - started)
      tool_result({ status: 'pending_approval', action_id: action.id, preview: preview, review_url: review_url(action),
                    message: PROPOSAL_MESSAGE })
    end

    # A preview that fails is recorded as an ordinary failed call; nothing waits for approval.
    def failed_preview(action, error, duration_ms)
      finish(action, [], nil, error, duration_ms)
      tool_error(error)
    end

    # Runs the tool in a transaction that is always rolled back; labels are read while its records still exist.
    def preview(instance, action, arguments)
      outcome = nil
      instance.previewing = true
      ActiveRecord::Base.transaction(requires_new: true) do
        result, error = run(instance, action, arguments)
        changes = error ? [] : ActionLogPresenter.new(@user).change_entries(merge_changes(instance.changes))
        outcome = [result, error, changes.as_json]
        raise ActiveRecord::Rollback
      end
      forget_rolled_back_state
      outcome
    end

    # Drops in-memory state the preview changed, e.g. the user's short label counters.
    def forget_rolled_back_state
      @user.reload
      @api_token&.reload
    end

    def review_url(action)
      "#{Rails.application.config.root_url.to_s.chomp('/')}/mydb?agent_action=#{action.id}"
    end

    def start(arguments)
      AgentAction.create!(
        user: @user,
        agent_session: @session,
        api_token: @api_token,
        tool_name: @tool.tool_name,
        write: !@tool.annotations[:readOnlyHint],
        arguments: arguments,
        status: 'running',
        review_state: 'unreviewed',
      )
    end

    # @return [Array(Object, String)] the tool's result and nil, or nil and an error message
    def run(instance, action, arguments)
      return [nil, "This agent token does not allow the tool #{@tool.tool_name}"] unless allowed?

      [with_action_meta(action) { instance.call(arguments) }, nil]
    rescue ToolError => e
      [nil, e.message]
    rescue ActiveRecord::RecordNotFound => e
      [nil, "Not found: #{e.model || 'record'} #{e.id}".strip]
    rescue ActiveRecord::RecordInvalid => e
      [nil, "Invalid: #{e.record.errors.full_messages.join('; ')}"]
    rescue StandardError => e
      Rails.logger.error("[MCP] #{@tool.tool_name} failed: #{e.class}: #{e.message}")
      Rails.logger.error(e.backtrace&.first(5)&.join("\n"))
      [nil, "#{e.class}: #{e.message}"]
    end

    def allowed?
      @permissions.tool_allowed?(@tool)
    end

    def with_action_meta(action)
      Logidze.with_responsible!(@user.id, action_meta(action))
      yield
    ensure
      Logidze.clear_responsible!
    end

    def action_meta(action)
      {
        'source' => 'mcp',
        'agent_action_id' => action.id,
        'agent_session_id' => @session&.id,
        'client' => @session&.client_name,
        'approved_by' => @approved_by&.id,
      }.compact
    end

    # A write that changed nothing has nothing to review, and an approved one the user has already reviewed.
    def finish(action, changes, result, error, duration_ms)
      record_changes = merge_changes(changes)
      reviewed = !action.write? || record_changes.empty? || (@approved_by && !error)
      action.update!(
        status: error ? 'failed' : 'succeeded',
        error: error,
        result_summary: error ? nil : summary(result, summary_limit(action)),
        record_changes: record_changes,
        review_state: reviewed ? 'accepted' : 'unreviewed',
        duration_ms: duration_ms,
      )
    end

    # One entry per record (per record and collection for added_to_collection), in first-touched order; a record
    # created and then updated counts as created.
    def merge_changes(changes)
      changes.each_with_object({}) do |change, merged|
        entry = change.transform_keys(&:to_s).merge('action' => change[:action].to_s)
        key = entry.values_at('type', 'id')
        key += entry.values_at('action', 'collection_id') if entry['action'] == 'added_to_collection'
        entry['action'] = 'created' if merged.dig(key, 'action') == 'created'
        merged[key] = entry
      end.values
    end

    # A ToolOutput is summarised by its structured data, never by its binary content blocks.
    def summary_limit(action)
      action.write? ? SUMMARY_BYTES : READ_SUMMARY_BYTES
    end

    def summary(result, limit = SUMMARY_BYTES)
      result = result.structured if result.is_a?(ToolOutput)
      json = JSON.generate(result)
      return result if json.bytesize <= limit

      { 'truncated' => true, 'bytes' => json.bytesize, 'preview' => json.byteslice(0, limit).scrub('') }
    end

    def tool_result(result)
      return result.to_result if result.is_a?(ToolOutput)

      DeepLinks.new(@user, @permissions).decorate(result)
      response = { content: [{ type: 'text', text: JSON.generate(result) }], isError: false }
      response[:structuredContent] = result if result.is_a?(Hash)
      response
    end

    def tool_error(message)
      { content: [{ type: 'text', text: message }], isError: true }
    end
  end
end
