import React, { useState } from 'react';
import PropTypes from 'prop-types';
import { Badge, Button } from 'react-bootstrap';
import {
  ChangeList, DetailState, StatusIcon, actionShape,
} from 'src/components/agentActivity/AgentActionRow';
import {
  canDecide, elementTarget, expiryText, formatTime, isExpired, previewChangesTotal, previewItems, shortTime,
} from 'src/components/agentActivity/agentActivityUtils';
import useActionDetail from 'src/components/agentActivity/useActionDetail';

const VISIBLE_ITEMS = 5;

const PreviewLine = ({ item, onOpen }) => {
  // A record that exists already can be opened; a would-be one only has rolled-back ids.
  const target = item.change && item.change.action !== 'created' ? elementTarget(item.change) : null;
  const name = target
    ? <a href={target.href} onClick={(event) => onOpen(target, event)}>{item.name}</a>
    : <span className="fw-medium">{item.name}</span>;

  return (
    <div className="agent-proposal__item">
      <span className="text-body-secondary">{`${item.verb} `}</span>
      {item.type && `${item.type} `}
      {name}
      {item.collection && <span className="text-body-secondary">{` to ${item.collection}`}</span>}
      {item.facts.length > 0 && <span className="agent-proposal__facts">{item.facts.join(' · ')}</span>}
    </div>
  );
};

PreviewLine.propTypes = {
  item: PropTypes.shape({
    verb: PropTypes.string,
    type: PropTypes.string,
    name: PropTypes.string,
    collection: PropTypes.string,
    facts: PropTypes.arrayOf(PropTypes.string),
    change: PropTypes.shape({ action: PropTypes.string }),
  }).isRequired,
  onOpen: PropTypes.func.isRequired,
};

// The list sends the first proposed changes only; `onShowAll` asks for the rest.
const PreviewList = ({
  action, onOpen, loading, onShowAll,
}) => {
  const [showAll, setShowAll] = useState(false);
  const items = previewItems(action);
  if (items.length === 0) return <div className="text-body-secondary">No preview available; see Details.</div>;
  const visible = showAll ? items : items.slice(0, VISIBLE_ITEMS);
  const hidden = Math.max(items.length, previewChangesTotal(action)) - visible.length;

  return (
    <div>
      {visible.map((item) => <PreviewLine key={item.key} item={item} onOpen={onOpen} />)}
      {hidden > 0 && showAll && loading && <div className="text-body-secondary">{`Loading ${hidden} more…`}</div>}
      {hidden > 0 && !(showAll && loading) && (
        <Button
          variant="link"
          size="sm"
          className="p-0 align-baseline"
          onClick={() => { setShowAll(true); onShowAll(); }}
        >
          {`+${hidden} more`}
        </Button>
      )}
    </div>
  );
};

PreviewList.propTypes = {
  action: actionShape.isRequired,
  onOpen: PropTypes.func.isRequired,
  loading: PropTypes.bool.isRequired,
  onShowAll: PropTypes.func.isRequired,
};

// What happened after the user decided; the card stays in place so nothing below it jumps.
const Outcome = ({
  action, onOpen, loading, onShowAll,
}) => {
  if (action.status === 'rejected') {
    return (
      <div className="text-body-secondary">
        {action.rejection_reason ? `Rejected: ${action.rejection_reason}` : 'Rejected'}
      </div>
    );
  }
  if (action.status === 'failed') {
    return <div className="text-danger">{action.error || 'The approved call failed; nothing was changed.'}</div>;
  }
  if (action.changes && action.changes.length > 0) {
    return <ChangeList action={action} onOpen={onOpen} loading={loading} onShowAll={onShowAll} />;
  }
  return <div className="text-body-secondary">Approved; the call changed nothing.</div>;
};

Outcome.propTypes = {
  action: actionShape.isRequired,
  onOpen: PropTypes.func.isRequired,
  loading: PropTypes.bool.isRequired,
  onShowAll: PropTypes.func.isRequired,
};

const DECIDED_BADGES = {
  succeeded: { label: 'Approved', text: 'dark' },
  failed: { label: 'Failed', text: 'danger' },
  rejected: { label: 'Rejected', text: 'dark' },
};

