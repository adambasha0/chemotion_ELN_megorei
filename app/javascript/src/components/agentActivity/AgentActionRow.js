import React, { useState } from 'react';
import PropTypes from 'prop-types';
import { Badge, Button } from 'react-bootstrap';
import {
  canAccept, canRevert, changeKey, changesTotal, elementTarget, formatTime, hasChanges, historyReverts,
  isRemovedByRevert, isRevertedChange, labelFor, matchLine, outcomeEntries, prettyJson, reportHeadline,
  reviewStateInfo, shortTime, statusInfo, typeLabel,
} from 'src/components/agentActivity/agentActivityUtils';
import useActionDetail from 'src/components/agentActivity/useActionDetail';

const VISIBLE_CHANGES = 4;

const changeShape = PropTypes.shape({
  type: PropTypes.string,
  id: PropTypes.oneOfType([PropTypes.number, PropTypes.string]),
  action: PropTypes.string,
  label: PropTypes.string,
  collection_id: PropTypes.number,
  collection_label: PropTypes.string,
});

const jsonShape = PropTypes.oneOfType([
  PropTypes.shape({}), PropTypes.arrayOf(PropTypes.shape({})), PropTypes.string,
]);

const reportShape = PropTypes.arrayOf(PropTypes.shape({
  type: PropTypes.string,
  id: PropTypes.oneOfType([PropTypes.number, PropTypes.string]),
  outcome: PropTypes.string,
  message: PropTypes.string,
}));

export const actionShape = PropTypes.shape({
  id: PropTypes.number.isRequired,
  tool_name: PropTypes.string,
  write: PropTypes.bool,
  status: PropTypes.string,
  review_state: PropTypes.string,
  created_at: PropTypes.string,
  duration_ms: PropTypes.number,
  error: PropTypes.string,
  arguments: jsonShape,
  result_summary: jsonShape,
  changes: PropTypes.arrayOf(changeShape),
  changes_total: PropTypes.number,
  arguments_truncated: PropTypes.bool,
  revert_report: reportShape,
  proposal_preview: jsonShape,
  expires_at: PropTypes.string,
  rejection_reason: PropTypes.string,
  tool_title: PropTypes.string,
  can_always_allow: PropTypes.bool,
  match: PropTypes.shape({ field: PropTypes.string, snippet: PropTypes.string }),
});

export const StatusIcon = ({ status }) => {
  const info = statusInfo(status);
  return <i className={`fa fa-fw ${info.icon}`} title={info.label} aria-label={info.label} />;
};

StatusIcon.propTypes = {
  status: PropTypes.string,
};

StatusIcon.defaultProps = {
  status: '',
};

const ChangeLink = ({ change, removed, onOpen }) => {
  const target = removed ? null : elementTarget(change);
  const name = `${typeLabel(change.type)} ${change.label || change.id}`;
  if (!target) {
    return <span className={removed ? 'text-decoration-line-through' : undefined}>{name}</span>;
  }
  return (
    <a href={target.href} onClick={(event) => onOpen(target, event)}>{name}</a>
  );
};

ChangeLink.propTypes = {
  change: changeShape.isRequired,
  removed: PropTypes.bool.isRequired,
  onOpen: PropTypes.func.isRequired,
};

const ChangeText = ({ change, report, onOpen }) => {
  const link = <ChangeLink change={change} removed={isRemovedByRevert(change, report)} onOpen={onOpen} />;
  if (change.action === 'added_to_collection') {
    const removed = isRevertedChange(change, report);
    return (
      <>
        <span className="text-body-secondary">Added </span>
        {link}
        <span className={`text-body-secondary${removed ? ' text-decoration-line-through' : ''}`}>
          {` to ${change.collection_label || 'a collection'}`}
        </span>
      </>
    );
  }
  return (
    <>
      <span className="text-body-secondary">{change.action === 'created' ? 'Created ' : 'Updated '}</span>
      {link}
    </>
  );
};

ChangeText.propTypes = {
  change: changeShape.isRequired,
  report: reportShape,
  onOpen: PropTypes.func.isRequired,
};

ChangeText.defaultProps = {
  report: null,
};

