# frozen_string_literal: true

module Chemotion
  # The current user's AI agent action log: review (accept) and revert what agents did on their behalf.
  # Requests authenticated by a chemtoken_ API token get 403, so an agent can never accept or revert its own actions.
  class AgentActionAPI < Grape::API
    UUID_FORMAT = AgentActionFilterHelpers::UUID_FORMAT
    # The list counts its matches up to this many; the UI shows more as "10,000+".
    TOTAL_CAP = 10_000

    helpers AgentActionFilterHelpers

    helpers do
      def presenter
        @presenter ||= Mcp::ActionLogPresenter.new(current_user)
      end

      def find_action!
        AgentAction.for_user(current_user).find_by(id: params[:id]) || error!('404 Not Found', 404)
      end

      def revert!(action)
        report = Mcp::ActionReverter.new(action, current_user).call
        { agent_action: presenter.action(action), report: report }
      end

      # @return [String] approved, failed or skipped (not approvable, e.g. expired)
      def approve!(action)
        Mcp::ProposalApprover.new(action, current_user).call ? 'approved' : 'failed'
      rescue Mcp::ProposalApprover::NotApprovable
        'skipped'
      end

      # The proposal's agent token, when its tool can be set to auto on it.
      def always_allow_token!(action)
        token = ApiToken.active.find_by(id: action.api_token_id, user_id: current_user.id)
        error!('The agent token of this proposal was revoked or has expired', 422) unless token&.agent_token?
        tool = Mcp::Tools.find(action.tool_name)
        return token if tool && Mcp::Permissions.for_token(token).approval_for(tool) != :off

        error!("The agent token does not allow #{action.tool_name}; change it in the token settings", 422)
      end

      def approve_all!(session)
        stopped = false
        session.agent_actions.pending.order(:id).map do |action|
          outcome = stopped ? 'skipped' : approve!(action)
          stopped = outcome != 'approved'
          { agent_action: presenter.action(action.reload), outcome: outcome }
        end
      end
    end

    before do
      error!('403 Forbidden', 403) if current_token&.start_with?('chemtoken_')
      AgentAction.for_user(current_user).expire_stale!
    end

    namespace :agent_actions do
      desc 'List the AI agent actions of the current user, newest first; next pages continue before next_before_id. ' \
           'With q, each action says where the words matched'
      params do
        use :agent_action_filters
        optional :limit, type: Integer, default: 25, values: 1..100
        optional :before_id, type: Integer
      end
      get do
        actions = filtered_actions
        page = params[:before_id] ? actions.where(id: ...params[:before_id]) : actions
        rows = page.includes(:agent_session, :approved_by).order(id: :desc).limit(params[:limit] + 1).to_a
        next_before_id = rows.size > params[:limit] ? rows[params[:limit] - 1].id : nil
        rows = rows.first(params[:limit])
        total = actions.limit(TOTAL_CAP + 1).count
        sessions = AgentSession.where(id: rows.filter_map(&:agent_session_id).uniq).includes(:api_token)

        entries = presenter.actions(rows, preview: true)
        entries.zip(rows) { |entry, action| entry[:match] = action_search.match(action) } if action_search.words.any?
        {
          agent_actions: entries, agent_sessions: presenter.sessions(sessions),
          next_before_id: next_before_id, total: [total, TOTAL_CAP].min, total_capped: total > TOTAL_CAP
        }
      end

      desc 'The choices of the activity filters: the tools called so far, writes first, and the agents that called ' \
           'them, each under its newest token'
      get :filter_options do
        actions = AgentAction.for_user(current_user)
        tools = actions.group(:tool_name).pluck(:tool_name, Arel.sql('bool_or(write)'))
                       .map { |name, write| { name: name, write: write } }
        heads = ApiToken.agent_heads(current_user.api_tokens.to_a)
        agents = actions.distinct.pluck(:api_token_id).filter_map { |id| heads[id] }.uniq
        active = ApiToken.active.where(id: agents.map(&:id)).pluck(:id)
        {
          tools: tools.sort_by { |tool| [tool[:write] ? 0 : 1, tool[:name]] },
          api_tokens: agents.sort_by { |token| [token.name, token.id] }
                            .map { |token| { id: token.id, name: token.name, revoked: active.exclude?(token.id) } },
        }
      end

      desc 'Number of unreviewed executed write actions, and of proposals waiting for approval'
      get :unreviewed_count do
        actions = AgentAction.for_user(current_user)
        count = actions.writes.unreviewed.where.not(status: %w[pending running]).count
        { count: count, pending_count: actions.pending.count }
      end

      route_param :id, type: Integer do
        desc 'Return an AI agent action'
        get do
          { agent_action: presenter.action(find_action!) }
        end

        desc 'Accept an AI agent action'
        post :accept do
          action = find_action!
          error!('A reverted action cannot be accepted', 422) if action.reverted?
          error!('Approve or reject a proposal instead', 422) if action.proposal?

          action.update!(review_state: 'accepted', reviewed_at: Time.current, reviewed_by: current_user)
          status 200
          { agent_action: presenter.action(action) }
        end

        desc 'Revert the changes of an AI agent action'
        post :revert do
          action = find_action!
          error!('The action is already reverted', 422) if action.reverted?
          error!('The action changed nothing', 422) if action.record_changes.empty?

          status 200
          revert!(action)
        end

        desc 'Approve a proposal: run the proposed call now, under the agent token\'s current permissions'
        params do
          optional :always_allow, type: Boolean, default: false,
                                  desc: 'Also let the agent token run this tool without approval from now on'
        end
        post :approve do
          action = find_action!
          token = always_allow_token!(action) if params[:always_allow]
          Mcp::ProposalApprover.new(action, current_user).call
          Mcp::ApprovalPolicy.allow_always!(token, action.tool_name) if token
          status 200
          { agent_action: presenter.action(action.reload), always_allowed: token.present? }
        rescue Mcp::ProposalApprover::NotApprovable => e
          error!(e.message, 422)
        end

        desc 'Reject a proposal'
        params do
          optional :reason, type: String
        end
        post :reject do
          action = find_action!
          error!('The proposal has expired', 422) if action.expired?
          error!('Only a pending proposal can be rejected', 422) unless action.proposal?

          action.update!(status: 'rejected', rejection_reason: params[:reason].presence, review_state: 'accepted',
                         reviewed_at: Time.current, reviewed_by: current_user)
          status 200
          { agent_action: presenter.action(action) }
        end
      end
    end

    namespace :agent_sessions do
      route_param :id, type: String, regexp: UUID_FORMAT do
        desc 'Revert all write actions of an AI agent session, newest first'
        post :revert do
          session = AgentSession.for_user(current_user).find_by(id: params[:id]) || error!('404 Not Found', 404)
          actions = session.agent_actions.writes.where.not(review_state: 'reverted').order(id: :desc)

          status 200
          { reports: actions.reject { |action| action.record_changes.empty? }.map { |action| revert!(action) } }
        end

        desc 'Approve the pending proposals of an AI agent session, oldest first, up to the first failure'
        post :approve_all do
          session = AgentSession.for_user(current_user).find_by(id: params[:id]) || error!('404 Not Found', 404)
          status 200
          { results: approve_all!(session) }
        end
      end
    end
  end
end
