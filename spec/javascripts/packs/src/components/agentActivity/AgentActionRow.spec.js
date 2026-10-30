import React from 'react';
import expect from 'expect';
import sinon from 'sinon';
import Enzyme, { mount } from 'enzyme';
import Adapter from '@wojtekmaj/enzyme-adapter-react-17';
import AgentActionRow from 'src/components/agentActivity/AgentActionRow';
import AgentVersionBadge from 'src/components/agentActivity/AgentVersionBadge';
import AgentActivityStore from 'src/components/agentActivity/agentActivityStore';
import AgentActionsFetcher from 'src/fetchers/AgentActionsFetcher';
import HistoryVersion from 'src/models/HistoryVersion';

Enzyme.configure({ adapter: new Adapter() });

const baseAction = {
  id: 7,
  tool_name: 'create_samples',
  write: true,
  status: 'succeeded',
  review_state: 'unreviewed',
  created_at: '2026-10-26T14:02:31.000Z',
  duration_ms: 120,
  arguments: { collection_id: 9, samples: [{ name: 'Benzene' }] },
  result_summary: { created: 1 },
  error: null,
  changes: [{
    type: 'Sample', id: 3, action: 'created', label: 'CU1-3', collection_id: 9,
  }],
  revert_report: null,
};

const mountRow = (action, handlers = {}) => mount(React.createElement(AgentActionRow, {
  action,
  onAccept: handlers.onAccept || sinon.spy(),
  onRevert: handlers.onRevert || sinon.spy(),
  onOpenElement: handlers.onOpenElement || sinon.spy(),
}));

const buttonLabels = (wrapper) => wrapper.find('.agent-action__slot button').map((b) => b.text());

describe('AgentActionRow', () => {
  it('shows Accept and Revert on an unreviewed write and calls back with the action', () => {
    const onAccept = sinon.spy();
    const onRevert = sinon.spy();
    const wrapper = mountRow(baseAction, { onAccept, onRevert });

    expect(buttonLabels(wrapper)).toEqual(['Accept', 'Revert']);
    wrapper.find('.agent-action__slot button').at(0).simulate('click');
    wrapper.find('.agent-action__slot button').at(1).simulate('click');

    expect(onAccept.calledOnceWith(baseAction)).toBe(true);
    expect(onRevert.calledOnceWith(baseAction)).toBe(true);
  });

  it('says where a search matched, with the words marked', () => {
    const wrapper = mountRow({ ...baseAction, match: { field: 'arguments', snippet: 'Benzaldehyde [[batch]] B' } });

    expect(wrapper.find('.agent-action__match').text()).toEqual('in arguments: Benzaldehyde batch B');
    expect(wrapper.find('.agent-action__match mark').map((mark) => mark.text())).toEqual(['batch']);
    expect(mountRow(baseAction).find('.agent-action__match')).toHaveLength(0);
  });

  it('keeps both button slots when the buttons are gone, so nothing beside them moves', () => {
    const wrapper = mountRow({ ...baseAction, review_state: 'reverted' });

    expect(wrapper.find('.agent-action__slot')).toHaveLength(2);
    expect(buttonLabels(wrapper)).toEqual([]);
    expect(wrapper.find('.agent-action__state').text()).toEqual('Reverted');
  });

  it('links a changed element and hands the click to onOpenElement', () => {
    const onOpenElement = sinon.spy();
    const wrapper = mountRow(baseAction, { onOpenElement });
    const link = wrapper.find('.agent-action__summary a');

    expect(link.prop('href')).toEqual('/mydb/collection/9/sample/3');
    expect(link.text()).toEqual('Sample CU1-3');
    link.simulate('click');
    expect(onOpenElement.firstCall.args[0]).toMatchObject({ routeType: 'sample', id: 3, collectionId: 9 });
  });

  it('keeps arguments and result collapsed until Details is clicked', () => {
    const wrapper = mountRow(baseAction);
    expect(wrapper.find('.agent-action__details')).toHaveLength(0);

    wrapper.find('button[aria-expanded]').simulate('click');

    const details = wrapper.find('.agent-action__details');
    expect(details.find('pre').at(0).text()).toContain('"collection_id": 9');
    expect(details.find('pre').at(1).text()).toContain('"created": 1');
  });

  it('explains a conflict in the revert report and stops linking a deleted record', () => {
    const action = {
      ...baseAction,
      review_state: 'partially_reverted',
      changes: [
        ...baseAction.changes,
        {
          type: 'Reaction', id: 8, action: 'updated', label: 'CU1-R8', collection_id: 9,
        },
      ],
      revert_report: [
        {
          type: 'Reaction', id: 8, action: 'updated', outcome: 'conflict', message: 'Changed by User1 after the agent',
        },
        {
          type: 'Sample', id: 3, action: 'created', outcome: 'reverted', message: null,
        },
      ],
    };
    const wrapper = mountRow(action);
    const report = wrapper.find('.agent-action__report').text();

    expect(report).toContain('Reverted 1 of 2 changes · 1 conflict');
    expect(report).toContain('Reaction CU1-R8 was left unchanged: Changed by User1 after the agent');
    expect(wrapper.find('.agent-action__summary a').map((a) => a.text())).toEqual(['Reaction CU1-R8']);
  });

  it('shows the error of a failed call instead of changes', () => {
    const wrapper = mountRow({
      ...baseAction, status: 'failed', error: 'No write access to Sample 3', changes: [],
    });

    expect(wrapper.find('.agent-action__summary').text()).toContain('No write access to Sample 3');
    expect(buttonLabels(wrapper)).toEqual([]);
  });
});