// The list sends the first changes only; `onShowAll` asks for the rest, which arrive as `action.changes`.
export const ChangeList = ({
  action, onOpen, loading, onShowAll,
}) => {
  const [showAll, setShowAll] = useState(false);
  const changes = action.changes || [];
  const visible = showAll ? changes : changes.slice(0, VISIBLE_CHANGES);
  const hidden = changesTotal(action) - visible.length;

  return (
    <span>
      {visible.map((change, index) => (
        <React.Fragment key={changeKey(change)}>
          {index > 0 && ' · '}
          <ChangeText change={change} report={action.revert_report} onOpen={onOpen} />
        </React.Fragment>
      ))}
      {hidden > 0 && showAll && loading && (
        <span className="text-body-secondary ms-2">{`Loading ${hidden} more…`}</span>
      )}
      {hidden > 0 && !(showAll && loading) && (
        <Button
          variant="link"
          size="sm"
          className="p-0 ms-2 align-baseline"
          onClick={() => { setShowAll(true); onShowAll(); }}
        >
          {`+${hidden} more`}
        </Button>
      )}
    </span>
  );
};

ChangeList.propTypes = {
  action: actionShape.isRequired,
  onOpen: PropTypes.func.isRequired,
  loading: PropTypes.bool,
  onShowAll: PropTypes.func,
};

ChangeList.defaultProps = {
  loading: false,
  onShowAll: () => {},
};

export const RevertReport = ({ action }) => {
  const report = outcomeEntries(action.revert_report);
  const viaHistory = historyReverts(action.revert_report);
  if (report.length === 0 && viaHistory.length === 0) return null;
  const notes = report.filter((entry) => entry.outcome !== 'reverted' || entry.message);

  return (
    <div className="agent-action__report">
      {report.length > 0 && <div>{reportHeadline(report)}</div>}
      {viaHistory.map((entry) => (
        <div key={`history-${entry.at}`} className="text-body-secondary">
          {`Changed back in a record's History${entry.at ? ` on ${formatTime(entry.at)}` : ''}`}
        </div>
      ))}
      {notes.map((entry) => (
        <div key={changeKey(entry)} className="text-body-secondary">
          <span className={entry.outcome === 'conflict' ? 'text-danger' : undefined}>
            {`${typeLabel(entry.type)} ${labelFor(entry, action.changes)}`}
          </span>
          {entry.outcome === 'conflict' && ' was left unchanged: '}
          {entry.outcome === 'skipped' && ' was skipped: '}
          {entry.outcome === 'reverted' && ': '}
          {entry.message}
        </div>
      ))}
    </div>
  );
};

RevertReport.propTypes = {
  action: actionShape.isRequired,
};

export const ActionDetails = ({ action }) => {
  const preview = ['pending', 'expired', 'rejected'].includes(action.status);
  const result = action.error || prettyJson(preview ? action.proposal_preview : action.result_summary);
  let resultTitle = 'Result';
  if (action.error) resultTitle = 'Error';
  else if (preview) resultTitle = 'Preview (nothing saved yet)';
  return (
    <div className="agent-action__details">
      <div>
        <div className="agent-action__details-title">Arguments</div>
        <pre>{prettyJson(action.arguments) || '{}'}</pre>
      </div>
      <div>
        <div className="agent-action__details-title">
          {resultTitle}
          {action.duration_ms != null && (
            <span className="fw-normal text-body-secondary">{` · ${action.duration_ms} ms`}</span>
          )}
        </div>
        <pre>{result || '(empty)'}</pre>
      </div>
    </div>
  );
};

ActionDetails.propTypes = {
  action: actionShape.isRequired,
};

// Details of a listed action while its full version loads, or why it could not.
// The words of a search, marked in the text where they matched.
export const MatchLine = ({ action }) => {
  const line = matchLine(action);
  if (!line) return null;
  return (
    <div className="agent-action__match" title={line.segments.map((segment) => segment.text).join('')}>
      {`${line.label}: `}
      {line.segments.map((segment) => (segment.marked
        ? <mark key={segment.start}>{segment.text}</mark>
        : <React.Fragment key={segment.start}>{segment.text}</React.Fragment>))}
    </div>
  );
};

MatchLine.propTypes = {
  action: actionShape.isRequired,
};

export const DetailState = ({ detail, expanded }) => {
  if (detail.error) {
    return (
      <div className="agent-action__detail-error">
        {`Could not load the full details: ${detail.error}`}
        <Button variant="link" size="sm" className="p-0 ms-2 align-baseline" onClick={detail.retry}>Try again</Button>
      </div>
    );
  }
  if (!expanded) return null;
  if (detail.loading) return <div className="agent-action__details text-body-secondary">Loading the details…</div>;
  return <ActionDetails action={detail.action} />;
};

