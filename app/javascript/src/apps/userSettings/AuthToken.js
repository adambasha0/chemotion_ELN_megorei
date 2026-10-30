import {
  Alert, Badge, Button, Card, Col, Form, Row, Modal, InputGroup, Table
} from 'react-bootstrap';
import React, { useState, useCallback, useEffect } from 'react';
import UserActions from 'src/stores/alt/actions/UserActions';
import UIActions from 'src/stores/alt/actions/UIActions';
import UIStore from 'src/stores/alt/stores/UIStore';
import MatrixCheck from 'src/components/common/MatrixCheck';
import UsersFetcher from 'src/fetchers/UsersFetcher';
import PropTypes from 'prop-types';
import { OtpInput } from 'src/components/common/OtpInput';
import AgentActivityStore from 'src/components/agentActivity/agentActivityStore';
import AgentTokenModal from 'src/apps/userSettings/agentToken/AgentTokenModal';
import ReplaceTokenModal from 'src/apps/userSettings/agentToken/ReplaceTokenModal';
import { collectionsTitle, scopeSummary } from 'src/apps/userSettings/agentToken/agentPermissions';

const tokensShape = PropTypes.arrayOf(
  PropTypes.shape({
    id: PropTypes.number,
    revoked: PropTypes.bool.isRequired,
    name: PropTypes.string.isRequired,
    expires_at: PropTypes.number,
    is_agent_token: PropTypes.bool,
    agent_permissions: PropTypes.shape({}),
    agent_collections: PropTypes.arrayOf(PropTypes.shape({ id: PropTypes.number, label: PropTypes.string })),
    last_used_at: PropTypes.number,
    connected_app: PropTypes.shape({ name: PropTypes.string, client_uri: PropTypes.string }),
  })
);

const AgentActivityHint = () => (
  <p className="mb-0 text-body-secondary">
    AI agents that use a token are listed in
    {' '}
    <Button variant="link" className="p-0 align-baseline" onClick={() => AgentActivityStore.open()}>
      AI agent activity
    </Button>
    , where you can review and revert what they changed.
  </p>
);

const AGENT_ACCESS = 'agentAccess';

const AgentAccessOff = () => (
  <p className="mb-3 text-body-secondary">
    AI agent tokens are not enabled for your account. An administrator can enable AI agent access.
  </p>
);

// Whether an administrator enabled AI agents for the user: the agentAccess matrice (Admin > UI features).
export const useAgentAccess = (matrix) => {
  const [matrices, setMatrices] = useState(UIStore.getState().matrices);
  useEffect(() => {
    const onChange = (state) => setMatrices(state.matrices);
    UIStore.listen(onChange);
    // Pages outside My DB do not load the UI settings, which name the matrice ids.
    if (Object.keys(UIStore.getState().matrices || {}).length === 0) UIActions.initialize();
    return () => UIStore.unlisten(onChange);
  }, []);
  return Boolean(matrices) && MatrixCheck(matrix, AGENT_ACCESS);
};