describe('AgentActionRow with a list preview', () => {
  const flush = () => new Promise((resolve) => { setTimeout(resolve, 0); });
  const sample = (id) => ({
    type: 'Sample', id, action: 'created', label: `S-${id}`, collection_id: 9,
  });
  const many = (count) => Array.from({ length: count }, (_, index) => sample(index + 1));
  const full = {
    ...baseAction, arguments: { samples: many(12).map((change) => ({ name: change.label })) }, changes: many(12),
  };
  const preview = {
    ...baseAction,
    arguments: { samples: ['… 12 more'] },
    arguments_truncated: true,
    changes: many(10),
    changes_total: 12,
  };
  let fetchStub;

  beforeEach(() => {
    fetchStub = sinon.stub(AgentActionsFetcher, 'fetchAction');
  });

  afterEach(() => {
    fetchStub.restore();
  });

  it('loads the full action when Details opens on a shortened row', async () => {
    fetchStub.resolves(full);
    const wrapper = mountRow(preview);

    wrapper.find('button[aria-expanded]').simulate('click');
    expect(wrapper.find('.agent-action__details').text()).toEqual('Loading the details…');
    await flush();
    wrapper.update();

    expect(fetchStub.calledOnceWithExactly(7)).toBe(true);
    expect(wrapper.find('.agent-action__details pre').at(0).text()).toContain('"name": "S-12"');
  });

  it('does not load anything for a row the list sent in full', () => {
    const wrapper = mountRow({ ...baseAction, arguments_truncated: false, changes_total: 1 });

    wrapper.find('button[aria-expanded]').simulate('click');

    expect(fetchStub.called).toBe(false);
    expect(wrapper.find('.agent-action__details pre').at(0).text()).toContain('"collection_id": 9');
  });

  it('counts the changes the list left out and loads them on +more', async () => {
    fetchStub.resolves(full);
    const wrapper = mountRow(preview);
    const more = () => wrapper.find('.agent-action__summary button').filterWhere((b) => b.text().startsWith('+'));

    expect(more().text()).toEqual('+8 more');
    more().simulate('click');
    expect(wrapper.find('.agent-action__summary').text()).toContain('Loading 2 more…');
    await flush();
    wrapper.update();

    expect(wrapper.find('.agent-action__summary a')).toHaveLength(12);
    expect(more()).toHaveLength(0);
  });

  it('says when the full action could not be loaded and tries again on request', async () => {
    fetchStub.onFirstCall().rejects(new Error('502 Bad Gateway'));
    fetchStub.onSecondCall().resolves(full);
    const wrapper = mountRow(preview);

    wrapper.find('button[aria-expanded]').simulate('click');
    await flush();
    wrapper.update();
    expect(wrapper.find('.agent-action__detail-error').text()).toContain('502 Bad Gateway');

    wrapper.find('.agent-action__detail-error button').simulate('click');
    await flush();
    wrapper.update();

    expect(fetchStub.callCount).toEqual(2);
    expect(wrapper.find('.agent-action__detail-error')).toHaveLength(0);
    expect(wrapper.find('.agent-action__details pre').at(0).text()).toContain('"name": "S-12"');
  });
});

describe('AgentVersionBadge', () => {
  afterEach(() => AgentActivityStore.reset());

  it('opens the activity view on the action of the version', () => {
    const data = new HistoryVersion({
      id: 2, time: '2026-10-26T14:02:31Z', user: 'User1 Complat', changes: [],
      source: 'mcp', agent_action_id: 41, client: 'Claude Code',
    });
    const wrapper = mount(React.createElement(AgentVersionBadge, { value: data.userName, data }));

    expect(wrapper.text()).toEqual('User1 ComplatAI agent');
    wrapper.find('button').simulate('click');

    expect(AgentActivityStore.getState()).toMatchObject({ show: true, actionId: 41 });
  });
});

describe('HistoryVersion', () => {
  it('carries the agent fields of a version written through MCP', () => {
    const version = new HistoryVersion({
      id: 1, time: '2026-10-26T14:02:31Z', user: 'U', changes: [], source: 'mcp', agent_action_id: 41, client: 'Claude',
    });
    expect([version.source, version.agentActionId, version.client]).toEqual(['mcp', 41, 'Claude']);
  });

  it('leaves them empty for an ordinary version', () => {
    const version = new HistoryVersion({
      id: 1, time: '2026-10-26T14:02:31Z', user: 'U', changes: [],
    });
    expect([version.source, version.agentActionId, version.client]).toEqual([null, null, null]);
  });
});
