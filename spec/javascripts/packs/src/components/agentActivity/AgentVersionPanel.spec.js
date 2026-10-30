import React from 'react';
import expect from 'expect';
import sinon from 'sinon';
import Enzyme, { mount } from 'enzyme';
import Adapter from '@wojtekmaj/enzyme-adapter-react-17';
import AppModal from 'src/components/common/AppModal';
import AgentVersionPanel from 'src/components/agentActivity/AgentVersionPanel';
import AgentVersionBadge from 'src/components/agentActivity/AgentVersionBadge';
import AgentActionRow from 'src/components/agentActivity/AgentActionRow';
import AgentActionsFetcher from 'src/fetchers/AgentActionsFetcher';
import AgentActivityStore from 'src/components/agentActivity/agentActivityStore';
import HistoryVersion from 'src/models/HistoryVersion';
import {
  agentVersionFacts, isAgentRevertVersion, isAgentVersion, reportHeadline, reportSummary,
} from 'src/components/agentActivity/agentActivityUtils';

Enzyme.configure({ adapter: new Adapter() });

const flush = () => new Promise((resolve) => { setTimeout(resolve, 0); });

const version = (overrides = {}) => new HistoryVersion({
  id: 4,
  time: '2026-10-26T10:36:18.273Z',
  user: 'User1 Complat',
  changes: [],
  source: 'mcp',
  agent_action_id: 90,
  client: 'Claude Code',
  ...overrides,
});

const action = {
  id: 90,
  tool_name: 'create_reaction',
  write: true,
  status: 'succeeded',
  review_state: 'unreviewed',
  created_at: '2026-10-26T10:36:18.000Z',
  revert_report: null,
  changes: [
    { type: 'Reaction', id: 5, action: 'created', label: 'CU1-R5', collection_id: 53 },
    { type: 'Sample', id: 7834, action: 'updated', label: 'CU1-6528', collection_id: 53 },
    { type: 'Sample', id: 7900, action: 'created', label: 'CU1-6540', collection_id: 53 },
  ],
};

