import React from 'react';
import expect from 'expect';
import sinon from 'sinon';
import Enzyme, { mount } from 'enzyme';
import Adapter from '@wojtekmaj/enzyme-adapter-react-17';
import AppModal from 'src/components/common/AppModal';
import AgentTokenModal from 'src/apps/userSettings/agentToken/AgentTokenModal';
import AuthToken, { TokenList } from 'src/apps/userSettings/AuthToken';
import UIStore from 'src/stores/alt/stores/UIStore';
import UIActions from 'src/stores/alt/actions/UIActions';
import UsersFetcher from 'src/fetchers/UsersFetcher';
import CollectionsFetcher from 'src/fetchers/CollectionsFetcher';
import AgentActivityStore from 'src/components/agentActivity/agentActivityStore';

Enzyme.configure({ adapter: new Adapter() });

const flush = () => new Promise((resolve) => { setTimeout(resolve, 0); });

const OWN = [
  {
    id: 2, label: 'All', ancestry: '/', is_locked: true, position: 0,
  },
  {
    id: 13, label: 'project CU1-fuchsia', ancestry: '/', is_locked: false, position: null,
  },
  {
    id: 19, label: 'Sharing Demo', ancestry: '/', is_locked: false, position: null,
  },
  {
    id: 20, label: 'Permission Levels', ancestry: '/19/', is_locked: false, position: null,
  },
];

// A rejected fetch as UsersFetcher throws it: status plus a json() of the body.
const responseError = (status, body) => Object.assign(new Error(`${status}`), {
  status, json: () => Promise.resolve(body),
});

const TOOLS = [
  {
    name: 'create_samples', title: 'Create samples', description: 'Create 1 to 100 samples.', recommended: 'auto',
  },
  {
    name: 'update_sample', title: 'Update sample', description: 'Update a sample.', recommended: 'ask',
  },
];

const modalTitled = (wrapper, title) => wrapper.find(AppModal).filterWhere((modal) => modal.prop('title') === title);

