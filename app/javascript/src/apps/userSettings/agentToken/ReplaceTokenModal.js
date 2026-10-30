import React, { useState } from 'react';
import PropTypes from 'prop-types';
import { Alert } from 'react-bootstrap';
import AppModal from 'src/components/common/AppModal';
import { OtpInput } from 'src/components/common/OtpInput';
import UsersFetcher from 'src/fetchers/UsersFetcher';
import { TokenCreated, errorDetails } from 'src/apps/userSettings/agentToken/AgentTokenModal';

const NO_OTP = { show: false, wrong: false, value: '' };

// Replaces an AI agent token: the new secret keeps the name, permissions, expiry and AI agent activity, and the
// old secret stops working at once. The parent mounts it with a new key per opening, so every opening starts fresh.
// @param onReplaced [Function] called once the token is replaced, to reload the token list
const ReplaceTokenModal = ({
  show, token, onClose, onReplaced,
}) => {
  const [replacing, setReplacing] = useState(false);
  const [error, setError] = useState('');
  const [secret, setSecret] = useState(null);
  const [otp, setOtp] = useState(NO_OTP);

  const fail = async (e) => {
    const details = await errorDetails(e);
    if (details.status === 422 && details.otp_required) {
      setOtp((current) => ({ ...current, show: true, wrong: Boolean(details.otp_wrong) }));
      return;
    }
    setOtp((current) => ({ ...current, show: false }));
    setError(details.error || 'Could not replace the token');
  };

  const replace = (otpAttempt) => {
    if (replacing) return;
    setError('');
    setReplacing(true);
    UsersFetcher.fetchReplaceAuthToken(token.id, otpAttempt)
      .then((res) => {
        setOtp(NO_OTP);
        setSecret(res.token);
        onReplaced();
      })
      .catch(fail)
      .finally(() => setReplacing(false));
  };

  // The old secret is revoked by the time the request answers, so the dialog must not close before the new one shows.
  const hide = () => {
    if (!replacing) onClose();
  };

  // The error sits at the start of the footer, so showing it moves neither the text nor the buttons.
  const errorFooter = error ? (
    <div className="agent-token-form__footer-start">
      <Alert variant="danger" className="mb-0 py-1 px-2 small">{error}</Alert>
    </div>
  ) : undefined;

  return (
    <>
      <AppModal
        show={show}
        onHide={hide}
        title={secret ? 'AI agent token replaced' : `Replace "${token ? token.name : ''}"`}
        size={secret ? 'lg' : undefined}
        closeLabel={secret ? 'Done' : 'Cancel'}
        showFooter
        primaryActionLabel={secret ? undefined : 'Replace token'}
        onPrimaryAction={secret ? undefined : () => replace(otp.value)}
        primaryActionDisabled={replacing}
        extendedFooter={secret ? undefined : errorFooter}
      >
        {secret ? <TokenCreated token={secret} /> : (
          <p className="mb-0">
            A new secret is made with the same name, permissions and expiry. The current secret stops working at once.
            The new token keeps this token&apos;s AI agent activity.
          </p>
        )}
      </AppModal>
      <OtpInput
        value={otp.value}
        onOtpChange={(event) => setOtp({ ...otp, value: event.target.value })}
        closeOtpModal={() => setOtp(NO_OTP)}
        showOtpModal={otp.show}
        handleSubmit={() => replace(otp.value)}
        isWrongOtp={otp.wrong}
      />
    </>
  );
};

ReplaceTokenModal.propTypes = {
  show: PropTypes.bool.isRequired,
  token: PropTypes.shape({
    id: PropTypes.number.isRequired,
    name: PropTypes.string.isRequired,
  }),
  onClose: PropTypes.func.isRequired,
  onReplaced: PropTypes.func.isRequired,
};

ReplaceTokenModal.defaultProps = {
  token: null,
};

export default ReplaceTokenModal;
