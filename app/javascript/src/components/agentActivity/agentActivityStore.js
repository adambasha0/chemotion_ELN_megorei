import AgentActionsFetcher from 'src/fetchers/AgentActionsFetcher';

// Shared by the navbar badge, the activity modal and the Versions tab, which live in separate React trees.
const state = {
  unreviewedCount: 0,
  pendingCount: 0,
  show: false,
  actionId: null,
  sessionId: null,
  element: null,
  apiTokenId: null,
  // Counts the opens, so the view can start afresh on each, also when it is already showing that scope.
  opened: 0,
};
const listeners = new Set();
let pendingRequest = null;

const emit = () => {
  const snapshot = { ...state };
  listeners.forEach((listener) => listener(snapshot));
};

const getState = () => ({ ...state });

// What the navbar badge shows: proposals awaiting approval plus changes to review.
const badgeCount = (snapshot = state) => snapshot.unreviewedCount + snapshot.pendingCount;

const subscribe = (listener) => {
  listeners.add(listener);
  return () => listeners.delete(listener);
};

// Concurrent callers share one request; a failed request keeps the last known counts.
const refreshCounts = () => {
  if (pendingRequest) return pendingRequest;
  pendingRequest = AgentActionsFetcher.fetchCounts()
    .then(({ unreviewed, pending }) => {
      if (unreviewed !== state.unreviewedCount || pending !== state.pendingCount) {
        state.unreviewedCount = unreviewed;
        state.pendingCount = pending;
        emit();
      }
      return badgeCount();
    })
    .catch(() => badgeCount())
    .finally(() => { pendingRequest = null; });
  return pendingRequest;
};

// @param actionId [Number, null] opens the view on this one action instead of the full list
// @param sessionId [String, null] opens the view on the actions of this agent session
// @param element [Object, null] { type, id, label } opens the view on the actions that changed this element;
//   type is the underscored singular name, e.g. 'research_plan'
// @param apiTokenId [Number, null] opens the view on the calls of this agent token
const open = ({
  actionId = null, sessionId = null, element = null, apiTokenId = null,
} = {}) => {
  state.show = true;
  state.actionId = actionId;
  state.sessionId = actionId ? null : sessionId;
  state.element = actionId ? null : element;
  state.apiTokenId = actionId ? null : apiTokenId;
  state.opened += 1;
  emit();
};

const close = () => {
  state.show = false;
  state.actionId = null;
  state.sessionId = null;
  state.element = null;
  state.apiTokenId = null;
  emit();
  return refreshCounts();
};

const showAll = () => {
  state.actionId = null;
  state.sessionId = null;
  state.element = null;
  emit();
};

const showSession = (sessionId) => {
  state.actionId = null;
  state.sessionId = sessionId;
  state.element = null;
  emit();
};

// The review link an agent hands out: any ELN page with ?agent_action=<id>.
const actionIdFromUrl = (search) => {
  const id = parseInt(new URLSearchParams(search).get('agent_action'), 10);
  return Number.isNaN(id) ? null : id;
};

const openFromUrl = (location = window.location) => {
  const actionId = actionIdFromUrl(location.search);
  if (actionId) open({ actionId });
  return actionId;
};

const reset = () => {
  state.unreviewedCount = 0;
  state.pendingCount = 0;
  state.show = false;
  state.actionId = null;
  state.sessionId = null;
  state.element = null;
  state.apiTokenId = null;
  state.opened = 0;
  pendingRequest = null;
  listeners.clear();
};

export default {
  getState, subscribe, badgeCount, refreshCounts, open, close, showAll, showSession, actionIdFromUrl, openFromUrl,
  reset,
};
