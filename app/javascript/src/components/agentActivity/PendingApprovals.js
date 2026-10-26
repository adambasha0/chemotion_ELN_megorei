import React from 'react';
import PropTypes from 'prop-types';
import { Badge, Button } from 'react-bootstrap';
import AgentSessionHeader from 'src/components/agentActivity/AgentSessionHeader';
import ProposalCard from 'src/components/agentActivity/ProposalCard';
import { actionShape } from 'src/components/agentActivity/AgentActionRow';
import { canDecide, groupBySession, isExpired } from 'src/components/agentActivity/agentActivityUtils';

// Proposals of propose-mode tokens, grouped by session, above the activity log.
const PendingApprovals = ({
  actions, sessions, busy, onApprove, onAlwaysAllow, onReject, onApproveAll, onOpenElement,
}) => {
  const open = actions.filter((action) => canDecide(action)).length;
  const onlyExpired = actions.length > 0 && actions.every((action) => isExpired(action));

  return (
    <section className="agent-pending">
      <h6 className="agent-activity__heading">
        {onlyExpired ? 'Expired proposals' : 'Pending approval'}
        {open > 0 && <Badge pill bg="warning" text="dark" className="ms-2">{open}</Badge>}
      </h6>
      {groupBySession(actions, sessions).map((group) => {
        const decidable = group.actions.filter((action) => canDecide(action)).length;
        return (
          <section key={group.key} className="agent-session">
            <AgentSessionHeader session={group.session}>
              {group.session.id && decidable > 1 && (
                <Button
                  size="sm"
                  variant="light"
                  disabled={busy}
                  onClick={() => onApproveAll({ session: group.session, count: decidable })}
                >
                  {`Approve all (${decidable})`}
                </Button>
              )}
            </AgentSessionHeader>
            {group.actions.map((action) => (
              <ProposalCard
                key={action.id}
                action={action}
                busy={busy}
                onApprove={onApprove}
                onAlwaysAllow={onAlwaysAllow}
                onReject={onReject}
                onOpenElement={onOpenElement}
              />
            ))}
          </section>
        );
      })}
    </section>
  );
};

PendingApprovals.propTypes = {
  actions: PropTypes.arrayOf(actionShape).isRequired,
  sessions: PropTypes.arrayOf(PropTypes.shape({ id: PropTypes.string })).isRequired,
  busy: PropTypes.bool.isRequired,
  onApprove: PropTypes.func.isRequired,
  onAlwaysAllow: PropTypes.func,
  onReject: PropTypes.func.isRequired,
  onApproveAll: PropTypes.func.isRequired,
  onOpenElement: PropTypes.func.isRequired,
};

PendingApprovals.defaultProps = {
  onAlwaysAllow: null,
};

export default PendingApprovals;
