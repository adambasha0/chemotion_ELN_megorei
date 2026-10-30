import React, {
  useContext, useEffect, useRef, useState,
} from 'react';
import { unstable_batchedUpdates as batchedUpdates } from 'react-dom';
import PropTypes from 'prop-types';
import { Alert, Button, Spinner } from 'react-bootstrap';
import AppModal from 'src/components/common/AppModal';
import AgentActionsFetcher from 'src/fetchers/AgentActionsFetcher';
import AgentActivityStore from 'src/components/agentActivity/agentActivityStore';
import AgentActionRow from 'src/components/agentActivity/AgentActionRow';
import AgentSessionHeader, { plural } from 'src/components/agentActivity/AgentSessionHeader';
import PendingApprovals from 'src/components/agentActivity/PendingApprovals';
import { AgentActivityFilters, AgentActivityToolbar } from 'src/components/agentActivity/AgentActivityToolbar';
import ProposalCard from 'src/components/agentActivity/ProposalCard';
import {
  ApproveAllConfirmation, RejectDialog, RevertConfirmation,
} from 'src/components/agentActivity/AgentActivityDialogs';
import {
  NO_FILTERS, elementTypeName, emptySearchMessage, filterOptions, groupBySession, hasFilters, isProposal,
  recentProposals, reportSummary, replaceActions, searchQuery,
} from 'src/components/agentActivity/agentActivityUtils';
import { aviatorNavigationWithCollectionId } from 'src/utilities/routesUtils';
import { StoreContext } from 'src/stores/mobx/RootStore';

const PER_PAGE = 25;
const PENDING_PER_PAGE = 100;
const SEARCH_DELAY_MS = 300;
const EMPTY = {
  actions: [], sessions: [], total: 0, totalCapped: false, nextBeforeId: null, offset: 0,
};

// The session of a single action, fetched through the list endpoint, which carries the session JSON.
const loadFocused = (actionId) => AgentActionsFetcher.fetchAction(actionId).then((action) => {
  if (!action.agent_session_id) return { ...EMPTY, actions: [action], total: 1 };
  return AgentActionsFetcher.fetchActions({ agentSessionId: action.agent_session_id, limit: 1, writeOnly: false })
    .then((list) => ({ ...EMPTY, actions: [action], sessions: list.sessions, total: 1 }));
});

// The list filters as fetcher options; the export link takes the same.
const listFilters = ({
  sessionId, element, writeOnly, unreviewedOnly, q, filters,
}) => ({
  writeOnly,
  reviewState: unreviewedOnly ? 'unreviewed' : null,
  agentSessionId: sessionId,
  elementType: element ? element.type : null,
  elementId: element ? element.id : null,
  q: q || null,
  ...filterOptions(filters),
});