describe('AgentTokenModal', () => {
  let wrapper;
  let onSaved;
  let onClose;

  const render = async (token = null) => {
    onSaved = sinon.spy();
    onClose = sinon.spy();
    wrapper = mount(React.createElement(AgentTokenModal, {
      show: true, token, onClose, onSaved,
    }));
    await flush();
    wrapper.update();
  };

  beforeEach(() => {
    sinon.stub(CollectionsFetcher, 'fetchCollections').resolves({ own: OWN, shared_with_me: [] });
    sinon.stub(UsersFetcher, 'fetchAgentTools').resolves(TOOLS);
  });

  afterEach(() => {
    if (wrapper) wrapper.unmount();
    wrapper = null;
    sinon.restore();
  });

  describe('creating', () => {
    it('recommends approval and lists own collections without All', async () => {
      await render();

      expect(wrapper.find('input#agent-token-approval-ask').prop('checked')).toBe(true);
      expect(wrapper.find('.agent-token-tools')).toHaveLength(0);
      expect(wrapper.find('input#agent-token-access-write').prop('checked')).toBe(true);
      expect(wrapper.find('.agent-token-tree__row').map((row) => row.find('label').first().text()))
        .toEqual(['project CU1-fuchsia', 'Sharing Demo', 'Permission Levels']);
      expect(wrapper.find('.agent-token-tree').hasClass('agent-token-tree--disabled')).toBe(true);
    });

    it('disables approval and collection creation for a read-only token instead of hiding them', async () => {
      await render();

      wrapper.find('input#agent-token-access-read').simulate('change');
      wrapper.update();

      expect(wrapper.find('input#agent-token-approval-ask').prop('disabled')).toBe(true);
      expect(wrapper.find('input#agent-token-approval-per-tool').prop('disabled')).toBe(true);
      expect(wrapper.find('input#agent-token-create-collections').prop('disabled')).toBe(true);
    });

    it('asks for the OTP, then shows the token once with the Claude Code command', async () => {
      await render();
      const create = sinon.stub(UsersFetcher, 'fetchNewAuthToken');
      create.onFirstCall().rejects(responseError(422, { otp_required: true, otp_wrong: false }));
      create.onSecondCall().resolves({ token: 'chemtoken_abc' });

      wrapper.find('input#agent-token-name').simulate('change', { target: { value: ' Claude Desktop ' } });
      modalTitled(wrapper, 'New AI agent token').prop('onPrimaryAction')();
      await flush();
      wrapper.update();

      expect(create.firstCall.args[0]).toEqual({
        name: 'Claude Desktop',
        expires_in_days: 30,
        otp_attempt: '',
        agent_permissions: {
          access: 'write',
          write_mode: 'propose',
          collections: { mode: 'all', items: [] },
          include_subcollections: true,
          include_shared: true,
          can_create_collections: false,
        },
      });
      const otpModal = modalTitled(wrapper, 'Enter One-Time Password');
      expect(otpModal.prop('show')).toBe(true);

      wrapper.find('input[name="otp_attempt"]').simulate('change', { target: { value: '123456' } });
      modalTitled(wrapper, 'Enter One-Time Password').prop('onPrimaryAction')();
      await flush();
      wrapper.update();

      expect(create.secondCall.args[0].otp_attempt).toEqual('123456');
      expect(onSaved.calledOnce).toBe(true);
      expect(wrapper.find('input#agent-token-plain').prop('value')).toEqual('chemtoken_abc');
      expect(wrapper.find('textarea#agent-token-command').prop('value'))
        .toContain("/api/v1/mcp --header 'Authorization: Bearer chemtoken_abc'");
    });

    it('sends the ticked collections with their access', async () => {
      await render();
      const create = sinon.stub(UsersFetcher, 'fetchNewAuthToken').resolves({ token: 'chemtoken_x' });

      wrapper.find('input#agent-token-mode-selected').simulate('change');
      wrapper.update();
      expect(modalTitled(wrapper, 'New AI agent token').prop('primaryActionDisabled')).toBe(true);

      wrapper.find('input#agent-collection-19').simulate('change');
      wrapper.find('input#agent-collection-13').simulate('change');
      wrapper.update();
      wrapper.find('input#agent-collection-13-read').simulate('change');
      wrapper.update();
      expect(wrapper.find('.agent-token-tree__row').at(2).text()).toContain('included');

      modalTitled(wrapper, 'New AI agent token').prop('onPrimaryAction')();
      await flush();

      expect(create.firstCall.args[0].agent_permissions.collections).toEqual({
        mode: 'selected', items: [{ id: 13, access: 'read' }, { id: 19, access: 'write' }],
      });
    });

    it('lists the write tools per tool with the recommended choice and sends every choice', async () => {
      await render();
      const create = sinon.stub(UsersFetcher, 'fetchNewAuthToken').resolves({ token: 'chemtoken_x' });

      wrapper.find('input#agent-token-approval-per-tool').simulate('change');
      wrapper.update();
      expect(wrapper.find('.agent-token-tools__row').map((row) => row.find('.fw-medium').text()))
        .toEqual(['Create samples', 'Update sample']);
      expect(wrapper.find('input#agent-tool-create_samples-auto').prop('checked')).toBe(true);
      expect(wrapper.find('input#agent-tool-update_sample-ask').prop('checked')).toBe(true);

      wrapper.find('input#agent-tool-update_sample-off').simulate('change');
      modalTitled(wrapper, 'New AI agent token').prop('onPrimaryAction')();
      await flush();

      expect(create.firstCall.args[0].agent_permissions).toMatchObject({
        write_mode: 'propose', approval: { tools: { create_samples: 'auto', update_sample: 'off' } },
      });
    });

    it('shows the reason of a refused config next to the buttons', async () => {
      await render();
      sinon.stub(UsersFetcher, 'fetchNewAuthToken')
        .rejects(responseError(400, { error: 'Agent permissions collections 2 are not accessible' }));

      modalTitled(wrapper, 'New AI agent token').prop('onPrimaryAction')();
      await flush();
      wrapper.update();

      expect(wrapper.find('.agent-token-form__footer-start [role="alert"]').text())
        .toEqual('Agent permissions collections 2 are not accessible');
    });
  });

  describe('editing', () => {
    const token = {
      id: 21,
      name: 'Claude Desktop',
      agent_permissions: {
        access: 'write',
        write_mode: 'propose',
        collections: { mode: 'selected', items: [{ id: 13, access: 'read' }] },
        include_subcollections: true,
        include_shared: true,
        can_create_collections: false,
      },
    };

    it('starts from the saved permissions and puts the changed ones', async () => {
      await render(token);
      const update = sinon.stub(UsersFetcher, 'updateAgentPermissions').resolves({ id: 21 });

      expect(wrapper.find('input#agent-collection-13').prop('checked')).toBe(true);
      wrapper.find('input#agent-token-approval-direct').simulate('change');
      modalTitled(wrapper, 'Permissions of "Claude Desktop"').prop('onPrimaryAction')();
      await flush();

      expect(update.firstCall.args).toEqual([21, { ...token.agent_permissions, write_mode: 'direct' }]);
      expect(onSaved.calledOnce).toBe(true);
      expect(onClose.calledOnce).toBe(true);
    });

    it('opens a token with per-tool choices in per-tool mode, filling missing tools from write_mode', async () => {
      const perTool = {
        ...token,
        agent_permissions: { ...token.agent_permissions, approval: { tools: { create_samples: 'auto' } } },
      };
      await render(perTool);
      const update = sinon.stub(UsersFetcher, 'updateAgentPermissions').resolves({ id: 21 });

      expect(wrapper.find('input#agent-token-approval-per-tool').prop('checked')).toBe(true);
      expect(wrapper.find('input#agent-tool-update_sample-ask').prop('checked')).toBe(true);
      modalTitled(wrapper, 'Permissions of "Claude Desktop"').prop('onPrimaryAction')();
      await flush();

      expect(update.firstCall.args[1].approval).toEqual({ tools: { create_samples: 'auto', update_sample: 'ask' } });
    });

    it('converts to a classic token only after the in-app confirmation', async () => {
      await render(token);
      const update = sinon.stub(UsersFetcher, 'updateAgentPermissions').resolves({ id: 21 });

      wrapper.find('button').filterWhere((b) => b.text() === 'Convert to classic token').simulate('click');
      wrapper.update();
      const confirm = modalTitled(wrapper, 'Convert to classic token');
      expect(confirm.prop('show')).toBe(true);
      expect(update.called).toBe(false);

      confirm.prop('onPrimaryAction')();
      await flush();

      expect(update.firstCall.args).toEqual([21, null]);
      expect(onSaved.calledOnce).toBe(true);
    });

    it('offers no conversion for a connected app', async () => {
      await render({ ...token, connected_app: { name: 'Claude' } });

      expect(wrapper.find('button').filterWhere((b) => b.text() === 'Convert to classic token')).toHaveLength(0);
    });
  });
});

