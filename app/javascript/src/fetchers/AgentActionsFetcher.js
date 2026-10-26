import ApiClient from 'src/api_clients/ChemotionApiClient';

const BASE = '/api/v1';

export class AgentActionsError extends Error {
  constructor(response, serverMessage) {
    super(serverMessage || `${response.status} ${response.statusText}`.trim());
    this.status = response.status;
  }
}

// Grape answers errors with { "error": "..." }.
const failure = (response) => response.json()
  .catch(() => ({}))
  .then((body) => { throw new AgentActionsError(response, body && body.error); });

const rethrow = (error) => { throw error; };

// ApiClient swallows errors by default; the activity view needs them to show what failed.
const request = (verb, path, { parse = (response) => response.json(), body } = {}) => verb(`${BASE}${path}`, {
  ...(body ? { body } : {}),
  handleResponseSuccess: (response) => (response.ok ? parse(response) : failure(response)),
  handleResponseError: rethrow,
});

export default class AgentActionsFetcher {
  static listParams({
    limit = 25, beforeId = null, writeOnly = true, reviewState = null, status = null, agentSessionId = null
  } = {}) {
    const params = new URLSearchParams({ limit, write_only: Boolean(writeOnly) });
    if (beforeId) params.set('before_id', beforeId);
    if (reviewState) params.set('review_state', reviewState);
    if (status) params.set('status', status);
    if (agentSessionId) params.set('agent_session_id', agentSessionId);
    return params;
  }

  // Newest first; the next older page starts before nextBeforeId, which is null on the last page.
  static fetchActions(options = {}) {
    const params = AgentActionsFetcher.listParams(options);
    return request(ApiClient.getJson, `/agent_actions?${params}`).then((json) => {
      const actions = json.agent_actions || [];
      return {
        actions,
        sessions: json.agent_sessions || [],
        total: json.total ?? actions.length,
        totalCapped: Boolean(json.total_capped),
        nextBeforeId: json.next_before_id ?? null,
      };
    });
  }

  static fetchAction(id) {
    return request(ApiClient.getJson, `/agent_actions/${id}`)
      .then((json) => json.agent_action);
  }

  // Resolves { unreviewed, pending }: write actions to review and proposals awaiting approval.
  static fetchCounts() {
    return request(ApiClient.getJson, '/agent_actions/unreviewed_count')
      .then((json) => ({ unreviewed: Number(json.count) || 0, pending: Number(json.pending_count) || 0 }));
  }

  static accept(id) {
    return request(ApiClient.postJson, `/agent_actions/${id}/accept`)
      .then((json) => json.agent_action);
  }

  // Resolves { agent_action, report }.
  static revert(id) {
    return request(ApiClient.postJson, `/agent_actions/${id}/revert`);
  }

  // Resolves { reports: [{ agent_action, report }] }, newest action first.
  static revertSession(sessionId) {
    return request(ApiClient.postJson, `/agent_sessions/${sessionId}/revert`);
  }

  // Link target of the log download (newest first, capped at 10000 actions by the server).
  static exportUrl({ format = 'csv', agentSessionId = null } = {}) {
    const params = new URLSearchParams({ format });
    if (agentSessionId) params.set('agent_session_id', agentSessionId);
    return `${BASE}/agent_actions/export?${params}`;
  }

  // Runs a pending proposal for real; the action comes back succeeded or failed.
  static approve(id) {
    return request(ApiClient.postJson, `/agent_actions/${id}/approve`)
      .then((json) => json.agent_action);
  }

  // Approves and lets the proposal's agent token run this tool without approval from now on.
  // Resolves { action, alwaysAllowed }.
  static approveAlways(id) {
    return request(ApiClient.postJson, `/agent_actions/${id}/approve`, { body: { always_allow: true } })
      .then((json) => ({ action: json.agent_action, alwaysAllowed: Boolean(json.always_allowed) }));
  }

  static reject(id, reason = '') {
    const body = reason && reason.trim() ? { reason: reason.trim() } : null;
    return request(ApiClient.postJson, `/agent_actions/${id}/reject`, { body })
      .then((json) => json.agent_action);
  }

  // Resolves { results: [{ agent_action, outcome }] }, oldest first; stops at the first failure.
  static approveAll(sessionId) {
    return request(ApiClient.postJson, `/agent_sessions/${sessionId}/approve_all`);
  }
}