describe('History entries of AI agents', () => {
  it('HistoryVersion reads the agent fields and leaves missing ones null', () => {
    const full = version({
      agent_tool: 'update_sample',
      agent_session_id: 's-1',
      agent_review_state: 'accepted',
      approved_by: 'User1 Complat',
    });
    expect(full).toMatchObject({
      agentTool: 'update_sample', agentSessionId: 's-1', agentReviewState: 'accepted', approvedBy: 'User1 Complat',
    });
    expect(version()).toMatchObject({ agentTool: null, agentReviewState: null, approvedBy: null });
  });

  it('tells agent changes and agent reverts apart from ordinary versions', () => {
    expect(isAgentVersion(version())).toBe(true);
    expect(isAgentRevertVersion(version({ source: 'agent_revert' }))).toBe(true);
    expect(isAgentVersion(version({ source: null }))).toBe(false);
    expect(isAgentVersion(undefined)).toBe(false);
  });

  it('names client, tool and review state, leaving out what the backend does not send', () => {
    expect(agentVersionFacts(version({ agent_tool: 'update_sample', agent_review_state: 'partially_reverted' })))
      .toEqual('Claude Code · update_sample · Partly reverted');
    expect(agentVersionFacts(version())).toEqual('Claude Code');
  });

  it('counts only revert-run entries, not History reverts appended to the report', () => {
    const report = [
      { type: 'Sample', id: 1, outcome: 'reverted' },
      { via: 'history', user_id: 2, at: '2026-10-26T11:00:00Z' },
    ];
    expect(reportSummary(report)).toMatchObject({ reverted: 1, total: 1 });
    expect(reportHeadline(report)).toEqual('Reverted 1 of 1 change');
  });

  it('notes a History revert in the activity row report', () => {
    const wrapper = mount(React.createElement(AgentActionRow, {
      action: {
        ...action, review_state: 'partially_reverted', revert_report: [{ via: 'history', user_id: 2, at: null }],
      },
      onAccept: sinon.spy(),
      onRevert: sinon.spy(),
      onOpenElement: sinon.spy(),
    }));

    expect(wrapper.find('.agent-action__report').text()).toEqual("Changed back in a record's History");
  });

  describe('AgentVersionBadge', () => {
    afterEach(() => sinon.restore());

    it('marks an agent revert and an approval', () => {
      const wrapper = mount(React.createElement(AgentVersionBadge, {
        value: 'User1 Complat', data: version({ source: 'agent_revert', approved_by: 'User1 Complat' }),
      }));

      expect(wrapper.find('.badge').map((badge) => badge.text()))
        .toEqual(['Agent change reverted', 'Approved by User1 Complat']);
    });

    it('opens the activity view on the action of an agent revert too', () => {
      const open = sinon.stub(AgentActivityStore, 'open');
      const wrapper = mount(React.createElement(AgentVersionBadge, {
        value: 'User1 Complat', data: version({ source: 'agent_revert' }),
      }));

      wrapper.find('button.badge').simulate('click');

      expect(open.calledOnceWith({ actionId: 90 })).toBe(true);
    });
  });

  describe('AgentVersionPanel', () => {
    let wrapper;

    const render = async (props) => {
      wrapper = mount(React.createElement(AgentVersionPanel, { onReverted: sinon.spy(), ...props }));
      await flush();
      wrapper.update();
    };

    afterEach(() => {
      if (wrapper) wrapper.unmount();
      wrapper = null;
      sinon.restore();
    });

    it('shows the current review state and that a revert covers every record of the call', async () => {
      sinon.stub(AgentActionsFetcher, 'fetchAction').resolves(action);
      await render({ version: version() });

      expect(wrapper.find('.agent-version-panel__facts').text()).toEqual('AI agentClaude CodeUnreviewed');
      expect(wrapper.find('.agent-version-panel__note').text()).toContain('3 record changes, not only this entry');
      expect(wrapper.find('.agent-version-panel__actions button').map((b) => b.text()))
        .toEqual(['View agent action', 'Revert agent action']);
    });

    it('confirms with every record the action changed, then reverts, reloads and reports inline', async () => {
      sinon.stub(AgentActionsFetcher, 'fetchAction').resolves(action);
      const report = [
        { type: 'Sample', id: 7900, action: 'created', outcome: 'reverted' },
        { type: 'Sample', id: 7834, action: 'updated', outcome: 'conflict', message: 'changed since' },
        { type: 'Reaction', id: 5, action: 'created', outcome: 'reverted' },
      ];
      const revert = sinon.stub(AgentActionsFetcher, 'revert')
        .resolves({ agent_action: { ...action, review_state: 'partially_reverted' }, report });
      const counts = sinon.stub(AgentActivityStore, 'refreshCounts').resolves(0);
      const onReverted = sinon.spy();
      await render({ version: version(), onReverted });

      wrapper.find('button').filterWhere((b) => b.text() === 'Revert agent action').simulate('click');
      wrapper.update();
      const confirm = wrapper.find(AppModal);
      expect(confirm.prop('show')).toBe(true);
      expect(confirm.find('li').map((li) => li.text())).toEqual([
        'Sample CU1-6540 is deleted',
        'Sample CU1-6528 goes back to its state before this call',
        'Reaction CU1-R5 is deleted',
      ]);

      confirm.prop('onPrimaryAction')();
      await flush();
      wrapper.update();

      expect(revert.calledOnceWith(90)).toBe(true);
      expect(onReverted.calledOnce).toBe(true);
      expect(counts.calledOnce).toBe(true);
      expect(wrapper.find('.agent-action__report').text()).toContain('Reverted 2 of 3 changes · 1 conflict');
      expect(wrapper.find('.agent-version-panel__facts').text()).toContain('Partly reverted');
    });

    it('offers no revert for an action of another user and says why', async () => {
      sinon.stub(AgentActionsFetcher, 'fetchAction').rejects(Object.assign(new Error('Not found'), { status: 404 }));
      await render({ version: version() });

      expect(wrapper.find('.agent-version-panel__actions button')).toHaveLength(0);
      expect(wrapper.find('.agent-version-panel__note').text()).toContain("another user's agent token");
    });

    it('has no link to all agent changes without a record', async () => {
      sinon.stub(AgentActionsFetcher, 'fetchAction').resolves(action);
      await render({ version: version() });

      expect(wrapper.find('.agent-version-panel__actions button').map((b) => b.text()))
        .toEqual(['View agent action', 'Revert agent action']);
    });

    it('links to all agent changes to the record and opens the activity on it', async () => {
      sinon.stub(AgentActionsFetcher, 'fetchAction').resolves(action);
      const open = sinon.stub(AgentActivityStore, 'open');
      const element = { type: 'research_plan', id: 12, label: 'Plan A' };
      await render({ version: version(), element });
      const buttons = wrapper.find('.agent-version-panel__actions button');

      expect(buttons.map((b) => b.text()))
        .toEqual(['All agent changes to this research plan', 'View agent action', 'Revert agent action']);
      buttons.first().simulate('click');

      expect(open.calledOnceWith({ element })).toBe(true);
    });

    it('offers only View agent action on an agent revert entry', async () => {
      sinon.stub(AgentActionsFetcher, 'fetchAction').resolves({ ...action, review_state: 'reverted' });
      await render({ version: version({ source: 'agent_revert' }) });

      expect(wrapper.find('.agent-version-panel__facts').text())
        .toEqual('Agent change revertedUndid the change of an AI agent action');
      expect(wrapper.find('.agent-version-panel__actions button').map((b) => b.text())).toEqual(['View agent action']);
    });
  });
});