describe('TokenList', () => {
  const tokens = [
    {
      id: 1, name: 'script', expires_at: 1893456000, revoked: false, is_agent_token: false, agent_permissions: null,
    },
    {
      id: 2,
      name: 'Claude Desktop',
      expires_at: 1893456000,
      revoked: false,
      is_agent_token: true,
      agent_permissions: {
        access: 'write', write_mode: 'propose', collections: { mode: 'selected', items: [{ id: 13, access: 'write' }] },
      },
      agent_collections: [{ id: 13, label: 'project CU1-fuchsia', access: 'write' }],
    },
    {
      id: 3,
      name: 'old agent',
      expires_at: 1893456000,
      revoked: true,
      is_agent_token: true,
      agent_permissions: { access: 'read', collections: { mode: 'all', items: [] } },
      agent_collections: [],
    },
  ];

  afterEach(() => sinon.restore());

  it('marks agent tokens with their scope and offers editing only on active ones', () => {
    const onEditAgentToken = sinon.spy();
    const wrapper = mount(React.createElement(TokenList, {
      tokens, onRevoke: sinon.spy(), onEditAgentToken, onReplace: sinon.spy(),
    }));
    const rows = wrapper.find('tbody tr');

    expect(rows.at(0).find('.auth-token__agent')).toHaveLength(0);
    expect(rows.at(1).find('.auth-token__agent').text())
      .toEqual('AI agentRead & write · approval required · 1 collectionActivity');
    expect(rows.at(1).find('.auth-token__agent span[title]').prop('title')).toEqual('project CU1-fuchsia: write');
    expect(rows.map((row) => row.find('.auth-token__edit-slot button').length)).toEqual([0, 1, 0]);
    expect(wrapper.find('.auth-token__edit-slot')).toHaveLength(3);

    rows.at(1).find('.auth-token__edit-slot button').simulate('click');
    expect(onEditAgentToken.calledOnceWith(tokens[1])).toBe(true);
  });

  it('lists agent tokens like any other, still revocable, when AI agent access is off', () => {
    const wrapper = mount(React.createElement(TokenList, {
      tokens, agentAccess: false, onRevoke: sinon.spy(), onEditAgentToken: sinon.spy(), onReplace: sinon.spy(),
    }));

    expect(wrapper.find('.auth-token__agent')).toHaveLength(0);
    expect(wrapper.find('.auth-token__edit-slot button')).toHaveLength(0);
    expect(wrapper.find('.auth-token__edit-slot')).toHaveLength(3);
    expect(wrapper.find('tbody tr').at(1).find('button').text()).toEqual('Revoke');
  });

  it('opens the agent activity on the calls of the token from its Activity link', () => {
    const open = sinon.stub(AgentActivityStore, 'open');
    const wrapper = mount(React.createElement(TokenList, {
      tokens, onRevoke: sinon.spy(), onEditAgentToken: sinon.spy(), onReplace: sinon.spy(),
    }));

    wrapper.find('.auth-token__agent button').first().simulate('click');

    expect(open.calledOnceWith({ apiTokenId: 2 })).toBe(true);
  });

  it('names a connected app and its last use', () => {
    const app = {
      ...tokens[1], id: 4, connected_app: { name: 'Claude', client_uri: null }, last_used_at: null,
    };
    const wrapper = mount(React.createElement(TokenList, {
      tokens: [app], onRevoke: sinon.spy(), onEditAgentToken: sinon.spy(), onReplace: sinon.spy(),
    }));

    const cell = wrapper.find('tbody td').first().text();
    expect([cell.startsWith('Connected app: Claude'), cell.endsWith('Not used yet')]).toEqual([true, true]);
  });
});

