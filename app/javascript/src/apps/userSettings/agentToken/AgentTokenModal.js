import React, { useEffect, useRef, useState } from 'react';
import PropTypes from 'prop-types';
import {
  Button, Col, Form, InputGroup, Row,
} from 'react-bootstrap';
import AppModal from 'src/components/common/AppModal';
import { OtpInput } from 'src/components/common/OtpInput';
import UsersFetcher from 'src/fetchers/UsersFetcher';
import CollectionsFetcher from 'src/fetchers/CollectionsFetcher';
import AgentPermissionsForm from 'src/apps/userSettings/agentToken/AgentPermissionsForm';
import {
  claudeCodeCommand, collectionRows, defaultFormState, formProblem, formStateFrom, toAgentPermissions,
} from 'src/apps/userSettings/agentToken/agentPermissions';

// The token endpoints answer an invalid config with 400 { error } and a missing or wrong OTP with 422.
export const errorDetails = async (error) => {
  const json = error && typeof error.json === 'function' ? await error.json().catch(() => ({})) : {};
  return { status: error && error.status, ...json };
};

const copyText = (text) => {
  if (navigator.clipboard && navigator.clipboard.writeText) return navigator.clipboard.writeText(text);
  return Promise.reject(new Error('Clipboard not available'));
};

// The label switches to "Copied" in a fixed-width button, so nothing beside it moves.
const CopyField = ({ id, value, multiline }) => {
  const [copied, setCopied] = useState(false);
  const timer = useRef(null);
  useEffect(() => () => clearTimeout(timer.current), []);
  const copy = () => copyText(value).then(() => {
    setCopied(true);
    clearTimeout(timer.current);
    timer.current = setTimeout(() => setCopied(false), 2000);
  }).catch(() => setCopied(false));

  return (
    <InputGroup>
      <Form.Control
        id={id}
        readOnly
        value={value}
        className="agent-token-created__value"
        as={multiline ? 'textarea' : 'input'}
        rows={multiline ? 3 : undefined}
        onFocus={(event) => event.target.select()}
      />
      <Button variant="outline-secondary" className="agent-token-created__copy" onClick={copy}>
        {copied ? 'Copied' : 'Copy'}
      </Button>
    </InputGroup>
  );
};

CopyField.propTypes = {
  id: PropTypes.string.isRequired,
  value: PropTypes.string.isRequired,
  multiline: PropTypes.bool,
};

CopyField.defaultProps = {
  multiline: false,
};

export const TokenCreated = ({ token }) => (
  <>
    <p>Copy the token now. It is shown only once and cannot be recovered.</p>
    <CopyField id="agent-token-plain" value={token} />
    <h6 className="mt-4">Connect Claude Code</h6>
    <CopyField id="agent-token-command" value={claudeCodeCommand(token)} multiline />
    <p className="mt-3 mb-0 text-body-secondary">
      {`Other MCP clients: server URL ${window.location.origin}/api/v1/mcp, `
        + 'header Authorization: Bearer <token>. What the agent does is listed under AI agent activity.'}
    </p>
  </>
);

TokenCreated.propTypes = {
  token: PropTypes.string.isRequired,
};

const ConvertConfirmation = ({ token, show, onAnswer }) => (
  <AppModal
    show={show}
    onHide={() => onAnswer(false)}
    title="Convert to classic token"
    closeLabel="Cancel"
    primaryActionLabel="Convert"
    onPrimaryAction={() => onAnswer(true)}
    className="agent-activity-confirm"
    backdropClassName="agent-activity-confirm-backdrop"
  >
    <p>
      {`"${token ? token.name : ''}" then works on the whole Chemotion API and through MCP without the limits set `
        + 'here: no collection restriction and no approval step.'}
    </p>
    <p className="mb-0 text-body-secondary">Use classic tokens only for scripts you control.</p>
  </AppModal>
);

ConvertConfirmation.propTypes = {
  token: PropTypes.shape({ name: PropTypes.string }),
  show: PropTypes.bool.isRequired,
  onAnswer: PropTypes.func.isRequired,
};

ConvertConfirmation.defaultProps = {
  token: null,
};

const MAX_DAYS = 600;

