import React from 'react';
import expect from 'expect';
import sinon from 'sinon';
import Enzyme, { mount } from 'enzyme';
import Adapter from '@wojtekmaj/enzyme-adapter-react-17';
import OauthConsent from 'src/apps/oauthConsent/OauthConsent';
import UsersFetcher from 'src/fetchers/UsersFetcher';
import CollectionsFetcher from 'src/fetchers/CollectionsFetcher';

Enzyme.configure({ adapter: new Adapter() });

const flush = () => new Promise((resolve) => { setTimeout(resolve, 0); });

const PROPS = {
  action: '/oauth/authorize',
  authenticityToken: 'csrf-token',
  params: { client_id: 'dcr_1', state: 'st4te', code_challenge: 'abc' },
  client: {
    name: 'Claude', uri: null, clientId: 'dcr_1', registration: 'dcr', redirectTo: 'claude.ai',
  },
  userName: 'Complat User1',
  maxDays: 600,
};

const hidden = (wrapper, name) => wrapper.find(`input[type="hidden"][name="${name}"]`).prop('value');

describe('OauthConsent', () => {
  beforeEach(() => {
    sinon.stub(CollectionsFetcher, 'fetchCollections').resolves({
      own: [{
        id: 13, label: 'Project', ancestry: '/', is_locked: false, position: 0,
      }],
    });
    sinon.stub(UsersFetcher, 'fetchAgentTools').resolves([]);
  });

  afterEach(() => sinon.restore());

  it('posts the request parameters and the CSRF token as hidden fields', async () => {
    const wrapper = mount(<OauthConsent {...PROPS} />);
    await flush();
    expect([hidden(wrapper, 'state'), hidden(wrapper, 'authenticity_token')]).toEqual(['st4te', 'csrf-token']);
  });

  it('sends the chosen permissions as JSON', async () => {
    const wrapper = mount(<OauthConsent {...PROPS} />);
    await flush();
    wrapper.find('input#agent-token-access-read').simulate('change');
    expect(JSON.parse(hidden(wrapper, 'agent_permissions'))).toMatchObject({
      access: 'read', collections: { mode: 'all', items: [] },
    });
  });

  it('starts from permissions sent back after a failed consent', async () => {
    const permissions = { access: 'write', write_mode: 'direct', collections: { mode: 'selected', items: [] } };
    const wrapper = mount(<OauthConsent {...PROPS} permissions={permissions} error="Select a collection" />);
    await flush();
    wrapper.update();
    expect(wrapper.find('button[value="allow"]').prop('disabled')).toBe(true);
  });

  it('offers only a way back when the user may not connect apps', () => {
    const wrapper = mount(<OauthConsent {...PROPS} blocked="Not enabled" />);
    expect(wrapper.find('button[type="submit"]').map((button) => button.prop('value'))).toEqual(['deny']);
  });
});