describe('TokenList replace action', () => {
  const agentToken = {
    id: 2,
    name: 'Claude Desktop',
    expires_at: 1893456000,
    revoked: false,
    is_agent_token: true,
    agent_permissions: { access: 'read', collections: { mode: 'all', items: [] } },
    agent_collections: [],
  };
  const tokens = [
    {
      id: 1, name: 'script', expires_at: 1893456000, revoked: false, is_agent_token: false, agent_permissions: null,
    },
    agentToken,
    { ...agentToken, id: 3, name: 'old agent', revoked: true },
    { ...agentToken, id: 4, name: 'Claude', connected_app: { name: 'Claude', client_uri: null } },
  ];
  const slotButtons = (row) => row.find('.auth-token__replace-slot button');

  afterEach(() => sinon.restore());

  it('offers Replace on an active agent token only, in a slot every row has', () => {
    const wrapper = mount(React.createElement(TokenList, {
      tokens, onRevoke: sinon.spy(), onEditAgentToken: sinon.spy(), onReplace: sinon.spy(),
    }));
    const rows = wrapper.find('tbody tr');

    expect(rows.map((row) => slotButtons(row).length)).toEqual([0, 1, 0, 0]);
    expect(wrapper.find('.auth-token__replace-slot')).toHaveLength(4);
    expect(slotButtons(rows.at(1)).text()).toEqual('Replace');
  });

  it('puts Edit permissions, Replace and Revoke in that order', () => {
    const wrapper = mount(React.createElement(TokenList, {
      tokens: [agentToken], onRevoke: sinon.spy(), onEditAgentToken: sinon.spy(), onReplace: sinon.spy(),
    }));

    expect(wrapper.find('.auth-token__actions button').map((button) => button.text()))
      .toEqual(['Edit permissions', 'Replace', 'Revoke']);
  });

  it('hands the token to onReplace when Replace is clicked', () => {
    const onReplace = sinon.spy();
    const wrapper = mount(React.createElement(TokenList, {
      tokens, onRevoke: sinon.spy(), onEditAgentToken: sinon.spy(), onReplace,
    }));

    slotButtons(wrapper.find('tbody tr').at(1)).simulate('click');

    expect(onReplace.calledOnceWith(tokens[1])).toBe(true);
  });

  it('offers no Replace when AI agent access is off', () => {
    const wrapper = mount(React.createElement(TokenList, {
      tokens, agentAccess: false, onRevoke: sinon.spy(), onEditAgentToken: sinon.spy(), onReplace: sinon.spy(),
    }));

    expect(wrapper.find('.auth-token__replace-slot button')).toHaveLength(0);
    expect(wrapper.find('.auth-token__replace-slot')).toHaveLength(4);
  });

  it('keeps the rows apart when a replaced token and its successor share name and expiry', () => {
    const replaced = [
      { ...agentToken, revoked: true },
      { ...agentToken, id: 5 },
    ];
    const error = sinon.stub(console, 'error');
    const wrapper = mount(React.createElement(TokenList, {
      tokens: replaced, onRevoke: sinon.spy(), onEditAgentToken: sinon.spy(), onReplace: sinon.spy(),
    }));

    expect(wrapper.find('tbody tr')).toHaveLength(2);
    expect(error.calledWithMatch(/same key/)).toBe(false);
  });
});