// Creates an AI agent token (token null) or edits the permissions of an existing one. The parent mounts it
// with a new key per opening, so every opening starts from the saved permissions or the defaults.
// @param onSaved [Function] called after any change, to reload the token list
const AgentTokenModal = ({
  show, token, onClose, onSaved,
}) => {
  const editing = Boolean(token);
  const [name, setName] = useState('');
  const [days, setDays] = useState(30);
  const [state, setState] = useState(() => (editing ? formStateFrom(token.agent_permissions) : defaultFormState()));
  const [collections, setCollections] = useState({ rows: [], loading: true });
  const [tools, setTools] = useState([]);
  const [error, setError] = useState('');
  const [saving, setSaving] = useState(false);
  const [created, setCreated] = useState(null);
  const [otp, setOtp] = useState({ show: false, wrong: false, value: '' });
  const [confirmConvert, setConfirmConvert] = useState(false);

  useEffect(() => {
    if (!show) return undefined;
    let cancelled = false;
    CollectionsFetcher.fetchCollections()
      .then((json) => collectionRows((json && json.own) || []))
      .catch(() => [])
      .then((rows) => { if (!cancelled) setCollections({ rows, loading: false }); });
    UsersFetcher.fetchAgentTools()
      .catch(() => [])
      .then((list) => { if (!cancelled) setTools(list); });
    return () => { cancelled = true; };
  }, [show]);

  const change = (patch) => setState((current) => ({ ...current, ...patch }));
  const problem = formProblem(state);
  const daysValid = Number.isInteger(days) && days >= 1 && days <= MAX_DAYS;

  const fail = async (e) => {
    const details = await errorDetails(e);
    if (details.status === 422 && details.otp_required) {
      setOtp((current) => ({ ...current, show: true, wrong: Boolean(details.otp_wrong) }));
      return;
    }
    setOtp((current) => ({ ...current, show: false }));
    setError(details.error || (e && e.message) || 'The token could not be saved.');
  };

  const create = (otpAttempt) => UsersFetcher.fetchNewAuthToken({
    name: name.trim(),
    expires_in_days: days,
    otp_attempt: otpAttempt,
    agent_permissions: toAgentPermissions(state, tools),
  }).then((res) => {
    setOtp({ show: false, wrong: false, value: '' });
    setCreated(res.token);
    onSaved();
  });

  const update = (permissions) => UsersFetcher.updateAgentPermissions(token.id, permissions).then(() => {
    onSaved();
    onClose();
  });

  const save = (otpAttempt = otp.value) => {
    setError('');
    setSaving(true);
    (editing ? update(toAgentPermissions(state, tools)) : create(otpAttempt))
      .catch(fail)
      .finally(() => setSaving(false));
  };

  const answerConvert = (confirmed) => {
    setConfirmConvert(false);
    if (!confirmed) return;
    setSaving(true);
    update(null).catch(fail).finally(() => setSaving(false));
  };

  if (created) {
    return (
      <AppModal show={show} onHide={onClose} title="AI agent token created" closeLabel="Done" showFooter size="lg">
        <TokenCreated token={created} />
      </AppModal>
    );
  }

  const footer = (
    <div className="agent-token-form__footer-start">
      {editing && !token.connected_app && (
        <Button variant="link" className="p-0 text-danger" disabled={saving} onClick={() => setConfirmConvert(true)}>
          Convert to classic token
        </Button>
      )}
      <span className="text-danger small" role="alert">{error}</span>
    </div>
  );

  return (
    <>
      <AppModal
        show={show}
        onHide={onClose}
        title={editing ? `Permissions of "${token.name}"` : 'New AI agent token'}
        size="lg"
        centered={false}
        className="agent-token-modal"
        closeLabel="Cancel"
        primaryActionLabel={editing ? 'Save permissions' : 'Create token'}
        onPrimaryAction={() => save('')}
        primaryActionDisabled={saving || Boolean(problem) || (!editing && !daysValid)}
        extendedFooter={footer}
      >
        <Form onSubmit={(event) => { event.preventDefault(); }}>
          {!editing && (
            <>
              <p className="text-body-secondary">
                An AI agent token only works for the MCP connection of an AI assistant such as Claude or the
                KI-Toolbox, and only within the permissions below. Your own permissions always still apply.
              </p>
              <Row className="mb-3">
                <Form.Label column xs={3} htmlFor="agent-token-name">Name</Form.Label>
                <Col xs={5}>
                  <Form.Control
                    id="agent-token-name"
                    value={name}
                    placeholder="e.g. Claude Desktop"
                    onChange={(event) => setName(event.target.value)}
                  />
                </Col>
                <Form.Label column xs={2} htmlFor="agent-token-days" className="text-end">Days valid</Form.Label>
                <Col xs={2}>
                  <Form.Control
                    id="agent-token-days"
                    type="number"
                    min={1}
                    max={MAX_DAYS}
                    value={Number.isNaN(days) ? '' : days}
                    isInvalid={!daysValid}
                    onChange={(event) => setDays(parseInt(event.target.value, 10))}
                  />
                </Col>
              </Row>
              <hr />
            </>
          )}
          <AgentPermissionsForm
            state={state}
            rows={collections.rows}
            loadingCollections={collections.loading}
            problem={problem}
            tools={tools}
            onChange={change}
          />
        </Form>
      </AppModal>
      <OtpInput
        value={otp.value}
        onOtpChange={(event) => setOtp({ ...otp, value: event.target.value })}
        closeOtpModal={() => setOtp({ show: false, wrong: false, value: '' })}
        showOtpModal={otp.show}
        handleSubmit={() => save(otp.value)}
        isWrongOtp={otp.wrong}
      />
      <ConvertConfirmation token={token} show={confirmConvert} onAnswer={answerConvert} />
    </>
  );
};

AgentTokenModal.propTypes = {
  show: PropTypes.bool.isRequired,
  token: PropTypes.shape({
    id: PropTypes.number.isRequired,
    name: PropTypes.string.isRequired,
    agent_permissions: PropTypes.shape({}),
    connected_app: PropTypes.shape({ name: PropTypes.string }),
  }),
  onClose: PropTypes.func.isRequired,
  onSaved: PropTypes.func.isRequired,
};

AgentTokenModal.defaultProps = {
  token: null,
};

export default AgentTokenModal;