// One page of the log: `cursors` holds the before_id of every page up to the shown one, null for the newest.
const loadLog = ([actionId, options, cursors]) => (actionId
  ? loadFocused(actionId)
  : AgentActionsFetcher.fetchActions({ ...options, limit: PER_PAGE, beforeId: cursors[cursors.length - 1] })
    .then((list) => ({ ...list, offset: (cursors.length - 1) * PER_PAGE })));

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
  const [storeState, setStoreState] = useState(AgentActivityStore.getState);
  const {
    show, actionId, sessionId, element,
  } = storeState;
  const lastOpened = useRef(storeState.opened);
  const [writeOnly, setWriteOnly] = useState(true);
  const [unreviewedOnly, setUnreviewedOnly] = useState(false);
  const [search, setSearch] = useState('');
  const [q, setQ] = useState('');
  const [filters, setFilters] = useState({ ...NO_FILTERS, apiTokenId: storeState.apiTokenId });
  const [filtersOpen, setFiltersOpen] = useState(storeState.apiTokenId != null);
  const [options, setOptions] = useState(null);
  const filtered = hasFilters(filters);
  const searching = Boolean(q) || filtered;
  const listOptions = listFilters({
    sessionId, element, writeOnly, unreviewedOnly, q, filters,
  });
  const view = JSON.stringify([actionId, listOptions]);
  const [paging, setPaging] = useState({ view, cursors: [null] });
  // Another action, session, search or filter starts at the newest page; the old cursors mean nothing there.
  const cursors = paging.view === view ? paging.cursors : [null];
  const setCursors = (next) => setPaging({ view, cursors: next });
  const [reloadKey, setReloadKey] = useState(0);
  const [busy, setBusy] = useState(false);
  const [revertRequest, setRevertRequest] = useState(null);
  const [rejecting, setRejecting] = useState(null);
  const [approveAllRequest, setApproveAllRequest] = useState(null);
  const scrollerRef = useRef(null);

  const log = useKeyedRequest(
    show ? JSON.stringify([actionId, listOptions, cursors, reloadKey]) : null,
    loadLog,
  );
  const pending = useKeyedRequest(show && !actionId ? JSON.stringify([reloadKey]) : null, loadPending);
  const { data, error, loading } = log;

  // Each open starts with a clean search and the filters of its scope; batched, as the store may be
  // opened from outside React.
  useEffect(() => AgentActivityStore.subscribe((snapshot) => batchedUpdates(() => {
    setStoreState(snapshot);
    if (snapshot.opened === lastOpened.current) return;
    lastOpened.current = snapshot.opened;
    setSearch('');
    setQ('');
    setFilters({ ...NO_FILTERS, apiTokenId: snapshot.apiTokenId });
    setFiltersOpen(snapshot.apiTokenId != null);
  })), []);

  useEffect(() => {
    if (scrollerRef.current) scrollerRef.current.scrollTop = 0;
  }, [view, cursors.length]);

  // Typing searches once it pauses; Enter and the clear button search at once.
  useEffect(() => {
    const timer = setTimeout(() => setQ(searchQuery(search)), SEARCH_DELAY_MS);
    return () => clearTimeout(timer);
  }, [search]);

  // A decision or review answers with the action as it is now; both lists show it in place.
  const updateActions = (updated) => {
    log.update((current) => replaceActions(current, updated));
    pending.update((current) => replaceActions(current, updated));
  };

  const notifyError = (title, e) => notifications.add({
    title, message: e.message || 'Request failed', level: 'error',
  });

  // The choices of the filter row load once, when it first opens.
  useEffect(() => {
    if (!show || !filtersOpen || options) return undefined;
    let cancelled = false;
    AgentActionsFetcher.fetchFilterOptions()
      .then((loaded) => { if (!cancelled) setOptions(loaded); })
      .catch((e) => {
        if (!cancelled) {
          notifications.add({
            title: 'Could not load the filters', message: e.message || 'Request failed', level: 'error',
          });
        }
      });
    return () => { cancelled = true; };
  }, [show, filtersOpen, options, notifications]);

  const changeFilter = (apply) => {
    apply();
    setCursors([null]);
    if (actionId) AgentActivityStore.showAll();
  };

  const applySearch = (text) => changeFilter(() => {
    setSearch(text);
    setQ(searchQuery(text));
  });

  const clearSearchAndFilters = () => changeFilter(() => {
    setSearch('');
    setQ('');
    setFilters(NO_FILTERS);
  });

  // Escape clears the search before it closes the modal.
  const handleEscape = (event) => {
    if (!search) return;
    event.preventDefault();
    applySearch('');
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

  const toolbar = (
    <AgentActivityToolbar
      search={search}
      onSearchChange={(text) => {
        setSearch(text);
        if (actionId && searchQuery(text)) AgentActivityStore.showAll();
      }}
      onSearchSubmit={() => applySearch(search)}
      onSearchClear={() => applySearch('')}
      writeOnly={writeOnly}
      onWriteOnlyChange={(value) => changeFilter(() => setWriteOnly(value))}
      unreviewedOnly={unreviewedOnly}
      onUnreviewedOnlyChange={(value) => changeFilter(() => setUnreviewedOnly(value))}
      filtersOpen={filtersOpen || filtered}
      filtersActive={filtered}
      onToggleFilters={() => setFiltersOpen(!(filtersOpen || filtered))}
    />
  );

  const first = data.actions.length === 0 ? 0 : data.offset + 1;
  const last = data.offset + data.actions.length;
  const total = `${data.total.toLocaleString('en-US')}${data.totalCapped ? '+' : ''}`;
  const footer = (
    <>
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
      <Button
        as="a"
        href={AgentActionsFetcher.exportUrl(listOptions)}
        download
        size="sm"
        variant="light"
        className={`agent-activity__download${actionId ? ' invisible' : ''}`}
        title="The listed actions as CSV, newest first, at most 10,000"
      >
        <i className="fa fa-download me-1" />
        Download (CSV)
      </Button>
    </>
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

  const emptyMessage = () => {
    if (unreviewedOnly) return 'Nothing to review.';
    if (element) return `No AI agent changes to this ${elementTypeName(element.type)} yet.`;
    return 'No agent activity yet. Each call an AI agent makes with one of your API tokens is listed here.';
  };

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
      if (searching) {
        return (
          <div className="agent-activity__empty">
            <p>{emptySearchMessage({ q, writeOnly, unreviewedOnly })}</p>
            <div className="d-flex justify-content-center gap-3">
              {writeOnly && (
                <Button variant="link" size="sm" onClick={() => changeFilter(() => setWriteOnly(false))}>
                  Search all calls
                </Button>
              )}
              <Button variant="link" size="sm" onClick={clearSearchAndFilters}>Clear search and filters</Button>
            </div>
          </div>
        );
      }
      return <div className="agent-activity__empty">{emptyMessage()}</div>;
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
  // While searching, matching proposals are listed as rows instead.
  const showPending = !actionId && !element && !searching && pendingActions.length > 0;

  let focusText = 'Showing one session.';
  if (actionId) {
    focusText = 'Showing one action.';
  } else if (element) {
    focusText = `Showing changes to ${elementTypeName(element.type)} ${element.label || element.id}`
      + ' and its analyses, files and comments.';
  }

  return (
    <>
      <AppModal
        show={show}
        onHide={AgentActivityStore.close}
        title="AI agent activity"
        size="xl"
        centered={false}
        className="agent-activity"
        bodyClassName="agent-activity__body"
        showFooter
        closeLabel="Close"
        extendedFooter={footer}
        onEscapeKeyDown={handleEscape}
      >
        {toolbar}
        {(filtersOpen || filtered) && (
          <AgentActivityFilters
            filters={filters}
            options={options}
            active={filtered}
            onChange={(patch) => changeFilter(() => setFilters({ ...filters, ...patch }))}
            onClear={() => changeFilter(() => setFilters(NO_FILTERS))}
          />
        )}
        <div ref={scrollerRef} className="agent-activity__scroller">
          {(actionId || sessionId || element) && (
            <div className="agent-activity__focus">
              {focusText}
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