describe('AuthToken and the agentAccess matrice', () => {
  // agentAccess is matrice 1, so bit 1 of the user's matrix switches it on.
  const ON = 2;
  const OFF = 0;
  const currentUser = (matrix) => ({ otp_required_for_login: true, tokens: [], matrix });
  let initialize;

  const mountWith = (matrices, matrix) => {
    sinon.stub(UIStore, 'getState').returns({ matrices });
    sinon.stub(UIStore, 'listen');
    sinon.stub(UIStore, 'unlisten');
    initialize = sinon.stub(UIActions, 'initialize');
    return mount(React.createElement(AuthToken, { currentUser: currentUser(matrix) }));
  };
  const buttons = (wrapper) => wrapper.find('.card-body .col-4 button').map((button) => button.text());

  afterEach(() => sinon.restore());

  it('offers AI agent tokens when an administrator enabled the matrice for the user', () => {
    const wrapper = mountWith({ agentAccess: 1 }, ON);

    expect(buttons(wrapper)).toEqual(['New Auth token', 'New AI agent token']);
    expect(wrapper.text()).toContain('create an AI agent token');
    expect(initialize.called).toBe(false);
  });

  it('says in one line that an administrator can enable AI agent access when it is off', () => {
    const wrapper = mountWith({ agentAccess: 1 }, OFF);

    expect(buttons(wrapper)).toEqual(['New Auth token']);
    expect(wrapper.find('.card-body p.text-body-secondary').first().text())
      .toEqual('AI agent tokens are not enabled for your account. An administrator can enable AI agent access.');
    expect(wrapper.text()).not.toContain('AI agent activity');
  });

  it('loads the matrice ids on pages that have not loaded them yet', () => {
    const wrapper = mountWith({}, ON);

    expect(initialize.calledOnce).toBe(true);
    expect(buttons(wrapper)).toEqual(['New Auth token']);
  });
});
