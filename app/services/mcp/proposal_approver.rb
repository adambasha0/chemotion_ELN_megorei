# frozen_string_literal: true

module Mcp
  # Executes a proposal (a pending AgentAction) for real once its user approves it, under the token's current
  # permissions: a token revoked or narrowed since the proposal makes the call fail.
  class ProposalApprover
    class NotApprovable < StandardError; end

    # @param action [AgentAction] a proposal of +user+
    # @param user [User] the approving user, who owns the action
    def initialize(action, user)
      @action = action
      @user = user
    end

    # @return [Boolean] whether the approved call succeeded
    # @raise [NotApprovable] when the action is not a pending, unexpired proposal
    def call
      claim!
      @tool = Tools.find(@action.tool_name)
      @token = ApiToken.active.find_by(id: @action.api_token_id)
      @permissions = Permissions.for_token(@token)
      problem = unavailable_reason
      problem ? @action.update!(status: 'failed', error: problem, review_state: 'accepted') : execute
      succeeded?
    end

    private

    # Locks the row so a proposal runs once even when approved twice at the same time.
    def claim!
      @action.with_lock do
        raise NotApprovable, 'The proposal has expired' if @action.expired?
        raise NotApprovable, 'Only a pending proposal can be approved' unless @action.proposal?

        @action.update!(status: 'running', approved_by: @user, approved_at: Time.current)
      end
    end

    def succeeded?
      return false unless @action.reload.status == 'succeeded'

      @action.update!(reviewed_by: @user, reviewed_at: Time.current)
    end

    def unavailable_reason
      return "The tool #{@action.tool_name} no longer exists" if @tool.nil?
      return 'The agent token was revoked or has expired' if @token.nil?

      turned_off_reason
    end

    # A token without write access fails in ToolCall like any refused call.
    def turned_off_reason
      return unless @permissions.write_allowed? && @permissions.approval_for(@tool) == :off

      "The agent token no longer allows #{@action.tool_name}: its approval is set to Off in the token settings"
    end

    def execute
      ToolCall.new(@tool, user: @user, permissions: @permissions, session: @action.agent_session,
                          api_token: @token)
              .execute(@action, @action.arguments, approved_by: @user)
    end
  end
end
