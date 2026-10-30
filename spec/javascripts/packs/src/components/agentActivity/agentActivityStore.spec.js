import expect from 'expect';
import sinon from 'sinon';
import AgentActionsFetcher from 'src/fetchers/AgentActionsFetcher';
import AgentActivityStore from 'src/components/agentActivity/agentActivityStore';

describe('agentActivityStore', () => {
  let countStub;

  beforeEach(() => {
    AgentActivityStore.reset();
    countStub = sinon.stub(AgentActionsFetcher, 'fetchCounts');
  });

  afterEach(() => {
    countStub.restore();
    AgentActivityStore.reset();
  });

  it('opens on one action and back to the full list', () => {
    const listener = sinon.spy();
    AgentActivityStore.subscribe(listener);

    AgentActivityStore.open({ actionId: 12 });
    expect(AgentActivityStore.getState()).toMatchObject({ show: true, actionId: 12 });

    AgentActivityStore.showAll();
    expect(AgentActivityStore.getState()).toMatchObject({ show: true, actionId: null });
    expect(listener.callCount).toEqual(2);
  });

  it('narrows the view to one session, which an action or the full list replaces', () => {
    AgentActivityStore.open();
    AgentActivityStore.showSession('9f1c');
    expect(AgentActivityStore.getState()).toMatchObject({ show: true, actionId: null, sessionId: '9f1c' });

    AgentActivityStore.open({ actionId: 4, sessionId: '9f1c' });
    expect(AgentActivityStore.getState()).toMatchObject({ actionId: 4, sessionId: null });

    AgentActivityStore.showSession('9f1c');
    AgentActivityStore.showAll();
    expect(AgentActivityStore.getState()).toMatchObject({ actionId: null, sessionId: null });
  });

  it('closing hides the view and refreshes the badge count', async () => {
    countStub.resolves({ unreviewed: 3, pending: 1 });
    AgentActivityStore.open({ actionId: 5 });

    await AgentActivityStore.close();

    expect(AgentActivityStore.getState()).toEqual({
      unreviewedCount: 3,
      pendingCount: 1,
      show: false,
      actionId: null,
      sessionId: null,
      element: null,
      apiTokenId: null,
      opened: 1,
    });
  });

  describe('scopes', () => {
    const sample = { type: 'sample', id: 7, label: 'CU1-7' };

    beforeEach(() => countStub.resolves({ unreviewed: 0, pending: 0 }));

    it('opens on an element or on an agent token', () => {
      AgentActivityStore.open({ element: sample });
      expect(AgentActivityStore.getState()).toMatchObject({
        show: true, element: sample, apiTokenId: null, actionId: null,
      });

      AgentActivityStore.open({ apiTokenId: 3 });
      expect(AgentActivityStore.getState()).toMatchObject({ show: true, element: null, apiTokenId: 3 });
    });

    it('counts every open, also of the scope it already shows', () => {
      expect(AgentActivityStore.getState().opened).toEqual(0);

      AgentActivityStore.open({ element: sample });
      AgentActivityStore.open({ element: sample });
      AgentActivityStore.showAll();
      AgentActivityStore.open();

      expect(AgentActivityStore.getState().opened).toEqual(3);
    });

    it('lets an action replace the element and the token', () => {
      AgentActivityStore.open({
        actionId: 4, element: sample, sessionId: '9f1c', apiTokenId: 3,
      });

      expect(AgentActivityStore.getState()).toMatchObject({
        actionId: 4, sessionId: null, element: null, apiTokenId: null,
      });
    });

    it('drops the element for the full list or a session', () => {
      AgentActivityStore.open({ element: sample, apiTokenId: 3 });
      AgentActivityStore.showAll();
      expect(AgentActivityStore.getState()).toMatchObject({ element: null, apiTokenId: 3 });

      AgentActivityStore.open({ element: sample });
      AgentActivityStore.showSession('9f1c');
      expect(AgentActivityStore.getState()).toMatchObject({ element: null, sessionId: '9f1c' });
    });

    it('closing drops the element and the token', async () => {
      AgentActivityStore.open({ element: sample, apiTokenId: 3 });

      await AgentActivityStore.close();

      expect(AgentActivityStore.getState()).toMatchObject({ show: false, element: null, apiTokenId: null });
    });
  });

  it('the badge counts proposals to approve and changes to review together', async () => {
    countStub.resolves({ unreviewed: 3, pending: 2 });

    expect(await AgentActivityStore.refreshCounts()).toEqual(5);
    expect(AgentActivityStore.badgeCount(AgentActivityStore.getState())).toEqual(5);
  });

  it('notifies when only the pending count changes', async () => {
    const listener = sinon.spy();
    AgentActivityStore.subscribe(listener);
    countStub.onFirstCall().resolves({ unreviewed: 1, pending: 0 });
    countStub.onSecondCall().resolves({ unreviewed: 1, pending: 1 });

    await AgentActivityStore.refreshCounts();
    await AgentActivityStore.refreshCounts();

    expect(listener.callCount).toEqual(2);
    expect(listener.secondCall.args[0].pendingCount).toEqual(1);
  });

  it('opens on the action of an agent review link', () => {
    expect(AgentActivityStore.openFromUrl({ search: '?agent_action=42' })).toEqual(42);
    expect(AgentActivityStore.getState()).toMatchObject({ show: true, actionId: 42 });
  });

  it('ignores a page without a review link', () => {
    expect(AgentActivityStore.openFromUrl({ search: '?collection=1' })).toBeNull();
    expect(AgentActivityStore.openFromUrl({ search: '?agent_action=abc' })).toBeNull();
    expect(AgentActivityStore.getState().show).toBe(false);
  });

  it('notifies subscribers of a new count, not of an unchanged one', async () => {
    const listener = sinon.spy();
    AgentActivityStore.subscribe(listener);
    countStub.resolves({ unreviewed: 4, pending: 0 });

    await AgentActivityStore.refreshCounts();
    await AgentActivityStore.refreshCounts();

    expect(listener.callCount).toEqual(1);
    expect(listener.firstCall.args[0].unreviewedCount).toEqual(4);
  });

  it('shares one request between concurrent refreshes', async () => {
    countStub.resolves({ unreviewed: 2, pending: 0 });

    const counts = await Promise.all([
      AgentActivityStore.refreshCounts(),
      AgentActivityStore.refreshCounts(),
    ]);

    expect(counts).toEqual([2, 2]);
    expect(countStub.callCount).toEqual(1);
  });

  it('keeps the last count when the request fails', async () => {
    countStub.onFirstCall().resolves({ unreviewed: 4, pending: 2 });
    countStub.onSecondCall().rejects(new Error('500'));

    await AgentActivityStore.refreshCounts();
    const count = await AgentActivityStore.refreshCounts();

    expect(count).toEqual(6);
    expect(AgentActivityStore.getState()).toMatchObject({ unreviewedCount: 4, pendingCount: 2 });
  });

  it('stops notifying after unsubscribe', () => {
    const listener = sinon.spy();
    const unsubscribe = AgentActivityStore.subscribe(listener);

    unsubscribe();
    AgentActivityStore.open();

    expect(listener.called).toBe(false);
  });
});
