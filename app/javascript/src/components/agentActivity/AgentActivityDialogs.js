import React, { useState } from 'react';
import PropTypes from 'prop-types';
import { Form } from 'react-bootstrap';
import AppModal from 'src/components/common/AppModal';
import { plural } from 'src/components/agentActivity/AgentSessionHeader';
import { clientTitle, formatTime, revertPlan } from 'src/components/agentActivity/agentActivityUtils';

// These dialogs open on top of the activity modal, hence their own z-index classes.
const STACKED = 'agent-activity-confirm';
const STACKED_BACKDROP = 'agent-activity-confirm-backdrop';

const CONFLICT_NOTE = 'A record that you or someone else changed after the agent is left as it is and listed as '
  + "a conflict. Reverts show up in each record's history; there is no undo here.";

export const RevertConfirmation = ({ request, onAnswer }) => {
  let title = 'Revert';
  let intro = null;
  if (request && request.kind === 'action') {
    const { action } = request;
    title = `Revert ${action.tool_name}`;
    intro = (
      <>
        <p>{`This undoes what the agent changed in this call (${formatTime(action.created_at)}):`}</p>
        <ul>
          {revertPlan(action).map((line) => <li key={line.key}>{`${line.name} ${line.effect}`}</li>)}
        </ul>
      </>
    );
  } else if (request && request.kind === 'session') {
    const { session } = request;
    title = 'Revert session';
    intro = (
      <p>
        {`This undoes the changes of all ${plural(session.write_count, 'write call')} that `
          + `${clientTitle(session)} made in this session, newest first. Calls already reverted are skipped.`}
      </p>
    );
  }

  return (
    <AppModal
      show={Boolean(request)}
      onHide={() => onAnswer(false)}
      title={title}
      closeLabel="Cancel"
      primaryActionLabel="Revert"
      onPrimaryAction={() => onAnswer(true)}
      className={STACKED}
      backdropClassName={STACKED_BACKDROP}
    >
      <>
        {intro}
        <p className="mb-0 text-body-secondary">{CONFLICT_NOTE}</p>
      </>
    </AppModal>
  );
};

RevertConfirmation.propTypes = {
  request: PropTypes.shape({
    kind: PropTypes.oneOf(['action', 'session']).isRequired,
    action: PropTypes.shape({ tool_name: PropTypes.string, created_at: PropTypes.string }),
    session: PropTypes.shape({ write_count: PropTypes.number }),
  }),
  onAnswer: PropTypes.func.isRequired,
};

RevertConfirmation.defaultProps = {
  request: null,
};

// @param onAnswer [Function] called with (confirmed, reason)
export const RejectDialog = ({ action, onAnswer }) => {
  const [reason, setReason] = useState('');
  const answer = (confirmed) => {
    onAnswer(confirmed, reason);
    setReason('');
  };

  return (
    <AppModal
      show={Boolean(action)}
      onHide={() => answer(false)}
      title={action ? `Reject ${action.tool_name}` : 'Reject'}
      closeLabel="Cancel"
      primaryActionLabel="Reject"
      onPrimaryAction={() => answer(true)}
      className={STACKED}
      backdropClassName={STACKED_BACKDROP}
    >
      <>
        <p>Nothing is changed in the ELN. The agent learns that you rejected the proposal.</p>
        <Form.Group controlId="agent-reject-reason">
          <Form.Label>Reason (optional)</Form.Label>
          <Form.Control
            as="textarea"
            rows={3}
            value={reason}
            placeholder="e.g. use the dried toluene from cabinet B instead"
            onChange={(event) => setReason(event.target.value)}
          />
          <Form.Text>The agent sees this text and can use it to propose something better.</Form.Text>
        </Form.Group>
      </>
    </AppModal>
  );
};

RejectDialog.propTypes = {
  action: PropTypes.shape({ tool_name: PropTypes.string }),
  onAnswer: PropTypes.func.isRequired,
};

RejectDialog.defaultProps = {
  action: null,
};

export const ApproveAllConfirmation = ({ request, onAnswer }) => (
  <AppModal
    show={Boolean(request)}
    onHide={() => onAnswer(false)}
    title="Approve all proposals"
    closeLabel="Cancel"
    primaryActionLabel="Approve all"
    onPrimaryAction={() => onAnswer(true)}
    className={STACKED}
    backdropClassName={STACKED_BACKDROP}
  >
    {request ? (
      <>
        <p>
          {`Carry out the ${plural(request.count, 'pending proposal')} of ${clientTitle(request.session)} now, `
            + 'oldest first, with the token\'s current permissions.'}
        </p>
        <p className="mb-0 text-body-secondary">
          The run stops at the first proposal that fails; the rest stay pending. Approved changes can be reverted
          afterwards like any other agent change.
        </p>
      </>
    ) : <span />}
  </AppModal>
);

ApproveAllConfirmation.propTypes = {
  request: PropTypes.shape({
    count: PropTypes.number.isRequired,
    session: PropTypes.shape({ client_name: PropTypes.string }).isRequired,
  }),
  onAnswer: PropTypes.func.isRequired,
};

ApproveAllConfirmation.defaultProps = {
  request: null,
};
