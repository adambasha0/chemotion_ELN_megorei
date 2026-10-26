import React from 'react';
import expect from 'expect';
import sinon from 'sinon';
import Enzyme, { mount } from 'enzyme';
import Adapter from '@wojtekmaj/enzyme-adapter-react-17';
import AppModal from 'src/components/common/AppModal';
import AgentActionRow from 'src/components/agentActivity/AgentActionRow';
import ProposalCard from 'src/components/agentActivity/ProposalCard';
import PendingApprovals from 'src/components/agentActivity/PendingApprovals';
import { RejectDialog } from 'src/components/agentActivity/AgentActivityDialogs';
import AgentActionsFetcher from 'src/fetchers/AgentActionsFetcher';

Enzyme.configure({ adapter: new Adapter() });

const inAWeek = new Date(Date.now() + 7 * 24 * 3600 * 1000).toISOString();

const proposal = (overrides = {}) => ({
  id: 50,
  tool_name: 'create_samples',
  write: true,
  status: 'pending',
  review_state: 'unreviewed',
  created_at: new Date().toISOString(),
  expires_at: inAWeek,
  agent_session_id: 's-1',
  arguments: { collection_id: 53, samples: [{ smiles: 'CCO', name: 'Ethanol' }] },
  result_summary: null,
  error: null,
  changes: [],
  revert_report: null,
  proposal_preview: {
    result: {
      created: 1,
      samples: [{
        id: 9001, short_label: 'CU1-90', name: 'Ethanol', molecule: { sum_formula: 'C2H6O' },
        target_amount: { value: 2, unit: 'g' },
      }],
    },
    changes: [{ type: 'Sample', id: 9001, action: 'created', label: 'CU1-90', collection_id: 53 }],
  },
  ...overrides,
});

const mountCard = (action, handlers = {}) => mount(React.createElement(ProposalCard, {
  action,
  onApprove: handlers.onApprove || sinon.spy(),
  onReject: handlers.onReject || sinon.spy(),
  onOpenElement: handlers.onOpenElement || sinon.spy(),
}));

const slotButtons = (wrapper) => wrapper.find('.agent-action__slot button').map((b) => b.text());