function AuthToken({ currentUser }) {
  const agentAccess = useAgentAccess(currentUser.matrix);
  const [show, setShow] = useState(false);
  const [lastToken, setLastToken] = useState(null);
  const [tokenToRevoke, setTokenToRevoke] = useState(null);
  const [otpAttempt, setOtpAttempt] = useState('');
  const [showOtpDel, setShowOtpDel] = useState(false);
  const [isWrongOtp, setIsWrongOtp] = useState(false);

  const closeOtpDel = useCallback(() => setShowOtpDel(false), []);
  const onChangeOptAttempt = useCallback((e) => setOtpAttempt(e.target.value), []);

  const handleClose = useCallback(() => setShow(false), []);
  const handleShow = useCallback(() => setShow(true), []);

  // A new key per opening gives the agent token modal fresh state; token null creates a new one.
  const [agentModal, setAgentModal] = useState({ key: 0, show: false, token: null });
  const openAgentModal = useCallback((token = null) => {
    setAgentModal((current) => ({ key: current.key + 1, show: true, token }));
  }, []);
  const closeAgentModal = useCallback(() => setAgentModal((current) => ({ ...current, show: false })), []);

  const [replaceModal, setReplaceModal] = useState({ key: 0, show: false, token: null });
  const openReplaceModal = useCallback((token) => {
    setReplaceModal((current) => ({ key: current.key + 1, show: true, token }));
  }, []);
  const closeReplaceModal = useCallback(() => setReplaceModal((current) => ({ ...current, show: false })), []);

  const sendOnRevoke = (payload) => {
    UsersFetcher.fetchRevokeAuthTokens(payload)
      .then(() => {
        UserActions.fetchCurrentUser();
        setShowOtpDel(false);
        setIsWrongOtp(false);
        setTokenToRevoke(null);
      })
      .catch(async (error) => {
        if (error.status === 422) {
          // eslint-disable-next-line camelcase
          const { otp_wrong = false, otp_required = false } = await error.json();
          // eslint-disable-next-line camelcase
          setShowOtpDel(otp_required || false);
          // eslint-disable-next-line camelcase
          setIsWrongOtp(otp_wrong || false);
        } else {
          setShowOtpDel(false);
          setIsWrongOtp(false);
          setTokenToRevoke(null);
        }
      });
  };

  const handleOnRevoke = useCallback((token) => {
    setTokenToRevoke(token);
    sendOnRevoke(token);
  });
  const handleOnWithOtpRevoke = useCallback(() => {
    const payload = {
      ...tokenToRevoke, otp_attempt: otpAttempt
    };
    sendOnRevoke(payload);
  }, [tokenToRevoke, otpAttempt]);

  useEffect(() => {
    if (lastToken) {
      UserActions.fetchCurrentUser();
    }
  }, [lastToken]);

  if (!currentUser.otp_required_for_login) {
    return (
      <Card>
        <Card.Header>Authentication Token</Card.Header>
        <Alert className="m-2" variant="info">
          For security reasons, it is not possible to create
          authentication tokens unless two-factor authentication is enabled.
        </Alert>
        {agentAccess && (
          <Card.Body>
            <AgentActivityHint />
          </Card.Body>
        )}
      </Card>
    );
  }

  return (
    <>
      <OtpInput
        value={otpAttempt}
        onOtpChange={onChangeOptAttempt}
        closeOtpModal={closeOtpDel}
        showOtpModal={showOtpDel}
        handleSubmit={handleOnWithOtpRevoke}
        isWrongOtp={isWrongOtp}
      />
      <AuthTokenCard
        agentAccess={agentAccess}
        handleShow={handleShow}
        onNewAgentToken={() => openAgentModal()}
        lastToken={lastToken}
        currentTokens={currentUser.tokens}
        onRevoke={handleOnRevoke}
        onEditAgentToken={openAgentModal}
        onReplace={openReplaceModal}
      />
      <AuthTokenFormModal
        show={show}
        handleClose={handleClose}
        setLastToken={setLastToken}
      />
      <AgentTokenModal
        key={agentModal.key}
        show={agentModal.show}
        token={agentModal.token}
        onClose={closeAgentModal}
        onSaved={() => UserActions.fetchCurrentUser()}
      />
      <ReplaceTokenModal
        key={`replace-${replaceModal.key}`}
        show={replaceModal.show}
        token={replaceModal.token}
        onClose={closeReplaceModal}
        onReplaced={() => UserActions.fetchCurrentUser()}
      />
    </>
  );
}

AuthToken.propTypes = {
  currentUser: PropTypes.shape({
    matrix: PropTypes.number,
    otp_required_for_login: PropTypes.bool.isRequired,
    tokens: tokensShape.isRequired,
  }).isRequired,
};

function AuthTokenCard({
  agentAccess, handleShow, onNewAgentToken, lastToken, currentTokens, onRevoke, onEditAgentToken, onReplace
}) {
  const copyToClipboard = () => {
    if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(lastToken)
        .catch(() => {
          console.error('Failed to copy token.');
        });
    } else {
      // Fallback: older browsers
      const textArea = document.createElement('textarea');
      textArea.value = lastToken;
      document.body.appendChild(textArea);
      textArea.select();
      try {
        document.execCommand('copy');
      } catch {
        console.error('Failed to copy token.');
      }
      document.body.removeChild(textArea);
    }
  };

  const [showAlert, setShowAlert] = useState(false);
  useEffect(() => {
    if (lastToken) {
      setShowAlert(true);
    }
  }, [lastToken]);
  return (
    <Card>
      <Card.Header>Authentication Token</Card.Header>

      <Card.Body>
        {lastToken && showAlert && (
          <Alert variant="success" className="mt-3" dismissible onClose={() => setShowAlert(false)}>
            <p>The token may only be shown once. Make sure to copy and store it securely.</p>
            <InputGroup>
              <Form.Control readOnly value={lastToken} />
              <Button variant="outline-secondary" onClick={copyToClipboard}>
                Copy
              </Button>
            </InputGroup>
          </Alert>
        )}
        <Row>
          <Col xs={8}>
            <p>
              Generate a new authentication token for secure access.
              Tokens are sensitive credentials and should be stored securely.
            </p>
            {agentAccess ? (
              <p>
                For an AI assistant such as Claude or the KI-Toolbox, create an AI agent token: it only works for the
                assistant&apos;s MCP connection and only within the collections and rights you choose.
              </p>
            ) : <AgentAccessOff />}
          </Col>
          <Col xs={4} className="d-flex flex-column align-items-start gap-2">
            <Button variant="primary" onClick={handleShow}>
              New Auth token
            </Button>
            {agentAccess && (
              <Button variant="outline-primary" onClick={onNewAgentToken}>
                New AI agent token
              </Button>
            )}
          </Col>
        </Row>
        <TokenList
          tokens={currentTokens}
          agentAccess={agentAccess}
          onRevoke={onRevoke}
          onEditAgentToken={onEditAgentToken}
          onReplace={onReplace}
        />
        {agentAccess && <AgentActivityHint />}
      </Card.Body>
    </Card>
  );
}

