import React, {
  useContext, useEffect, useRef, useState,
} from 'react';
import PropTypes from 'prop-types';
import {
  Alert, Button, Form, Spinner, ToggleButton, ToggleButtonGroup,
} from 'react-bootstrap';
import AppModal from 'src/components/common/AppModal';
import AgentActionsFetcher from 'src/fetchers/AgentActionsFetcher';
import AgentActivityStore from 'src/components/agentActivity/agentActivityStore';
import AgentActionRow from 'src/components/agentActivity/AgentActionRow';
import AgentSessionHeader, { plural } from 'src/components/agentActivity/AgentSessionHeader';
import PendingApprovals from 'src/components/agentActivity/PendingApprovals';
import ProposalCard from 'src/components/agentActivity/ProposalCard';
import {
  ApproveAllConfirmation, RejectDialog, RevertConfirmation,
} from 'src/components/agentActivity/AgentActivityDialogs';
import {
  groupBySession, isProposal, recentProposals, reportSummary, replaceActions,
} from 'src/components/agentActivity/agentActivityUtils';
import { aviatorNavigationWithCollectionId } from 'src/utilities/routesUtils';
import { StoreContext } from 'src/stores/mobx/RootStore';

const PER_PAGE = 25;
const PENDING_PER_PAGE = 100;
const EMPTY = {
  actions: [], sessions: [], total: 0, totalCapped: false, nextBeforeId: null, offset: 0,
};

// The session of a single action, fetched through the list endpoint, which carries the session JSON.
const loadFocused = (actionId) => AgentActionsFetcher.fetchAction(actionId).then((action) => {
  if (!action.agent_session_id) return { ...EMPTY, actions: [action], total: 1 };
  return AgentActionsFetcher.fetchActions({ agentSessionId: action.agent_session_id, limit: 1, writeOnly: false })
    .then((list) => ({ ...EMPTY, actions: [action], sessions: list.sessions, total: 1 }));
});

// One page of the log: `cursors` holds the before_id of every page up to the shown one, null for the newest.
const loadLog = ([actionId, sessionId, writeOnly, unreviewedOnly, cursors]) => (actionId
  ? loadFocused(actionId)
  : AgentActionsFetcher.fetchActions({
    limit: PER_PAGE,
    beforeId: cursors[cursors.length - 1],
    writeOnly,
    reviewState: unreviewedOnly ? 'unreviewed' : null,
    agentSessionId: sessionId,
  }).then((list) => ({ ...list, offset: (cursors.length - 1) * PER_PAGE })));

// Open proposals, plus the ones that expired lately so the user still learns about them.
const loadPending = () => {
  const load = (status) => AgentActionsFetcher.fetchActions({ status, writeOnly: false, limit: PENDING_PER_PAGE });
  return Promise.all([load('pending'), load('expired')]).then(([open, expired]) => ({
    ...EMPTY,
    actions: recentProposals([...open.actions, ...expired.actions]),
    sessions: [...open.sessions, ...expired.sessions],
  }));
};

// Loading is derived: the shown data belongs to an older request until the one for `key` answers.
const useKeyedRequest = (key, loader) => {
  const [state, setState] = useState({ key: null, data: EMPTY, error: null });
  useEffect(() => {
    if (!key) return undefined;
    let cancelled = false;
    loader(JSON.parse(key))
      .then((data) => { if (!cancelled) setState({ key, data, error: null }); })
      .catch((e) => {
        if (!cancelled) setState((prev) => ({ ...prev, key, error: e.message || 'Request failed' }));
      });
    return () => { cancelled = true; };
  }, [key, loader]);
  const update = (change) => setState((prev) => ({ ...prev, data: change(prev.data) }));
  return {
    data: state.data, error: state.error, loading: Boolean(key) && state.key !== key, update,
  };
};