describe('ProposalCard', () => {
  it('previews the record that would be created, without a link to the not yet existing record', () => {
    const wrapper = mountCard(proposal());

    expect(wrapper.find('.agent-proposal__item').text()).toEqual('Create Sample EthanolC2H6O · 2 g');
    expect(wrapper.find('.agent-proposal__item a')).toHaveLength(0);
    expect(wrapper.find('.agent-action__state').text()).toEqual('Expires in 7 days');
  });

  it('calls back with the action on Approve and Reject', () => {
    const onApprove = sinon.spy();
    const onReject = sinon.spy();
    const action = proposal();
    const wrapper = mountCard(action, { onApprove, onReject });

    expect(slotButtons(wrapper)).toEqual(['Reject', 'Approve']);
    wrapper.find('.agent-action__slot button').at(0).simulate('click');
    wrapper.find('.agent-action__slot button').at(1).simulate('click');

    expect(onReject.calledOnceWith(action)).toBe(true);
    expect(onApprove.calledOnceWith(action)).toBe(true);
  });

  it('greys out an expired proposal and keeps its empty button slots', () => {
    const wrapper = mountCard(proposal({ status: 'expired' }));

    expect(wrapper.find('.agent-action').hasClass('agent-action--muted')).toBe(true);
    expect(wrapper.find('.agent-action__slot')).toHaveLength(2);
    expect(slotButtons(wrapper)).toEqual([]);
    expect(wrapper.find('.agent-action__state').text()).toEqual('Expired');
  });

  it('links an existing record the proposal would update', () => {
    const onOpenElement = sinon.spy();
    const wrapper = mountCard(proposal({
      tool_name: 'update_sample',
      arguments: { id: 7834, location: 'Shelf 2' },
      proposal_preview: {
        result: { id: 7834, type: 'sample' },
        changes: [{ type: 'Sample', id: 7834, action: 'updated', label: 'CU1-77', collection_id: 53 }],
      },
    }), { onOpenElement });

    const link = wrapper.find('.agent-proposal__item a');
    expect(link.prop('href')).toEqual('/mydb/collection/53/sample/7834');
    expect(wrapper.find('.agent-proposal__facts').text()).toEqual('location: Shelf 2');
    link.simulate('click');
    expect(onOpenElement.calledOnce).toBe(true);
  });

  it('shows what the approved call changed in place of the preview', () => {
    const wrapper = mountCard(proposal({
      status: 'succeeded',
      review_state: 'accepted',
      changes: [{ type: 'Sample', id: 9100, action: 'created', label: 'CU1-91', collection_id: 53 }],
    }));

    expect(wrapper.find('.agent-action__state').text()).toEqual('Approved');
    expect(wrapper.find('.agent-proposal__body a').prop('href')).toEqual('/mydb/collection/53/sample/9100');
    expect(slotButtons(wrapper)).toEqual([]);
  });

  it('shows the reason of a rejection', () => {
    const wrapper = mountCard(proposal({ status: 'rejected', rejection_reason: 'wrong solvent' }));

    expect(wrapper.find('.agent-proposal__body').text()).toContain('Rejected: wrong solvent');
  });

  it('labels the preview as not saved in Details', () => {
    const wrapper = mountCard(proposal());

    wrapper.find('button[aria-expanded]').simulate('click');

    expect(wrapper.find('.agent-action__details-title').at(1).text()).toEqual('Preview (nothing saved yet)');
  });

  describe('Always allow', () => {
    const allowable = (overrides = {}) => proposal({ tool_title: 'Create samples', can_always_allow: true, ...overrides });
    const mountWith = (action, onAlwaysAllow) => mount(React.createElement(ProposalCard, {
      action, onApprove: sinon.spy(), onAlwaysAllow, onReject: sinon.spy(), onOpenElement: sinon.spy(),
    }));
    const alwaysButton = (wrapper) => wrapper.find('button.agent-proposal__always');

    it('is offered only when the token can still be set to auto', () => {
      expect(alwaysButton(mountWith(allowable(), sinon.spy())).text()).toEqual('Always allow Create samples');
      expect(alwaysButton(mountWith(allowable({ can_always_allow: false }), sinon.spy()))).toHaveLength(0);
      expect(alwaysButton(mountWith(allowable(), null))).toHaveLength(0);
      expect(alwaysButton(mountWith(allowable({ status: 'succeeded' }), sinon.spy()))).toHaveLength(0);
    });

    it('approves through onAlwaysAllow and then says where to change it', async () => {
      const action = allowable();
      const onAlwaysAllow = sinon.stub().resolves(true);
      const wrapper = mountWith(action, onAlwaysAllow);

      alwaysButton(wrapper).simulate('click');
      await new Promise((resolve) => { setTimeout(resolve, 0); });
      wrapper.setProps({ action: { ...action, status: 'succeeded', can_always_allow: undefined } });
      wrapper.update();

      expect(onAlwaysAllow.calledOnceWith(action)).toBe(true);
      expect(wrapper.text()).toContain('Create samples now runs without asking.');
      expect(slotButtons(wrapper)).toEqual([]);
    });

    it('says nothing when the server did not set it', async () => {
      const wrapper = mountWith(allowable(), sinon.stub().resolves(undefined));
      alwaysButton(wrapper).simulate('click');
      await new Promise((resolve) => { setTimeout(resolve, 0); });
      wrapper.update();
      expect(wrapper.text()).not.toContain('now runs without asking');
    });
  });
});

describe('ProposalCard with a list preview', () => {
  const flush = () => new Promise((resolve) => { setTimeout(resolve, 0); });
  const created = (id) => ({
    type: 'Sample', id, action: 'created', label: `CU1-${id}`, collection_id: 53,
  });
  const changes = (count) => Array.from({ length: count }, (_, index) => created(index + 1));
  const listed = proposal({ proposal_preview: { result: {}, changes: changes(10), changes_total: 14 } });
  let fetchStub;

  beforeEach(() => {
    fetchStub = sinon.stub(AgentActionsFetcher, 'fetchAction')
      .resolves(proposal({ proposal_preview: { result: {}, changes: changes(14) } }));
  });

  afterEach(() => {
    fetchStub.restore();
  });

  it('counts the proposed changes the list left out and loads them all on +more', async () => {
    const wrapper = mountCard(listed);
    const more = () => wrapper.find('.agent-proposal__body button').filterWhere((b) => b.text().startsWith('+'));

    expect(wrapper.find('.agent-proposal__item')).toHaveLength(5);
    expect(more().text()).toEqual('+9 more');
    more().simulate('click');
    expect(wrapper.find('.agent-proposal__body').text()).toContain('Loading 4 more…');
    await flush();
    wrapper.update();

    expect(fetchStub.calledOnceWithExactly(50)).toBe(true);
    expect(wrapper.find('.agent-proposal__item')).toHaveLength(14);
    expect(more()).toHaveLength(0);
  });

  it('shows the first changes without a request while nothing is asked for', () => {
    mountCard(listed);

    expect(fetchStub.called).toBe(false);
  });
});