AuthTokenCard.propTypes = {
  agentAccess: PropTypes.bool.isRequired,
  currentTokens: tokensShape.isRequired,
  lastToken: PropTypes.string,
  onRevoke: PropTypes.func.isRequired,
  handleShow: PropTypes.func.isRequired,
  onNewAgentToken: PropTypes.func.isRequired,
  onEditAgentToken: PropTypes.func.isRequired,
  onReplace: PropTypes.func.isRequired,
};

AuthTokenCard.defaultProps = {
  lastToken: null,
};

function AuthTokenFormModal({
  handleClose, show, setLastToken
}) {
  const [name, setName] = useState('');
  const [expireInDays, setExpireInDays] = useState(30);
  const [errorMessage, setErrorMessage] = useState('');
  const [otpAttempt, setOtpAttempt] = useState('');
  const [showOtpDel, setShowOtpDel] = useState(false);
  const [isWrongOtp, setIsWrongOtp] = useState(false);

  const closeOtpDel = useCallback(() => setShowOtpDel(false), []);
  const onChangeOptAttempt = useCallback((e) => setOtpAttempt(e.target.value), []);

  const handleName = useCallback((e) => setName(e.target.value), []);

  const handleExpireInDays = useCallback((e) => {
    const val = parseInt(e.target.value, 10);
    if (val > 0 && val < 600) {
      setExpireInDays(val);
    }
  }, []);

  const handleUserSettingsSubmit = useCallback((e) => {
    e.preventDefault();

    const payload = {
      expires_in_days: expireInDays, name, otp_attempt: otpAttempt
    };

    UsersFetcher.fetchNewAuthToken(payload)
      .then((res) => {
        setLastToken(res.token);
        handleClose();
        setErrorMessage('');
        setShowOtpDel(false);
      })
      .catch(async (error) => {
        console.error('Failed to create Auth token:', error);

        if (error.status === 422) {
          // eslint-disable-next-line camelcase
          const { otp_wrong = false, otp_required = false } = await error.json();
          // eslint-disable-next-line camelcase
          setShowOtpDel(otp_required || false);
          // eslint-disable-next-line camelcase
          setIsWrongOtp(otp_wrong || false);
        } else {
          setShowOtpDel(false);
          setIsWrongOtp(false);
        }
      });
  }, [expireInDays, name, otpAttempt]);

  useEffect(() => {
    setName('');
    setErrorMessage('');
  }, [show]);

  return (
    <>
      <OtpInput
        value={otpAttempt}
        onOtpChange={onChangeOptAttempt}
        closeOtpModal={closeOtpDel}
        showOtpModal={showOtpDel}
        handleSubmit={handleUserSettingsSubmit}
        isWrongOtp={isWrongOtp}
      />
      <Modal show={show} onHide={handleClose}>
        <Form onSubmit={handleUserSettingsSubmit}>
          <Modal.Header>New authentication token</Modal.Header>

          <Modal.Body>
            <p>
              An authentication token is used to securely access the API and related services.
              This token acts as a password and should be treated as confidential information.
            </p>
            <ul>
              <li>Do not share your token publicly.</li>
              <li>Store it securely (e.g., environment variables or secure vault).</li>
            </ul>
            <p>
              After generation, the token may only be shown once. Make sure to copy and store it securely.
            </p>
            {errorMessage && (
              <Alert variant="danger">
                {errorMessage}
              </Alert>
            )}
            <Row className="mb-3">
              <Form.Label column className="col-form-label col-3">
                Token name
              </Form.Label>
              <Col className="col-9">
                <Form.Control
                  id="auth-token-name"
                  value={name}
                  onChange={handleName}
                />
              </Col>
            </Row>

            <Row className="mb-3">
              <Form.Label column className="col-form-label col-3">
                Expire in days (1 - 600)
              </Form.Label>
              <Col className="col-9">
                <Form.Control
                  type="number"
                  min={1}
                  max={600}
                  id="auth-token-expire"
                  value={expireInDays}
                  isInvalid={expireInDays < 1 || expireInDays > 600}
                  onChange={handleExpireInDays}
                />
              </Col>
            </Row>

          </Modal.Body>

          <Modal.Footer>
            <Button type="button" variant="secondary" onClick={handleClose}>
              Close
            </Button>
            <Button type="submit" variant="primary">Generate token</Button>
          </Modal.Footer>
        </Form>
      </Modal>
    </>
  );
}

