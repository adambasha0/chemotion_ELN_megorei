import HistoryChange from 'src/models/HistoryChange';

export default class HistoryVersion {
  constructor({
    id, time, user, changes, source = null, agent_action_id: agentActionId = null, client = null,
    agent_tool: agentTool = null, agent_session_id: agentSessionId = null,
    agent_review_state: agentReviewState = null, approved_by: approvedBy = null,
  }) {
    this.id = id;
    this.createdAt = new Date(time);
    this.userName = user;
    this.changes = changes.map((change) => (new HistoryChange(change)));
    this.source = source;
    this.agentActionId = agentActionId;
    this.client = client;
    this.agentTool = agentTool;
    this.agentSessionId = agentSessionId;
    this.agentReviewState = agentReviewState;
    this.approvedBy = approvedBy;
  }
}
