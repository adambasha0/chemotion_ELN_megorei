import expect from 'expect';
import sinon from 'sinon';
import AgentActionsFetcher, { AgentActionsError } from 'src/fetchers/AgentActionsFetcher';

const jsonResponse = (body, status = 200, headers = {}) => new Response(
  JSON.stringify(body),
  { status, headers: { 'Content-Type': 'application/json', ...headers } },
);

describe('AgentActionsFetcher', () => {
  let fetchStub;

  beforeEach(() => {
    fetchStub = sinon.stub(global, 'fetch');
  });

  afterEach(() => {
    fetchStub.restore();
  });

  const lastCall = () => {
    const [url, options] = fetchStub.lastCall.args;
    return { url, options };
  };

  describe('.fetchActions', () => {
    it('sends write_only explicitly, since the backend defaults it to false', async () => {
      fetchStub.resolves(jsonResponse({ agent_actions: [], agent_sessions: [] }));

      await AgentActionsFetcher.fetchActions();

      const { url, options } = lastCall();
      expect(options.method).toEqual('GET');
      expect(url).toEqual('/api/v1/agent_actions?limit=25&write_only=true');
    });

    it('adds the cursor, review state and session filters only when set', async () => {
      fetchStub.resolves(jsonResponse({ agent_actions: [], agent_sessions: [] }));

      await AgentActionsFetcher.fetchActions({
        limit: 10, beforeId: 120, writeOnly: false, reviewState: 'unreviewed', agentSessionId: 'abc',
      });

      const params = new URL(lastCall().url, 'http://localhost').searchParams;
      expect(Object.fromEntries(params)).toEqual({
        limit: '10', before_id: '120', write_only: 'false', review_state: 'unreviewed', agent_session_id: 'abc',
      });
    });

    it('adds the search, tool, token, dates and element when set', async () => {
      fetchStub.resolves(jsonResponse({ agent_actions: [], agent_sessions: [] }));

      await AgentActionsFetcher.fetchActions({
        q: 'benzaldehyde', toolName: 'create_samples', apiTokenId: 3, from: '2026-10-01', to: '2026-10-02',
        elementType: 'sample', elementId: 12,
      });

      const params = new URL(lastCall().url, 'http://localhost').searchParams;
      expect(Object.fromEntries(params)).toEqual({
        limit: '25', write_only: 'true', q: 'benzaldehyde', tool_name: 'create_samples', api_token_id: '3',
        from: '2026-10-01', to: '2026-10-02', element_type: 'sample', element_id: '12',
      });
    });

    it('filters by status, e.g. the proposals waiting for approval', async () => {
      fetchStub.resolves(jsonResponse({ agent_actions: [], agent_sessions: [] }));

      await AgentActionsFetcher.fetchActions({ status: 'pending', writeOnly: false, limit: 100 });

      const params = new URL(lastCall().url, 'http://localhost').searchParams;
      expect(params.get('status')).toEqual('pending');
      expect(params.get('limit')).toEqual('100');
    });

    it('returns actions, sessions, the capped total and the cursor of the next older page', async () => {
      const action = { id: 7, tool_name: 'create_samples' };
      const session = { id: 's-1', client_name: 'Claude Code' };
      fetchStub.resolves(jsonResponse({
        agent_actions: [action], agent_sessions: [session], next_before_id: 7, total: 10000, total_capped: true,
      }));

      const result = await AgentActionsFetcher.fetchActions({ beforeId: 30 });

      expect(result).toEqual({
        actions: [action], sessions: [session], total: 10000, totalCapped: true, nextBeforeId: 7,
      });
    });

    it('treats a response without paging fields as the only page', async () => {
      fetchStub.resolves(jsonResponse({ agent_actions: [{ id: 1 }, { id: 2 }] }));

      const result = await AgentActionsFetcher.fetchActions();

      expect(result).toMatchObject({
        sessions: [], total: 2, totalCapped: false, nextBeforeId: null,
      });
    });

    it('rejects with the status and the server message on an error response', async () => {
      fetchStub.resolves(jsonResponse({ error: '403 Forbidden' }, 403));

      const error = await AgentActionsFetcher.fetchActions().catch((e) => e);

      expect(error).toBeInstanceOf(AgentActionsError);
      expect(error.status).toEqual(403);
      expect(error.message).toEqual('403 Forbidden');
    });

    it('rejects on a network failure instead of resolving undefined', async () => {
      fetchStub.rejects(new TypeError('Failed to fetch'));

      const error = await AgentActionsFetcher.fetchActions().catch((e) => e);

      expect(error.message).toEqual('Failed to fetch');
    });
  });

  it('.fetchAction unwraps agent_action', async () => {
    fetchStub.resolves(jsonResponse({ agent_action: { id: 4 } }));

    expect(await AgentActionsFetcher.fetchAction(4)).toEqual({ id: 4 });
    expect(lastCall().url).toEqual('/api/v1/agent_actions/4');
  });

  it('.fetchCounts returns the changes to review and the proposals to approve', async () => {
    fetchStub.resolves(jsonResponse({ count: 5, pending_count: 2 }));

    expect(await AgentActionsFetcher.fetchCounts()).toEqual({ unreviewed: 5, pending: 2 });
    expect(lastCall().url).toEqual('/api/v1/agent_actions/unreviewed_count');
  });

  it('.fetchCounts reads a missing pending_count as zero', async () => {
    fetchStub.resolves(jsonResponse({ count: 1 }));

    expect(await AgentActionsFetcher.fetchCounts()).toEqual({ unreviewed: 1, pending: 0 });
  });

  it('.accept posts and unwraps agent_action', async () => {
    fetchStub.resolves(jsonResponse({ agent_action: { id: 4, review_state: 'accepted' } }));

    expect(await AgentActionsFetcher.accept(4)).toEqual({ id: 4, review_state: 'accepted' });
    const { url, options } = lastCall();
    expect(url).toEqual('/api/v1/agent_actions/4/accept');
    expect(options.method).toEqual('POST');
  });

  it('.accept surfaces the 422 reason', async () => {
    fetchStub.resolves(jsonResponse({ error: 'A reverted action cannot be accepted' }, 422));

    const error = await AgentActionsFetcher.accept(4).catch((e) => e);

    expect(error.status).toEqual(422);
    expect(error.message).toEqual('A reverted action cannot be accepted');
  });

  it('.revert posts and returns the action with its report', async () => {
    const body = {
      agent_action: { id: 4, review_state: 'reverted' },
      report: [{ type: 'Sample', id: 1, action: 'created', outcome: 'reverted', message: null }],
    };
    fetchStub.resolves(jsonResponse(body));

    expect(await AgentActionsFetcher.revert(4)).toEqual(body);
    const { url, options } = lastCall();
    expect(url).toEqual('/api/v1/agent_actions/4/revert');
    expect(options.method).toEqual('POST');
  });

  it('.revertSession posts to the session route', async () => {
    fetchStub.resolves(jsonResponse({ reports: [] }));

    expect(await AgentActionsFetcher.revertSession('9f1c')).toEqual({ reports: [] });
    const { url, options } = lastCall();
    expect(url).toEqual('/api/v1/agent_sessions/9f1c/revert');
    expect(options.method).toEqual('POST');
  });

  it('.exportUrl points at the CSV export, optionally of one session', () => {
    expect(AgentActionsFetcher.exportUrl()).toEqual('/api/v1/agent_actions/export?format=csv');
    expect(AgentActionsFetcher.exportUrl({ format: 'json', agentSessionId: '9f1c' }))
      .toEqual('/api/v1/agent_actions/export?format=json&agent_session_id=9f1c');
  });

  it('.exportUrl takes the filters of the list, leaving out unset ones', () => {
    const url = AgentActionsFetcher.exportUrl({
      writeOnly: false, q: 'nmr', toolName: 'update_sample', apiTokenId: 3, status: null, from: '2026-10-01', to: '',
    });
    expect(url).toEqual('/api/v1/agent_actions/export?format=csv&write_only=false&q=nmr&tool_name=update_sample'
      + '&api_token_id=3&from=2026-10-01');
  });

  it('.fetchFilterOptions returns the tools and tokens to choose from', async () => {
    fetchStub.resolves(jsonResponse({ tools: [{ name: 'get_sample', write: false }], api_tokens: [{ id: 3 }] }));

    const options = await AgentActionsFetcher.fetchFilterOptions();

    expect(lastCall().url).toEqual('/api/v1/agent_actions/filter_options');
    expect(options).toEqual({ tools: [{ name: 'get_sample', write: false }], apiTokens: [{ id: 3 }] });
  });

  describe('proposals', () => {
    it('.approve posts and unwraps the executed action', async () => {
      fetchStub.resolves(jsonResponse({ agent_action: { id: 8, status: 'succeeded' } }));

      expect(await AgentActionsFetcher.approve(8)).toEqual({ id: 8, status: 'succeeded' });
      const { url, options } = lastCall();
      expect(url).toEqual('/api/v1/agent_actions/8/approve');
      expect(options.method).toEqual('POST');
    });

    it('.approve surfaces the 422 of an expired proposal', async () => {
      fetchStub.resolves(jsonResponse({ error: 'The proposal has expired' }, 422));

      const error = await AgentActionsFetcher.approve(8).catch((e) => e);

      expect(error.status).toEqual(422);
      expect(error.message).toEqual('The proposal has expired');
    });

    it('.reject sends the trimmed reason', async () => {
      fetchStub.resolves(jsonResponse({ agent_action: { id: 8, status: 'rejected' } }));

      expect(await AgentActionsFetcher.reject(8, '  wrong solvent ')).toEqual({ id: 8, status: 'rejected' });
      const { url, options } = lastCall();
      expect(url).toEqual('/api/v1/agent_actions/8/reject');
      expect(options.method).toEqual('POST');
      expect(JSON.parse(options.body)).toEqual({ reason: 'wrong solvent' });
    });

    it('.reject without a reason sends no body', async () => {
      fetchStub.resolves(jsonResponse({ agent_action: { id: 8, status: 'rejected' } }));

      await AgentActionsFetcher.reject(8, '   ');

      expect(lastCall().options.body).toBeUndefined();
    });

    it('.approveAll posts to the session route and returns the results', async () => {
      const body = { results: [{ agent_action: { id: 8 }, outcome: 'approved' }] };
      fetchStub.resolves(jsonResponse(body));

      expect(await AgentActionsFetcher.approveAll('9f1c')).toEqual(body);
      const { url, options } = lastCall();
      expect(url).toEqual('/api/v1/agent_sessions/9f1c/approve_all');
      expect(options.method).toEqual('POST');
    });
  });
});