const AgentActivityModal = ({ onNavigate }) => {
  const { notifications } = useContext(StoreContext);
  const [{ show, actionId, sessionId }, setStoreState] = useState(AgentActivityStore.getState());
  const [writeOnly, setWriteOnly] = useState(true);
  const [unreviewedOnly, setUnreviewedOnly] = useState(false);
  const view = JSON.stringify([actionId, sessionId]);
  const [paging, setPaging] = useState({ view, cursors: [null] });
  // Another action or session starts at the newest page; the cursors of the previous view mean nothing there.
  const cursors = paging.view === view ? paging.cursors : [null];
  const setCursors = (next) => setPaging({ view, cursors: next });
  const [reloadKey, setReloadKey] = useState(0);
  const [busy, setBusy] = useState(false);
  const [revertRequest, setRevertRequest] = useState(null);
  const [rejecting, setRejecting] = useState(null);
  const [approveAllRequest, setApproveAllRequest] = useState(null);
  const bodyRef = useRef(null);

  const log = useKeyedRequest(
    show ? JSON.stringify([actionId, sessionId, writeOnly, unreviewedOnly, cursors, reloadKey]) : null,
    loadLog,
  );
  const pending = useKeyedRequest(show && !actionId ? JSON.stringify([reloadKey]) : null, loadPending);
  const { data, error, loading } = log;

  useEffect(() => AgentActivityStore.subscribe(setStoreState), []);

  useEffect(() => {
    const scroller = bodyRef.current && bodyRef.current.closest('.modal-body');
    if (scroller) scroller.scrollTop = 0;
  }, [actionId, sessionId, writeOnly, unreviewedOnly, cursors.length]);

  // A decision or review answers with the action as it is now; both lists show it in place.
  const updateActions = (updated) => {
    log.update((current) => replaceActions(current, updated));
    pending.update((current) => replaceActions(current, updated));
  };

  const notifyError = (title, e) => notifications.add({
    title, message: e.message || 'Request failed', level: 'error',
  });

  const changeFilter = (apply) => {
    apply();
    setCursors([null]);
    if (actionId) AgentActivityStore.showAll();
  };

  // A failed decision usually means the proposal changed meanwhile, e.g. it expired; reload to show that.
  const run = (request, errorTitle, reloadOnError = false) => {
    setBusy(true);
    return request
      .catch((e) => {
        notifyError(errorTitle, e);
        if (reloadOnError) setReloadKey((key) => key + 1);
      })
      .finally(() => {
        setBusy(false);
        AgentActivityStore.refreshCounts();
      });
  };

  const accept = (action) => run(
    AgentActionsFetcher.accept(action.id).then((updated) => updateActions([updated])),
    'Could not accept the action',
  );

  const approve = (action) => run(
    AgentActionsFetcher.approve(action.id).then((updated) => updateActions([updated])),
    'Could not approve the proposal',
    true,
  );

  // Resolves whether the tool now runs without approval, for the card to say so.
  const approveAlways = (action) => run(
    AgentActionsFetcher.approveAlways(action.id).then(({ action: updated, alwaysAllowed }) => {
      updateActions([updated]);
      return alwaysAllowed;
    }),
    'Could not approve the proposal',
    true,
  );

  const answerReject = (confirmed, reason) => {
    const action = rejecting;
    setRejecting(null);
    if (!confirmed || !action) return;
    run(
      AgentActionsFetcher.reject(action.id, reason).then((updated) => updateActions([updated])),
      'Could not reject the proposal',
      true,
    );
  };

  const answerApproveAll = (confirmed) => {
    const request = approveAllRequest;
    setApproveAllRequest(null);
    if (!confirmed || !request) return;
    run(AgentActionsFetcher.approveAll(request.session.id).then(({ results = [] }) => {
      updateActions(results.map((result) => result.agent_action).filter(Boolean));
      const count = (outcome) => results.filter((result) => result.outcome === outcome).length;
      const failed = count('failed');
      const skipped = count('skipped');
      const parts = [`${count('approved')} approved`, failed && `${failed} failed`, skipped && `${skipped} not run`];
      notifications.add({
        title: 'Proposals approved',
        message: `${parts.filter(Boolean).join(', ')}.`,
        level: failed ? 'warning' : 'success',
      });
    }), 'Could not approve the proposals', true);
  };

  const notifySessionReverted = (reports) => {
    const report = (reports || []).flatMap((entry) => entry.report || []);
    const { reverted, conflict, total } = reportSummary(report);
    const conflicts = conflict ? `, ${plural(conflict, 'conflict')}` : '';
    notifications.add({
      title: 'Session reverted',
      message: `Reverted ${reverted} of ${plural(total, 'change')}${conflicts}.`,
      level: conflict ? 'warning' : 'success',
    });
  };

  const answerRevert = (confirmed) => {
    const request = revertRequest;
    setRevertRequest(null);
    if (!confirmed || !request) return;
    const call = request.kind === 'action'
      ? AgentActionsFetcher.revert(request.action.id).then((answer) => updateActions([answer.agent_action]))
      : AgentActionsFetcher.revertSession(request.session.id).then((answer) => {
        notifySessionReverted(answer.reports);
        setReloadKey((key) => key + 1);
      });
    run(call, 'Could not revert');
  };

  const openElement = (target, event) => {
    const plainClick = event.button === 0 && !event.metaKey && !event.ctrlKey && !event.shiftKey && !event.altKey;
    if (!plainClick || !window.location.pathname.startsWith('/mydb')) return;
    event.preventDefault();
    AgentActivityStore.close();
    if (onNavigate) onNavigate();
    aviatorNavigationWithCollectionId(target.collectionId, target.routeType, target.id, true, true);
  };

  const filters = (
    <div className="d-flex align-items-center gap-4">
      <ToggleButtonGroup
        type="radio"
        name="agent-activity-scope"
        size="sm"
        value={writeOnly ? 'writes' : 'all'}
        onChange={(value) => changeFilter(() => setWriteOnly(value === 'writes'))}
      >
        <ToggleButton id="agent-activity-writes" value="writes" variant="outline-secondary">Writes only</ToggleButton>
        <ToggleButton id="agent-activity-all" value="all" variant="outline-secondary">All calls</ToggleButton>
      </ToggleButtonGroup>
      <Form.Check
        type="switch"
        id="agent-activity-unreviewed"
        label="Unreviewed only"
        checked={unreviewedOnly}
        onChange={(event) => changeFilter(() => setUnreviewedOnly(event.target.checked))}
      />
      <Button
        as="a"
        href={AgentActionsFetcher.exportUrl({ agentSessionId: sessionId })}
        download
        size="sm"
        variant="light"
        title={sessionId ? 'The log of this session' : 'The log of all your AI agent activity'}
      >
        <i className="fa fa-download me-1" />
        Download log (CSV)
      </Button>
    </div>
  );

  const first = data.actions.length === 0 ? 0 : data.offset + 1;
  const last = data.offset + data.actions.length;
  const total = `${data.total.toLocaleString('en-US')}${data.totalCapped ? '+' : ''}`;
  const pager = (
    <div className={`agent-activity__pager${actionId ? ' invisible' : ''}`}>
      <Button
        size="sm"
        variant="light"
        disabled={loading || cursors.length <= 1}
        onClick={() => setCursors(cursors.slice(0, -1))}
      >
        <i className="fa fa-angle-left me-1" />
        Newer
      </Button>
      <Button
        size="sm"
        variant="light"
        disabled={loading || !data.nextBeforeId}
        onClick={() => setCursors([...cursors, data.nextBeforeId])}
      >
        Older
        <i className="fa fa-angle-right ms-1" />
      </Button>
      <span className="text-body-secondary small">{`${first}–${last} of ${total}`}</span>
    </div>
  );

  // The review link an agent hands out lands here: a proposal opens as a card that can be decided on.
  const renderAction = (action) => (actionId === action.id && isProposal(action)
    ? (
      <ProposalCard
        key={action.id}
        action={action}
        highlighted
        busy={busy}
        onApprove={approve}
        onAlwaysAllow={approveAlways}
        onReject={setRejecting}
        onOpenElement={openElement}
      />
    )
    : (
      <AgentActionRow
        key={action.id}
        action={action}
        highlighted={action.id === actionId}
        initiallyExpanded={action.id === actionId}
        busy={busy}
        onAccept={accept}
        onRevert={(item) => setRevertRequest({ kind: 'action', action: item })}
        onOpenElement={openElement}
      />
    ));

  const renderLog = () => {
    if (error) {
      return (
        <Alert variant="danger" className="d-flex align-items-center justify-content-between">
          {`Could not load the agent activity: ${error}`}
          <Button size="sm" variant="light" onClick={() => setReloadKey((key) => key + 1)}>Try again</Button>
        </Alert>
      );
    }
    if (data.actions.length === 0) {
      if (loading) return <div className="text-center py-5"><Spinner animation="border" variant="primary" /></div>;
      return (
        <div className="agent-activity__empty">
          {unreviewedOnly
            ? 'Nothing to review.'
            : 'No agent activity yet. Each call an AI agent makes with one of your API tokens is listed here.'}
        </div>
      );
    }
    return groupBySession(data.actions, data.sessions).map((group) => (
      <section key={group.key} className="agent-session">
        <AgentSessionHeader session={group.session}>
          <div className="d-flex gap-2">
            {group.session.id && !sessionId && (
              <Button size="sm" variant="light" onClick={() => AgentActivityStore.showSession(group.session.id)}>
                Only this session
              </Button>
            )}
            {group.session.id && group.session.write_count > 0 && (
              <Button
                size="sm"
                variant="light"
                disabled={busy}
                onClick={() => setRevertRequest({ kind: 'session', session: group.session })}
              >
                Revert session
              </Button>
            )}
          </div>
        </AgentSessionHeader>
        {group.actions.map(renderAction)}
      </section>
    ));
  };

  const pendingActions = sessionId
    ? pending.data.actions.filter((action) => action.agent_session_id === sessionId)
    : pending.data.actions;
  const showPending = !actionId && pendingActions.length > 0;

  return (
    <>
      <AppModal
        show={show}
        onHide={AgentActivityStore.close}
        title="AI agent activity"
        headerExtra={filters}
        size="xl"
        centered={false}
        className="agent-activity"
        bodyClassName="agent-activity__body"
        showFooter
        closeLabel="Close"
        extendedFooter={pager}
      >
        <div ref={bodyRef}>
          {(actionId || sessionId) && (
            <div className="agent-activity__focus">
              {actionId ? 'Showing one action.' : 'Showing one session.'}
              <Button variant="link" size="sm" className="p-0 ms-2 align-baseline" onClick={AgentActivityStore.showAll}>
                Show all activity
              </Button>
            </div>
          )}
          {showPending && (
            <PendingApprovals
              actions={pendingActions}
              sessions={pending.data.sessions}
              busy={busy}
              onApprove={approve}
              onAlwaysAllow={approveAlways}
              onReject={setRejecting}
              onApproveAll={setApproveAllRequest}
              onOpenElement={openElement}
            />
          )}
          {showPending && <h6 className="agent-activity__heading">Activity</h6>}
          <div className={loading && data.actions.length ? 'agent-activity__list--loading' : undefined}>
            {renderLog()}
          </div>
        </div>
      </AppModal>
      <RevertConfirmation request={revertRequest} onAnswer={answerRevert} />
      <RejectDialog action={rejecting} onAnswer={answerReject} />
      <ApproveAllConfirmation request={approveAllRequest} onAnswer={answerApproveAll} />
    </>
  );
};

AgentActivityModal.propTypes = {
  onNavigate: PropTypes.func,
};

AgentActivityModal.defaultProps = {
  onNavigate: undefined,
};

export default AgentActivityModal;
