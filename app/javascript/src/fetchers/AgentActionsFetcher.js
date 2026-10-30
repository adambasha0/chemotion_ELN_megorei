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

const FILTER_PARAMS = {
  reviewState: 'review_state',
  status: 'status',
  agentSessionId: 'agent_session_id',
  q: 'q',
  toolName: 'tool_name',
  apiTokenId: 'api_token_id',
  from: 'from',
  to: 'to',
  elementType: 'element_type',
  elementId: 'element_id',
};

export default class AgentActionsFetcher {
  // The filters of the list and the export (cf. AgentActionFilterHelpers); from and to are dates as YYYY-MM-DD.
  static filterParams({ writeOnly, ...filters } = {}) {
    const params = new URLSearchParams();
    if (writeOnly !== undefined) params.set('write_only', Boolean(writeOnly));
    Object.entries(FILTER_PARAMS).forEach(([key, param]) => {
      const value = filters[key];
      if (value !== null && value !== undefined && value !== '') params.set(param, value);
    });
    return params;
  }

  static listParams({
    limit = 25, beforeId = null, writeOnly = true, ...filters
  } = {}) {
    const params = new URLSearchParams({ limit, write_only: Boolean(writeOnly) });
    if (beforeId) params.set('before_id', beforeId);
    AgentActionsFetcher.filterParams(filters).forEach((value, key) => params.set(key, value));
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

  // Link target of the log download, with the filters of the list (newest first, capped at 10000 by the server).
  static exportUrl({ format = 'csv', ...filters } = {}) {
    const params = new URLSearchParams({ format });
    AgentActionsFetcher.filterParams(filters).forEach((value, key) => params.set(key, value));
    return `${BASE}/agent_actions/export?${params}`;
  }

  // Resolves { tools: [{ name, write }], apiTokens: [{ id, name, revoked }] }: the choices of the filter row.
  static fetchFilterOptions() {
    return request(ApiClient.getJson, '/agent_actions/filter_options')
      .then((json) => ({ tools: json.tools || [], apiTokens: json.api_tokens || [] }));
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
