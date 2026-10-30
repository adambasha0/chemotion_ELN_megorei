import React from 'react';
import expect from 'expect';
import sinon from 'sinon';
import Enzyme, { mount } from 'enzyme';
import Adapter from '@wojtekmaj/enzyme-adapter-react-17';
import AppModal from 'src/components/common/AppModal';
import ReplaceTokenModal from 'src/apps/userSettings/agentToken/ReplaceTokenModal';
import UsersFetcher from 'src/fetchers/UsersFetcher';

Enzyme.configure({ adapter: new Adapter() });

const flush = () => new Promise((resolve) => { setTimeout(resolve, 0); });

// A rejected fetch as UsersFetcher throws it: status plus a json() of the body.
const responseError = (status, body) => Object.assign(new Error(`${status}`), {
  status, json: () => (body === undefined ? Promise.reject(new Error('no body')) : Promise.resolve(body)),
});

const TOKEN = { id: 21, name: 'Claude Desktop' };

const modalTitled = (wrapper, title) => wrapper.find(AppModal).filterWhere((modal) => modal.prop('title') === title);
const buttonLabelled = (wrapper, label) => wrapper.find('button').filterWhere((button) => button.text() === label);

describe('ReplaceTokenModal', () => {
  let wrapper;
  let onReplaced;
  let onClose;
  let replace;

  const render = () => {
    onReplaced = sinon.spy();
    onClose = sinon.spy();
    wrapper = mount(React.createElement(ReplaceTokenModal, {
      show: true, token: TOKEN, onClose, onReplaced,
    }));
  };

  const clickReplace = async () => {
    buttonLabelled(wrapper, 'Replace token').simulate('click');
    await flush();
    wrapper.update();
  };

  beforeEach(() => {
    replace = sinon.stub(UsersFetcher, 'fetchReplaceAuthToken');
  });

  afterEach(() => {
    if (wrapper) wrapper.unmount();
    wrapper = null;
    sinon.restore();
  });

  it('explains the replacement and sends nothing until Replace token is clicked', () => {
    render();

    expect(wrapper.find(AppModal).first().prop('title')).toEqual('Replace "Claude Desktop"');
    expect(wrapper.find('.modal-body').text()).toEqual(
      'A new secret is made with the same name, permissions and expiry. The current secret stops working at once. '
      + "The new token keeps this token's AI agent activity.",
    );
    expect(wrapper.find('.modal-footer button').map((button) => button.text())).toEqual(['Cancel', 'Replace token']);
    expect(buttonLabelled(wrapper, 'Replace token').prop('disabled')).toBe(false);
    expect(replace.called).toBe(false);
  });

  it('closes with Cancel without replacing', () => {
    render();

    buttonLabelled(wrapper, 'Cancel').simulate('click');

    expect(onClose.calledOnce).toBe(true);
    expect(replace.called).toBe(false);
  });

  it('shows the new secret once, reloads the list and closes with Done', async () => {
    replace.resolves({ token: 'chemtoken_new', id: 22 });
    render();

    await clickReplace();

    expect(replace.calledOnceWith(21, '')).toBe(true);
    expect(onReplaced.calledOnce).toBe(true);
    expect(wrapper.find('input#agent-token-plain').prop('value')).toEqual('chemtoken_new');
    expect(wrapper.find('textarea#agent-token-command').prop('value')).toContain('Bearer chemtoken_new');
    expect(buttonLabelled(wrapper, 'Replace token')).toHaveLength(0);
    expect(wrapper.find('.modal-footer button').map((button) => button.text())).toEqual(['Done']);

    buttonLabelled(wrapper, 'Done').simulate('click');
    expect(onClose.calledOnce).toBe(true);
  });

  it('asks for the one-time password and retries with the code', async () => {
    replace.onFirstCall().rejects(responseError(422, { error: 'OTP Missing', otp_required: true, otp_wrong: false }));
    replace.onSecondCall().resolves({ token: 'chemtoken_new', id: 22 });
    render();

    await clickReplace();

    expect(modalTitled(wrapper, 'Enter One-Time Password').prop('show')).toBe(true);
    expect(wrapper.find('.alert-danger')).toHaveLength(0);
    expect(onReplaced.called).toBe(false);

    wrapper.find('input[name="otp_attempt"]').simulate('change', { target: { value: '123456' } });
    modalTitled(wrapper, 'Enter One-Time Password').prop('onPrimaryAction')();
    await flush();
    wrapper.update();

    expect(replace.callCount).toEqual(2);
    expect(replace.secondCall.args).toEqual([21, '123456']);
    expect(onReplaced.calledOnce).toBe(true);
    expect(modalTitled(wrapper, 'Enter One-Time Password').prop('show')).toBe(false);
    expect(wrapper.find('input#agent-token-plain').prop('value')).toEqual('chemtoken_new');
  });

  it('keeps the one-time password prompt open with the wrong-code message after a wrong code', async () => {
    replace.onFirstCall().rejects(responseError(422, { error: 'OTP Missing', otp_required: true, otp_wrong: false }));
    replace.onSecondCall().rejects(responseError(422, { error: 'OTP Missing', otp_required: true, otp_wrong: true }));
    render();

    await clickReplace();
    wrapper.find('input[name="otp_attempt"]').simulate('change', { target: { value: '000000' } });
    modalTitled(wrapper, 'Enter One-Time Password').prop('onPrimaryAction')();
    await flush();
    wrapper.update();

    const otpModal = modalTitled(wrapper, 'Enter One-Time Password');
    expect(otpModal.prop('show')).toBe(true);
    expect(otpModal.text()).toContain('Wrong Password! Please try again.');
    expect(onReplaced.called).toBe(false);
  });

  it('shows the error of a refused replacement and stays on the first step', async () => {
    replace.rejects(responseError(409, { error: 'Token is already revoked' }));
    render();

    await clickReplace();

    expect(wrapper.find('.modal-footer .alert-danger').text()).toEqual('Token is already revoked');
    expect(wrapper.find(AppModal).first().prop('title')).toEqual('Replace "Claude Desktop"');
    expect(wrapper.find('input#agent-token-plain')).toHaveLength(0);
    expect(buttonLabelled(wrapper, 'Replace token').prop('disabled')).toBe(false);
    expect(onReplaced.called).toBe(false);
    expect(modalTitled(wrapper, 'Enter One-Time Password').prop('show')).toBe(false);
  });

  it('names a generic problem when the error has no message', async () => {
    replace.rejects(new Error('Failed to fetch'));
    render();

    await clickReplace();

    expect(wrapper.find('.modal-footer .alert-danger').text()).toEqual('Could not replace the token');
  });

  it('clears the error and tries again on the next click', async () => {
    replace.onFirstCall().rejects(responseError(500, undefined));
    replace.onSecondCall().resolves({ token: 'chemtoken_new', id: 22 });
    render();

    await clickReplace();
    expect(wrapper.find('.alert-danger').text()).toEqual('Could not replace the token');

    await clickReplace();

    expect(wrapper.find('.alert-danger')).toHaveLength(0);
    expect(wrapper.find('input#agent-token-plain').prop('value')).toEqual('chemtoken_new');
  });

  it('disables Replace token and ignores a close request while the request runs', async () => {
    let finish;
    replace.returns(new Promise((resolve) => { finish = resolve; }));
    render();

    buttonLabelled(wrapper, 'Replace token').simulate('click');
    wrapper.update();

    expect(buttonLabelled(wrapper, 'Replace token').prop('disabled')).toBe(true);
    wrapper.find(AppModal).first().prop('onHide')();
    expect(onClose.called).toBe(false);

    finish({ token: 'chemtoken_new', id: 22 });
    await flush();
    wrapper.update();

    expect(wrapper.find('input#agent-token-plain').prop('value')).toEqual('chemtoken_new');
  });
});