DetailState.propTypes = {
  detail: PropTypes.shape({
    action: actionShape.isRequired,
    loading: PropTypes.bool,
    error: PropTypes.string,
    retry: PropTypes.func,
  }).isRequired,
  expanded: PropTypes.bool.isRequired,
};

const AgentActionRow = ({
  action, highlighted, initiallyExpanded, busy, onAccept, onRevert, onOpenElement,
}) => {
  const [expanded, setExpanded] = useState(initiallyExpanded);
  const [wantsAllChanges, setWantsAllChanges] = useState(false);
  const detail = useActionDetail(action, expanded || wantsAllChanges);
  const showAllChanges = () => {
    setWantsAllChanges(true);
    if (detail.error) detail.retry();
  };
  const { status } = action;
  const review = reviewStateInfo(action.review_state);
  const proposalState = ['pending', 'expired', 'rejected'].includes(status);

  let summary = <span className="text-body-secondary">No changes</span>;
  if (status === 'failed') {
    summary = <span className="text-danger">{action.error || 'The call failed'}</span>;
  } else if (status === 'pending') {
    summary = <span className="text-body-secondary">Proposed change, waiting for your approval</span>;
  } else if (status === 'expired') {
    summary = <span className="text-body-secondary">Proposed change, expired without a decision</span>;
  } else if (status === 'rejected') {
    const reason = action.rejection_reason ? `: ${action.rejection_reason}` : '';
    summary = <span className="text-body-secondary">{`Proposed change, rejected${reason}`}</span>;
  } else if (hasChanges(action)) {
    summary = (
      <ChangeList action={detail.action} onOpen={onOpenElement} loading={detail.loading} onShowAll={showAllChanges} />
    );
  } else if (!action.write) {
    summary = <span className="text-body-secondary">Read only</span>;
  }

  return (
    <div
      className={[
        'agent-action',
        highlighted && 'agent-action--highlighted',
        (status === 'expired' || status === 'rejected') && 'agent-action--muted',
      ].filter(Boolean).join(' ')}
      data-agent-action-id={action.id}
    >
      <div className="agent-action__head">
        <StatusIcon status={status} />
        <span className="agent-action__time" title={formatTime(action.created_at, 'YYYY-MM-DD HH:mm:ss')}>
          {shortTime(action.created_at)}
        </span>
        <span className="agent-action__tool">{action.tool_name}</span>
        <span className="agent-action__controls">
          <span className="agent-action__state">
            {action.write && hasChanges(action) && (
              <Badge bg={review.bg} text={review.text} className={review.bg === 'light' ? 'border' : undefined}>
                {review.label}
              </Badge>
            )}
            {proposalState && (
              <Badge bg="light" text="dark" className="border">
                {status === 'pending' ? 'Pending' : statusInfo(status).label}
              </Badge>
            )}
            {!action.write && <span className="small text-body-secondary">Read call</span>}
          </span>
          <span className="agent-action__slot">
            {canAccept(action) && (
              <Button size="sm" variant="light" disabled={busy} onClick={() => onAccept(action)}>
                Accept
              </Button>
            )}
          </span>
          <span className="agent-action__slot">
            {canRevert(action) && (
              <Button size="sm" variant="light" disabled={busy} onClick={() => onRevert(action)}>
                Revert
              </Button>
            )}
          </span>
        </span>
      </div>
      <div className="agent-action__summary">
        {summary}
        <Button
          variant="link"
          size="sm"
          className="p-0 ms-3 align-baseline"
          aria-expanded={expanded}
          onClick={() => setExpanded(!expanded)}
        >
          Details
          <i className={`fa fa-angle-${expanded ? 'up' : 'down'} ms-1`} />
        </Button>
      </div>
      <MatchLine action={action} />
      <RevertReport action={detail.action} />
      <DetailState detail={detail} expanded={expanded} />
    </div>
  );
};

AgentActionRow.propTypes = {
  action: actionShape.isRequired,
  highlighted: PropTypes.bool,
  initiallyExpanded: PropTypes.bool,
  busy: PropTypes.bool,
  onAccept: PropTypes.func.isRequired,
  onRevert: PropTypes.func.isRequired,
  onOpenElement: PropTypes.func.isRequired,
};

AgentActionRow.defaultProps = {
  highlighted: false,
  initiallyExpanded: false,
  busy: false,
};

export default AgentActionRow;
