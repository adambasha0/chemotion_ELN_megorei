import React from 'react';
import expect from 'expect';
import sinon from 'sinon';
import Enzyme, { mount } from 'enzyme';
import Adapter from '@wojtekmaj/enzyme-adapter-react-17';
import { act } from 'react-dom/test-utils';
// RootStore first: the modal imports routesUtils, which trips a circular import when loaded before it.
import 'src/stores/mobx/RootStore';
import AgentActivityModal from 'src/components/agentActivity/AgentActivityModal';
import AgentActivityStore from 'src/components/agentActivity/agentActivityStore';
import AgentActionsFetcher from 'src/fetchers/AgentActionsFetcher';

Enzyme.configure({ adapter: new Adapter() });

const flush = () => new Promise((resolve) => { setTimeout(resolve, 0); });

const session = { id: '9f1c', client_name: 'Claude Code', write_count: 0 };
const read = (id) => ({
  id, tool_name: 'search_samples', write: false, status: 'succeeded', changes: [], agent_session_id: session.id,
});
const page = (fromId, count, nextBeforeId) => ({
  actions: Array.from({ length: count }, (_, index) => read(fromId - index)),
  sessions: [session],
  total: 10000,
  totalCapped: true,
  nextBeforeId,
});

describe('AgentActivityModal', () => {
  let fetchActions;
  let wrapper;

  // The log answers by cursor; the pending section asks by status and finds nothing.
  const answerLog = (pages) => {
    fetchActions = sinon.stub(AgentActionsFetcher, 'fetchActions').callsFake((options) => {
      if (options.status) return Promise.resolve(page(0, 0, null));
      return Promise.resolve(pages[options.beforeId || 'newest']);
    });
  };
  const logCalls = () => fetchActions.getCalls().map((call) => call.args[0]).filter((options) => !options.status);
  const pagerText = () => wrapper.find('.agent-activity__pager span').text();
  const pagerButton = (label) => wrapper.find('.agent-activity__pager button')
    .filterWhere((button) => button.text() === label);
  const settle = async () => {
    await act(flush);
    wrapper.update();
  };

  beforeEach(async () => {
    sinon.stub(AgentActionsFetcher, 'fetchCounts').resolves({ unreviewed: 0, pending: 0 });
    answerLog({ newest: page(100, 25, 76), 76: page(75, 25, 51), 51: page(50, 3, null) });
    wrapper = mount(React.createElement(AgentActivityModal));
    act(() => { AgentActivityStore.open(); });
    await settle();
  });

  afterEach(() => {
    wrapper.unmount();
    AgentActivityStore.reset();
    sinon.restore();
  });

  it('pages back with the cursor of each answer and forward through the cursors it went by', async () => {
    expect(logCalls()[0]).toMatchObject({ limit: 25, beforeId: null });
    expect(pagerText()).toEqual('1–25 of 10,000+');
    expect(pagerButton('Newer').prop('disabled')).toBe(true);

    pagerButton('Older').simulate('click');
    await settle();
    pagerButton('Older').simulate('click');
    await settle();

    expect(logCalls().map((options) => options.beforeId)).toEqual([null, 76, 51]);
    expect(pagerText()).toEqual('51–53 of 10,000+');
    expect(pagerButton('Older').prop('disabled')).toBe(true);

    pagerButton('Newer').simulate('click');
    await settle();

    expect(pagerText()).toEqual('26–50 of 10,000+');
    expect(wrapper.find('.agent-action').first().prop('data-agent-action-id')).toEqual(75);
  });

  it('narrows the log and the CSV download to one session', async () => {
    const download = () => wrapper.find('a[download]');
    expect(download().prop('href')).toEqual('/api/v1/agent_actions/export?format=csv');

    wrapper.find('.agent-session__head button').filterWhere((button) => button.text() === 'Only this session')
      .simulate('click');
    await settle();

    expect(logCalls().pop()).toMatchObject({ agentSessionId: '9f1c', beforeId: null });
    expect(wrapper.find('.agent-activity__focus').text()).toContain('Showing one session.');
    expect(download().prop('href')).toEqual('/api/v1/agent_actions/export?format=csv&agent_session_id=9f1c');
    expect(wrapper.find('.agent-session__head button').map((button) => button.text())).toEqual([]);
  });

  it('starts at the newest page again when a filter changes', async () => {
    pagerButton('Older').simulate('click');
    await settle();

    wrapper.find('input#agent-activity-unreviewed').simulate('change', { target: { checked: true } });
    await settle();

    expect(logCalls().pop()).toMatchObject({ beforeId: null, reviewState: 'unreviewed' });
    expect(pagerText()).toEqual('1–25 of 10,000+');
  });
});
