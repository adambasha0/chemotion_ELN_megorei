import React from 'react';
import Module from 'module';
import path from 'path';
import expect from 'expect';
import sinon from 'sinon';
import Enzyme, { mount } from 'enzyme';
import Adapter from '@wojtekmaj/enzyme-adapter-react-17';
// The glue hands the package ELN's host pieces, as the application pack does.
import 'src/apps/agentUi';
import AppModal from 'src/components/common/AppModal';
import AuthToken, { TokenList } from 'src/apps/userSettings/AuthToken';
import UIStore from 'src/stores/alt/stores/UIStore';
import UIActions from 'src/stores/alt/actions/UIActions';

Enzyme.configure({ adapter: new Adapter() });

const flush = () => new Promise((resolve) => { setTimeout(resolve, 0); });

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

  it('opens the package\'s agent token dialog in ELN\'s AppModal', async () => {
    sinon.stub(global, 'fetch').resolves(new Response('{}', { status: 200 }));
    const wrapper = mountWith({ agentAccess: 1 }, ON);

    wrapper.find('.card-body .col-4 button').filterWhere((b) => b.text() === 'New AI agent token').simulate('click');
    await flush();
    wrapper.update();

    const shown = wrapper.find(AppModal).filterWhere((modal) => modal.prop('show'));
    expect(shown.map((modal) => modal.prop('title'))).toEqual(['New AI agent token']);
    expect(document.querySelectorAll('.app-modal').length).toBeGreaterThan(0);
    wrapper.unmount();
  });
});

describe('TokenList', () => {
  const agentToken = {
    id: 2,
    name: 'Claude Desktop',
    expires_at: 1893456000,
    revoked: false,
    is_agent_token: true,
    agent_permissions: { access: 'read', collections: { mode: 'all', items: [] } },
    agent_collections: [],
  };
  const agentUi = {
    tokenInfo: (token) => token.name,
    tokenActions: (token, revoke) => revoke,
  };

  afterEach(() => sinon.restore());

  it('keeps the rows apart when a replaced token and its successor share name and expiry', () => {
    const replaced = [
      { ...agentToken, revoked: true },
      { ...agentToken, id: 5 },
    ];
    const error = sinon.stub(console, 'error');
    const wrapper = mount(React.createElement(TokenList, {
      tokens: replaced, agentUi, onRevoke: sinon.spy(),
    }));

    expect(wrapper.find('tbody tr')).toHaveLength(2);
    expect(error.calledWithMatch(/same key/)).toBe(false);
  });
});

describe('the agent UI package', () => {
  // A second copy of either would break hooks and contexts in the package's components.
  // Resolved as the package's own code asks, so a linked checkout's node_modules counts too.
  it('shares React and react-bootstrap with ELN', () => {
    const entry = require.resolve('@complat/chemotion-mcp-ui');
    const fromPackage = { id: entry, filename: entry, paths: Module._nodeModulePaths(path.dirname(entry)) };
    ['react', 'react-dom', 'react-bootstrap'].forEach((name) => {
      expect(Module._resolveFilename(name, fromPackage)).toEqual(require.resolve(name));
    });
  });
});
