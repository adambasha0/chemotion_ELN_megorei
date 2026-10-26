import expect from 'expect';
import sinon from 'sinon';
import UsersFetcher from 'src/fetchers/UsersFetcher';

const jsonResponse = (body, status = 200) => new Response(
  JSON.stringify(body),
  { status, headers: { 'Content-Type': 'application/json' } },
);

describe('UsersFetcher.updateUserKetcherOptions', () => {
  let fetchStub;

  beforeEach(() => { fetchStub = sinon.stub(global, 'fetch'); });
  afterEach(() => { fetchStub.restore(); });

  // The endpoint declares `requires :data`; a bare settings object is refused with 400.
  it('sends the settings wrapped in data', async () => {
    fetchStub.resolves(new Response(JSON.stringify({ status: true }), { status: 200 }));
    const settings = { rotationStep: 15, atomColoring: true };

    await UsersFetcher.updateUserKetcherOptions(JSON.stringify(settings));

    const [url, options] = fetchStub.firstCall.args;
    expect(url).toEqual('/api/v1/profiles/editors/ketcher-options');
    expect(options.method).toEqual('PUT');
    expect(JSON.parse(options.body)).toEqual({ data: settings });
  });

  ['not json', 'null', '[1,2]', '"text"'].forEach((value) => {
    it(`sends nothing for ${value}`, async () => {
      expect(await UsersFetcher.updateUserKetcherOptions(value)).toBeNull();
      expect(fetchStub.called).toBe(false);
    });
  });
});

describe('UsersFetcher.updateAgentPermissions', () => {
  let fetchStub;

  beforeEach(() => {
    fetchStub = sinon.stub(global, 'fetch');
  });

  afterEach(() => {
    fetchStub.restore();
  });

  it('puts the config and resolves the updated token', async () => {
    const token = { id: 21, is_agent_token: true };
    fetchStub.resolves(jsonResponse({ token }));
    const permissions = { access: 'read', collections: { mode: 'all', items: [] } };

    expect(await UsersFetcher.updateAgentPermissions(21, permissions)).toEqual(token);
    const [url, options] = fetchStub.lastCall.args;
    expect(url).toEqual('/api/v1/users/auth_token/21/agent_permissions');
    expect(options.method).toEqual('PUT');
    expect(JSON.parse(options.body)).toEqual({ agent_permissions: permissions });
  });

  it('sends null to turn the token back into a classic one', async () => {
    fetchStub.resolves(jsonResponse({ token: { id: 21, is_agent_token: false } }));

    await UsersFetcher.updateAgentPermissions(21, null);

    expect(JSON.parse(fetchStub.lastCall.args[1].body)).toEqual({ agent_permissions: null });
  });

  it('rejects with the status and a readable body on an invalid config', async () => {
    fetchStub.resolves(jsonResponse({ error: 'collections 2 are not accessible or not selectable' }, 400));

    const error = await UsersFetcher.updateAgentPermissions(21, {}).catch((e) => e);

    expect(error.status).toEqual(400);
    expect(await error.json()).toEqual({ error: 'collections 2 are not accessible or not selectable' });
  });
});