AuthTokenFormModal.propTypes = {
  show: PropTypes.bool.isRequired,
  setLastToken: PropTypes.func.isRequired,
  handleClose: PropTypes.func.isRequired,
};

// Badge, scope and activity link of an agent token, under its name.
export const AgentTokenScope = ({ token }) => (
  <div className="auth-token__agent">
    <Badge bg="info" className="me-2">AI agent</Badge>
    <span className="text-body-secondary" title={collectionsTitle(token.agent_collections) || undefined}>
      {scopeSummary(token.agent_permissions)}
    </span>
    <Button
      variant="link"
      size="sm"
      className="p-0 ms-2 align-baseline"
      onClick={() => AgentActivityStore.open({ apiTokenId: token.id })}
    >
      Activity
    </Button>
  </div>
);

AgentTokenScope.propTypes = {
  token: PropTypes.shape({
    id: PropTypes.number,
    agent_permissions: PropTypes.shape({}),
    agent_collections: PropTypes.arrayOf(PropTypes.shape({ id: PropTypes.number, label: PropTypes.string })),
  }).isRequired,
};

// Without agent access an AI agent token is listed like any other, so it can still be revoked.
const TokenList = ({
  tokens, agentAccess, onRevoke, onEditAgentToken, onReplace,
}) => {
  const formatDate = (timestamp) => {
    const date = new Date(timestamp * 1000); // if UNIX seconds
    const diffMs = date - new Date();
    const diffDays = Math.floor(diffMs / (1000 * 60 * 60 * 24));
    return `${date.toLocaleString()} (${diffDays} ${diffDays === 1 ? 'day' : 'days'})`;
  };

  return (
    <Table striped bordered hover responsive>
      <thead>
        <tr>
          <th>Name</th>
          <th>Expires</th>
          <th>Action</th>
        </tr>
      </thead>
      <tbody>
        {tokens.map((token) => (
          <tr
            className={token.revoked ? 'revoked-auth-token' : ''}
            // A replaced token and its successor share name and expiry.
            key={token.id || `${token.name}-${token.expires_at}`}
          >
            <td>
              {token.connected_app ? `Connected app: ${token.connected_app.name}` : token.name}
              {agentAccess && token.is_agent_token && <AgentTokenScope token={token} />}
              {token.connected_app && (
                <div className="small text-body-secondary">
                  {token.last_used_at
                    ? `Last used ${new Date(token.last_used_at * 1000).toLocaleString()}`
                    : 'Not used yet'}
                </div>
              )}
            </td>

            <td>{formatDate(token.expires_at)}</td>
            <td>
              <div className="auth-token__actions">
                <span className="auth-token__edit-slot">
                  {agentAccess && token.is_agent_token && !token.revoked && (
                    <Button variant="light" size="sm" onClick={() => onEditAgentToken(token)}>
                      Edit permissions
                    </Button>
                  )}
                </span>
                <span className="auth-token__replace-slot">
                  {agentAccess && token.is_agent_token && !token.revoked && !token.connected_app && (
                    <Button variant="light" size="sm" onClick={() => onReplace(token)}>
                      Replace
                    </Button>
                  )}
                </span>
                {!token.revoked
                  ? (
                    <Button
                      variant="danger"
                      size="sm"
                      onClick={() => onRevoke(token)}
                    >
                      Revoke
                    </Button>
                  ) : <b>REVOKED</b>}
              </div>
            </td>
          </tr>
        ))}
      </tbody>
    </Table>
  );
};

TokenList.propTypes = {
  tokens: tokensShape.isRequired,
  agentAccess: PropTypes.bool,
  onRevoke: PropTypes.func.isRequired,
  onEditAgentToken: PropTypes.func.isRequired,
  onReplace: PropTypes.func.isRequired,
};

TokenList.defaultProps = {
  agentAccess: true,
};

export default AuthToken;
export { TokenList };