const ProposalCard = ({
  action, highlighted, busy, onApprove, onAlwaysAllow, onReject, onOpenElement,
}) => {
  const [expanded, setExpanded] = useState(highlighted);
  // The tool title once "Always allow" took effect; the decided action no longer carries it.
  const [allowedTool, setAllowedTool] = useState(null);
  const [wantsAll, setWantsAll] = useState(false);
  const detail = useActionDetail(action, expanded || wantsAll);
  const showAll = () => {
    setWantsAll(true);
    if (detail.error) detail.retry();
  };
  const expired = isExpired(action);
  const open = canDecide(action);
  const decided = DECIDED_BADGES[action.status];
  const toolTitle = action.tool_title || action.tool_name;
  const alwaysAllow = () => Promise.resolve(onAlwaysAllow(action)).then((allowed) => {
    if (allowed) setAllowedTool(toolTitle);
  });

  let state = <span className="small text-body-secondary">{expiryText(action)}</span>;
  if (decided) {
    state = <Badge bg="light" text={decided.text} className="border">{decided.label}</Badge>;
  } else if (expired) {
    state = <Badge bg="light" text="dark" className="border">Expired</Badge>;
  }

  return (
    <div
      className={[
        'agent-action agent-proposal',
        highlighted && 'agent-action--highlighted',
        expired && 'agent-action--muted',
      ].filter(Boolean).join(' ')}
      data-agent-action-id={action.id}
    >
      <div className="agent-action__head">
        <StatusIcon status={expired ? 'expired' : action.status} />
        <span className="agent-action__time" title={formatTime(action.created_at, 'YYYY-MM-DD HH:mm:ss')}>
          {shortTime(action.created_at)}
        </span>
        <span className="agent-action__tool">{action.tool_name}</span>
        <span className="agent-action__controls">
          {open && onAlwaysAllow && action.can_always_allow && (
            <Button
              size="sm"
              variant="link"
              className="agent-proposal__always"
              disabled={busy}
              title={`Approve, and let this agent use ${toolTitle} without asking from now on`}
              onClick={alwaysAllow}
            >
              {`Always allow ${toolTitle}`}
            </Button>
          )}
          <span className="agent-action__state" title={action.expires_at ? formatTime(action.expires_at) : undefined}>
            {state}
          </span>
          <span className="agent-action__slot">
            {open && (
              <Button size="sm" variant="light" disabled={busy} onClick={() => onReject(action)}>Reject</Button>
            )}
          </span>
          <span className="agent-action__slot">
            {open && (
              <Button size="sm" variant="primary" disabled={busy} onClick={() => onApprove(action)}>Approve</Button>
            )}
          </span>
        </span>
      </div>
      <div className="agent-action__summary agent-proposal__body">
        {decided
          ? <Outcome action={detail.action} onOpen={onOpenElement} loading={detail.loading} onShowAll={showAll} />
          : <PreviewList action={detail.action} onOpen={onOpenElement} loading={detail.loading} onShowAll={showAll} />}
        <Button
          variant="link"
          size="sm"
          className="p-0 align-baseline"
          aria-expanded={expanded}
          onClick={() => setExpanded(!expanded)}
        >
          Details
          <i className={`fa fa-angle-${expanded ? 'up' : 'down'} ms-1`} />
        </Button>
      </div>
        {allowedTool && (
          <div className="agent-action__summary small text-body-secondary">
            {`${allowedTool} now runs without asking. You can change this in the token's permissions `
              + 'in your account settings.'}
          </div>
        )}
      <DetailState detail={detail} expanded={expanded} />
    </div>
  );
};

ProposalCard.propTypes = {
  action: actionShape.isRequired,
  highlighted: PropTypes.bool,
  busy: PropTypes.bool,
  onApprove: PropTypes.func.isRequired,
  onAlwaysAllow: PropTypes.func,
  onReject: PropTypes.func.isRequired,
  onOpenElement: PropTypes.func.isRequired,
};

ProposalCard.defaultProps = {
  highlighted: false,
  busy: false,
  onAlwaysAllow: null,
};

export default ProposalCard;
