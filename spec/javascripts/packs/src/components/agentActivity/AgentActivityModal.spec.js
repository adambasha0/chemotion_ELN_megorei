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
    expect(download().prop('href')).toEqual('/api/v1/agent_actions/export?format=csv&write_only=true');

    wrapper.find('.agent-session__head button').filterWhere((button) => button.text() === 'Only this session')
      .simulate('click');
    await settle();

    expect(logCalls().pop()).toMatchObject({ agentSessionId: '9f1c', beforeId: null });
    expect(wrapper.find('.agent-activity__focus').text()).toContain('Showing one session.');
    expect(download().prop('href'))
      .toEqual('/api/v1/agent_actions/export?format=csv&write_only=true&agent_session_id=9f1c');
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

  describe('search', () => {
    const searchBox = () => wrapper.find('input#agent-activity-search');
    const type = (text) => searchBox().simulate('change', { target: { value: text } });
    const wait = async (ms) => {
      await act(() => new Promise((resolve) => { setTimeout(resolve, ms); }));
      wrapper.update();
    };

    it('searches once typing pauses, from the newest page, and the download follows', async () => {
      pagerButton('Older').simulate('click');
      await settle();
      const before = logCalls().length;

      type('benz');
      type('benzaldehyde');
      await settle();
      expect(logCalls().length).toEqual(before);

      await wait(350);
      expect(logCalls().slice(before)).toEqual([expect.objectContaining({ q: 'benzaldehyde', beforeId: null })]);
      expect(wrapper.find('a[download]').prop('href')).toContain('&q=benzaldehyde');
    });

    it('searches at once on Enter and leaves out a one-letter query', async () => {
      type('b');
      searchBox().simulate('keydown', { key: 'Enter' });
      await settle();
      expect(logCalls().pop().q).toBeNull();

      type('nmr');
      searchBox().simulate('keydown', { key: 'Enter' });
      await settle();
      expect(logCalls().pop().q).toEqual('nmr');
    });

    it('clears the search on Escape before it closes', async () => {
      type('nmr');
      searchBox().simulate('keydown', { key: 'Enter' });
      await settle();

      const escape = new KeyboardEvent('keydown', {
        key: 'Escape', code: 'Escape', keyCode: 27, bubbles: true, cancelable: true,
      });
      act(() => { document.dispatchEvent(escape); });
      await settle();

      expect([searchBox().prop('value'), logCalls().pop().q, AgentActivityStore.getState().show])
        .toEqual(['', null, true]);

      act(() => { document.dispatchEvent(new KeyboardEvent('keydown', escape)); });
      expect(AgentActivityStore.getState().show).toBe(false);
    });

    it('offers to search all calls or to clear when nothing matches', async () => {
      fetchActions.callsFake((options) => Promise.resolve(page(0, 0, null)));
      type('xyz');
      searchBox().simulate('keydown', { key: 'Enter' });
      await settle();

      const empty = wrapper.find('.agent-activity__empty');
      expect(empty.find('p').text()).toEqual('No writes match "xyz".');
      empty.find('button').filterWhere((button) => button.text() === 'Search all calls').simulate('click');
      await settle();
      expect(logCalls().pop()).toMatchObject({ q: 'xyz', writeOnly: false });

      wrapper.find('.agent-activity__empty button').filterWhere((button) => button.text() === 'Clear search and filters')
        .simulate('click');
      await settle();
      expect([logCalls().pop().q, searchBox().prop('value')]).toEqual([null, '']);
    });
  });

  describe('filters', () => {
    beforeEach(() => {
      sinon.stub(AgentActionsFetcher, 'fetchFilterOptions').resolves({
        tools: [{ name: 'update_sample', write: true }, { name: 'get_sample', write: false }],
        apiTokens: [{ id: 3, name: 'ChatGPT', revoked: true }],
      });
    });

    it('loads the choices once, when the row first opens', async () => {
      expect(wrapper.find('#agent-activity-filters').exists()).toBe(false);
      const toggle = () => wrapper.find('button.agent-activity__filters-toggle');
      toggle().simulate('click');
      await settle();
      toggle().simulate('click');
      toggle().simulate('click');
      await settle();

      expect(AgentActionsFetcher.fetchFilterOptions.callCount).toEqual(1);
      expect(wrapper.find('#agent-activity-filters').exists()).toBe(true);
    });

    it('narrows the list by a filter, hides the pending proposals and keeps the row open while one is set', async () => {
      fetchActions.callsFake((options) => {
        if (options.status === 'pending') {
          return Promise.resolve({ ...page(0, 0, null), actions: [{ ...read(5), status: 'pending', write: true }] });
        }
        return Promise.resolve(page(100, 25, 76));
      });
      act(() => { AgentActivityStore.close(); });
      await settle();
      act(() => { AgentActivityStore.open(); });
      await settle();
      expect(wrapper.find('PendingApprovals').exists()).toBe(true);

      wrapper.find('button.agent-activity__filters-toggle').simulate('click');
      await settle();
      act(() => { wrapper.find('AgentActivityFilters').prop('onChange')({ toolName: 'update_sample' }); });
      await settle();

      expect(logCalls().pop()).toMatchObject({ toolName: 'update_sample', beforeId: null });
      expect(wrapper.find('PendingApprovals').exists()).toBe(false);
      expect(wrapper.find('button.agent-activity__filters-toggle').hasClass('btn-primary')).toBe(true);

      wrapper.find('button.agent-activity__filters-toggle').simulate('click');
      expect(wrapper.find('#agent-activity-filters').exists()).toBe(true);
    });

    it('sends picked dates as calendar days', async () => {
      wrapper.find('button.agent-activity__filters-toggle').simulate('click');
      await settle();
      act(() => { wrapper.find('AgentActivityFilters').prop('onChange')({ from: new Date(2026, 9, 5) }); });
      await settle();

      expect(logCalls().pop()).toMatchObject({ from: '2026-10-05', to: null });
    });
  });
});
