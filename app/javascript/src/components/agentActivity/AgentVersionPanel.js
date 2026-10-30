import React, { useContext, useEffect, useState } from 'react';
import PropTypes from 'prop-types';
import { Badge, Button } from 'react-bootstrap';
import AgentActionsFetcher from 'src/fetchers/AgentActionsFetcher';
import AgentActivityStore from 'src/components/agentActivity/agentActivityStore';
import { RevertReport } from 'src/components/agentActivity/AgentActionRow';
import { RevertConfirmation } from 'src/components/agentActivity/AgentActivityDialogs';
import {
  agentVersionFacts, canRevert, elementTypeName, isAgentRevertVersion, reviewStateInfo,
} from 'src/components/agentActivity/agentActivityUtils';
import { StoreContext } from 'src/stores/mobx/RootStore';

const plural = (count, word) => `${count} ${word}${count === 1 ? '' : 's'}`;

// The agent action behind a selected History entry: what it is, and reverting all of it, not just this record.
// The parent mounts it with a new key per entry. @param onReverted [Function] reloads the tab and the record
// @param element [Object, null] { type, id, label } of the record this History belongs to, for the link to all
//   its agent changes
const AgentVersionPanel = ({ version, element, onReverted }) => {
  const { notifications } = useContext(StoreContext);
  const revertEntry = isAgentRevertVersion(version);
  const [loaded, setLoaded] = useState({ action: null, missing: false, done: !version.agentActionId });
  const [confirming, setConfirming] = useState(false);
  const [busy, setBusy] = useState(false);
  const [result, setResult] = useState(null);

  useEffect(() => {
    if (!version.agentActionId) return undefined;
    let cancelled = false;
    AgentActionsFetcher.fetchAction(version.agentActionId)
      .then((action) => { if (!cancelled) setLoaded({ action, missing: false, done: true }); })
      .catch(() => { if (!cancelled) setLoaded({ action: null, missing: true, done: true }); });
    return () => { cancelled = true; };
  }, [version.agentActionId]);

  const action = result || loaded.action;
  const reviewState = (action && action.review_state) || version.agentReviewState;
  const review = reviewState ? reviewStateInfo(reviewState) : null;
  const changeCount = action && action.changes ? action.changes.length : 0;

  const revert = (confirmed) => {
    setConfirming(false);
    if (!confirmed) return;
    setBusy(true);
    AgentActionsFetcher.revert(action.id)
      .then((answer) => {
        setResult({ ...answer.agent_action, revert_report: answer.report });
        AgentActivityStore.refreshCounts();
        onReverted();
      })
      .catch((e) => notifications.add({
        title: 'Could not revert the agent action', message: e.message || 'Request failed', level: 'error',
      }))
      .finally(() => setBusy(false));
  };

  let note = null;
  if (loaded.missing) {
    note = 'This change was made with another user\'s agent token; only that user can review or revert it.';
  } else if (!revertEntry && action && canRevert(action)) {
    note = `Reverting undoes everything this agent call changed: ${plural(changeCount, 'record change')}, `
      + 'not only this entry. Single fields can still be reverted below.';
  }

  return (
    <div className="agent-version-panel">
      <div className="agent-version-panel__head">
        <span className="agent-version-panel__facts">
          <Badge bg={revertEntry ? 'light' : 'info'} text={revertEntry ? 'dark' : undefined} className="border-0">
            {revertEntry ? 'Agent change reverted' : 'AI agent'}
          </Badge>
          <span>
            {revertEntry ? 'Undid the change of an AI agent action' : agentVersionFacts(version, { withState: false })}
          </span>
          {!revertEntry && review && (
            <Badge bg={review.bg} text={review.text} className={review.bg === 'light' ? 'border' : undefined}>
              {review.label}
            </Badge>
          )}
          {version.approvedBy && <span className="text-body-secondary">{`Approved by ${version.approvedBy}`}</span>}
        </span>
        <span className="agent-version-panel__actions">
          {element && (
            <Button
              variant="link"
              size="sm"
              className="p-0"
              onClick={() => AgentActivityStore.open({ element })}
            >
              {`All agent changes to this ${elementTypeName(element.type)}`}
            </Button>
          )}
          {!loaded.missing && version.agentActionId && (
            <Button
              variant="link"
              size="sm"
              className="p-0"
              onClick={() => AgentActivityStore.open({ actionId: version.agentActionId })}
            >
              View agent action
            </Button>
          )}
          {!revertEntry && (
            <span className="agent-version-panel__slot">
              {action && canRevert(action) && (
                <Button size="sm" variant="light" disabled={busy} onClick={() => setConfirming(true)}>
                  Revert agent action
                </Button>
              )}
            </span>
          )}
        </span>
      </div>
      {note && <div className="agent-version-panel__note">{note}</div>}
      {result && <RevertReport action={result} />}
      <RevertConfirmation request={confirming ? { kind: 'action', action } : null} onAnswer={revert} />
    </div>
  );
};

AgentVersionPanel.propTypes = {
  version: PropTypes.shape({
    id: PropTypes.number,
    source: PropTypes.string,
    client: PropTypes.string,
    agentActionId: PropTypes.number,
    agentTool: PropTypes.string,
    agentReviewState: PropTypes.string,
    approvedBy: PropTypes.string,
  }).isRequired,
  element: PropTypes.shape({
    type: PropTypes.string,
    id: PropTypes.number,
    label: PropTypes.string,
  }),
  onReverted: PropTypes.func.isRequired,
};

AgentVersionPanel.defaultProps = {
  element: null,
};

export default AgentVersionPanel;