describe('PendingApprovals', () => {
  const mountSection = (actions, onApproveAll = sinon.spy()) => mount(React.createElement(PendingApprovals, {
    actions,
    sessions: [{ id: 's-1', client_name: 'Claude Code', client_version: '2.1' }],
    busy: false,
    onApprove: sinon.spy(),
    onReject: sinon.spy(),
    onApproveAll,
    onOpenElement: sinon.spy(),
  }));

  it('offers Approve all for a session with several open proposals and counts only those', () => {
    const onApproveAll = sinon.spy();
    const wrapper = mountSection([
      proposal({ id: 52 }), proposal({ id: 51 }), proposal({ id: 50, status: 'expired' }),
    ], onApproveAll);

    expect(wrapper.find('.agent-activity__heading .badge').text()).toEqual('2');
    const approveAll = wrapper.find('.agent-session__head button');
    expect(approveAll.text()).toEqual('Approve all (2)');
    approveAll.simulate('click');
    expect(onApproveAll.firstCall.args[0]).toMatchObject({ count: 2, session: { id: 's-1' } });
  });

  it('calls a section of expired proposals only by what it is', () => {
    const wrapper = mountSection([proposal({ status: 'expired' })]);

    expect(wrapper.find('.agent-activity__heading').text()).toEqual('Expired proposals');
  });

  it('keeps its heading once every proposal is decided', () => {
    const wrapper = mountSection([proposal({ status: 'rejected' }), proposal({ id: 51, status: 'expired' })]);

    expect(wrapper.find('.agent-activity__heading').text()).toEqual('Pending approval');
  });

  it('leaves Approve all out when one proposal is open', () => {
    const wrapper = mountSection([proposal()]);

    expect(wrapper.find('.agent-session__head button')).toHaveLength(0);
  });
});

describe('RejectDialog', () => {
  it('hands the typed reason to onAnswer', () => {
    const onAnswer = sinon.spy();
    const wrapper = mount(React.createElement(RejectDialog, { action: proposal(), onAnswer }));

    wrapper.find('textarea').simulate('change', { target: { value: 'use dried toluene' } });
    wrapper.find(AppModal).prop('onPrimaryAction')();

    expect(onAnswer.calledOnceWith(true, 'use dried toluene')).toBe(true);
    wrapper.unmount();
  });

  it('answers false on cancel', () => {
    const onAnswer = sinon.spy();
    const wrapper = mount(React.createElement(RejectDialog, { action: proposal(), onAnswer }));

    wrapper.find(AppModal).prop('onHide')();

    expect(onAnswer.calledOnceWith(false, '')).toBe(true);
    wrapper.unmount();
  });
});

describe('AgentActionRow with proposal statuses', () => {
  const mountRow = (action) => mount(React.createElement(AgentActionRow, {
    action, onAccept: sinon.spy(), onRevert: sinon.spy(), onOpenElement: sinon.spy(),
  }));

  it('says a pending action waits for approval and offers no review buttons', () => {
    const wrapper = mountRow(proposal());

    expect(wrapper.find('.agent-action__summary').text()).toContain('waiting for your approval');
    expect(wrapper.find('.agent-action__slot button')).toHaveLength(0);
    expect(wrapper.find('.agent-action__state').text()).toEqual('Pending');
  });

  it('names the collection of an added_to_collection change and links the element there', () => {
    const wrapper = mountRow(proposal({
      tool_name: 'add_elements_to_collection',
      status: 'succeeded',
      proposal_preview: null,
      changes: [{
        type: 'Sample', id: 7834, action: 'added_to_collection', label: 'CU1-77', collection_id: 60,
        collection_label: 'Project X',
      }],
    }));

    expect(wrapper.find('.agent-action__summary').text()).toContain('Added Sample CU1-77 to Project X');
    expect(wrapper.find('.agent-action__summary a').prop('href')).toEqual('/mydb/collection/60/sample/7834');
  });
});
