import {
  Alert, Button, Card, Col, Form, Row, Modal, InputGroup, Table
} from 'react-bootstrap';
import React, { useState, useCallback, useEffect } from 'react';
import UserActions from 'src/stores/alt/actions/UserActions';
import UIActions from 'src/stores/alt/actions/UIActions';
import UIStore from 'src/stores/alt/stores/UIStore';
import MatrixCheck from 'src/components/common/MatrixCheck';
import UsersFetcher from 'src/fetchers/UsersFetcher';
import PropTypes from 'prop-types';
import { OtpInput } from 'src/components/common/OtpInput';
import { useAgentTokenUi } from '@complat/chemotion-mcp-ui';

const tokensShape = PropTypes.arrayOf(
  PropTypes.shape({
    id: PropTypes.number,
    revoked: PropTypes.bool.isRequired,
    name: PropTypes.string.isRequired,
    expires_at: PropTypes.number,
  })
);

const agentUiShape = PropTypes.shape({
  hint: PropTypes.node, intro: PropTypes.node, newTokenButton: PropTypes.node, tokenInfo: PropTypes.func,
  tokenActions: PropTypes.func,
});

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
  return Boolean(matrices) && MatrixCheck(matrix, 'agentAccess');
};

function AuthToken({ currentUser }) {
  const agentUi = useAgentTokenUi({
    agentAccess: useAgentAccess(currentUser.matrix), onChanged: () => UserActions.fetchCurrentUser(),
  });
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
        <Card.Body>{agentUi.hint}</Card.Body>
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
        agentUi={agentUi}
        handleShow={handleShow}
        lastToken={lastToken}
        currentTokens={currentUser.tokens}
        onRevoke={handleOnRevoke}
      />
      <AuthTokenFormModal
        show={show}
        handleClose={handleClose}
        setLastToken={setLastToken}
      />
      {agentUi.dialogs}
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
  agentUi, handleShow, lastToken, currentTokens, onRevoke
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
            {agentUi.intro}
          </Col>
          <Col xs={4} className="d-flex flex-column align-items-start gap-2">
            <Button variant="primary" onClick={handleShow}>
              New Auth token
            </Button>
            {agentUi.newTokenButton}
          </Col>
        </Row>
        <TokenList tokens={currentTokens} agentUi={agentUi} onRevoke={onRevoke} />
        {agentUi.hint}
      </Card.Body>
    </Card>
  );
}

AuthTokenCard.propTypes = {
  agentUi: agentUiShape.isRequired,
  currentTokens: tokensShape.isRequired,
  lastToken: PropTypes.string,
  onRevoke: PropTypes.func.isRequired,
  handleShow: PropTypes.func.isRequired,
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

function TokenList({ tokens, agentUi, onRevoke }) {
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
              {agentUi.tokenInfo(token)}
            </td>

            <td>{formatDate(token.expires_at)}</td>
            <td>
              {agentUi.tokenActions(token, !token.revoked
                ? (
                  <Button
                    variant="danger"
                    size="sm"
                    onClick={() => onRevoke(token)}
                  >
                    Revoke
                  </Button>
                ) : <b>REVOKED</b>)}
            </td>
          </tr>
        ))}
      </tbody>
    </Table>
  );
}

TokenList.propTypes = {
  tokens: tokensShape.isRequired,
  agentUi: agentUiShape.isRequired,
  onRevoke: PropTypes.func.isRequired,
};

export default AuthToken;
export { TokenList };
