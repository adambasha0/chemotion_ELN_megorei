import { parseDate } from 'src/utilities/timezoneHelper';

// Model class name -> mydb route segment; types missing here are shown without a link.
export const ELEMENT_ROUTES = {
  Sample: 'sample',
  Reaction: 'reaction',
  Wellplate: 'wellplate',
  Screen: 'screen',
  ResearchPlan: 'research_plan',
  DeviceDescription: 'device_description',
  CelllineSample: 'cell_line',
  SequenceBasedMacromoleculeSample: 'sequence_based_macromolecule_sample',
};

const TYPE_LABELS = {
  ResearchPlan: 'Research plan',
  DeviceDescription: 'Device description',
  CelllineSample: 'Cell line',
  SequenceBasedMacromoleculeSample: 'Macromolecule sample',
  ReactionsSample: 'Reaction material',
  // Their labels name what they are and the element they belong to, e.g. "HNMR on sample S-1".
  Container: 'Analysis',
  Attachment: 'File',
};

export const typeLabel = (type) => TYPE_LABELS[type]
  || String(type || '').replace(/([a-z])([A-Z])/g, '$1 $2').replace(/ (\w)/g, (m) => m.toLowerCase());

const REVIEW_STATES = {
  unreviewed: { label: 'Unreviewed', bg: 'warning', text: 'dark' },
  accepted: { label: 'Accepted', bg: 'light', text: 'dark' },
  reverted: { label: 'Reverted', bg: 'light', text: 'dark' },
  partially_reverted: { label: 'Partly reverted', bg: 'light', text: 'danger' },
};

export const reviewStateInfo = (state) => REVIEW_STATES[state]
  || { label: String(state || 'unknown').replace(/_/g, ' '), bg: 'light', text: 'dark' };

const REVERTIBLE_STATES = ['unreviewed', 'accepted', 'partially_reverted'];

export const hasChanges = (action) => Array.isArray(action.changes) && action.changes.length > 0;

// How many records the action changed, also when the list sent only the first entries.
export const changesTotal = (action) => Math.max(action.changes_total || 0, (action.changes || []).length);

const previewChanges = (action) => {
  const preview = action.proposal_preview;
  return preview && Array.isArray(preview.changes) ? preview.changes : [];
};

// How many changes a proposal would make, also when the list sent only the first entries.
export const previewChangesTotal = (action) => Math.max(
  (action.proposal_preview && action.proposal_preview.changes_total) || 0,
  previewChanges(action).length,
);

// A list row shortens long arguments and change lists; GET /agent_actions/:id has them in full.
export const isPreview = (action) => Boolean(action.arguments_truncated)
  || changesTotal(action) > (action.changes || []).length
  || previewChangesTotal(action) > previewChanges(action).length;

// The row as listed, with the parts its full version has more of; status and review stay live from the row.
export const withDetail = (action, detail) => {
  if (!detail) return action;
  const full = { ...action };
  if (action.arguments_truncated) {
    full.arguments = detail.arguments;
    full.arguments_truncated = false;
  }
  if ((detail.changes || []).length > (action.changes || []).length) full.changes = detail.changes;
  if (previewChanges(detail).length > previewChanges(action).length) full.proposal_preview = detail.proposal_preview;
  return full;
};

export const canAccept = (action) => Boolean(action.write)
  && hasChanges(action)
  && action.review_state === 'unreviewed';

export const canRevert = (action) => Boolean(action.write)
  && hasChanges(action)
  && REVERTIBLE_STATES.includes(action.review_state);

// Where a changed record opens: { href, collectionId, routeType, id } or null when it cannot be opened.
export const elementTarget = (change) => {
  if (!change || change.id == null) return null;
  if (change.type === 'Collection') {
    if (change.collection_id == null) return null;
    return {
      href: `/mydb/collection/${change.collection_id}`, collectionId: change.collection_id, routeType: null, id: null,
    };
  }
  // A comment opens the element it is on.
  const type = change.target_type || change.type;
  const id = change.target_type ? change.target_id : change.id;
  const routeType = ELEMENT_ROUTES[type];
  if (!routeType || change.collection_id == null || id == null) return null;
  return {
    href: `/mydb/collection/${change.collection_id}/${routeType}/${id}`,
    collectionId: change.collection_id,
    routeType,
    id,
  };
};

// Unique per change: the same record can be added to two collections by one call.
export const changeKey = (change) => [change.type, change.id, change.action, change.collection_id].join('-');

// Swaps in the fresh copies of updated actions; actions not in the list are ignored.
export const replaceActions = (data, updated) => {
  const byId = new Map((updated || []).filter(Boolean).map((action) => [action.id, action]));
  return { ...data, actions: data.actions.map((action) => byId.get(action.id) || action) };
};

const sameCollection = (a, b) => a.action !== 'added_to_collection'
  || String(a.collection_id) === String(b.collection_id);

const sameRecord = (a, b) => a.type === b.type && String(a.id) === String(b.id)
  && (!a.action || !b.action || (a.action === b.action && sameCollection(a, b)));

export const isRevertedChange = (change, report) => (report || [])
  .some((entry) => sameRecord(entry, change) && entry.outcome === 'reverted');

// A created record that its revert removed again cannot be opened any more.
export const isRemovedByRevert = (change, report) => change.action === 'created' && isRevertedChange(change, report);

// Consecutive actions of one session form a group; the list is newest first, so is each group.
export const groupBySession = (actions, sessions) => {
  const byId = new Map((sessions || []).map((session) => [session.id, session]));
  const groups = [];
  (actions || []).forEach((action) => {
    const sessionId = action.agent_session_id || null;
    const last = groups[groups.length - 1];
    if (last && last.sessionId === sessionId) {
      last.actions.push(action);
      return;
    }
    groups.push({
      key: `${sessionId || 'none'}-${action.id}`,
      sessionId,
      session: byId.get(sessionId) || { id: sessionId, client_name: action.client_name },
      actions: [action],
    });
  });
  return groups;
};

export const clientTitle = (session) => [session.client_name || 'Unknown client', session.client_version]
  .filter(Boolean).join(' ');

// Entries of a revert run; History reverts of single records append { via: 'history', at } entries instead.
export const outcomeEntries = (report) => (report || []).filter((entry) => entry && entry.outcome);

export const historyReverts = (report) => (report || []).filter((entry) => entry && entry.via === 'history');

export const reportSummary = (report) => {
  const counts = { reverted: 0, conflict: 0, skipped: 0 };
  const entries = outcomeEntries(report);
  entries.forEach((entry) => {
    if (counts[entry.outcome] !== undefined) counts[entry.outcome] += 1;
  });
  return { ...counts, total: entries.length };
};

export const reportHeadline = (report) => {
  const { reverted, conflict, skipped, total } = reportSummary(report);
  const parts = [`Reverted ${reverted} of ${total} ${total === 1 ? 'change' : 'changes'}`];
  if (conflict) parts.push(`${conflict} ${conflict === 1 ? 'conflict' : 'conflicts'}`);
  if (skipped) parts.push(`${skipped} skipped`);
  return parts.join(' · ');
};

// The label of the change a report entry is about, from the action's own change list.
export const labelFor = (entry, changes) => {
  const change = (changes || []).find((candidate) => sameRecord(candidate, entry));
  return (change && change.label) || `${typeLabel(entry.type)} ${entry.id}`;
};

// One line per change saying what a revert would do to it, in the order the backend processes them.
export const revertPlan = (action) => [...(action.changes || [])].reverse().map((change) => {
  let effect = 'goes back to its state before this call';
  if (change.action === 'created') {
    effect = change.type === 'Collection' ? 'is deleted if it is still empty' : 'is deleted';
  } else if (change.action === 'added_to_collection') {
    effect = `is removed from ${change.collection_label || 'the collection it was added to'}`;
  }
  return {
    key: changeKey(change),
    name: `${typeLabel(change.type)} ${change.label || change.id}`,
    effect,
  };
});

export const formatTime = (value, format = 'D MMM YYYY, HH:mm') => {
  if (!value) return '';
  const date = parseDate(value);
  return date.isValid() ? date.local().format(format) : String(value);
};

// Time of day for today's actions, the date for older ones.
export const shortTime = (value, now = new Date()) => {
  if (!value) return '';
  const date = parseDate(value).local();
  if (!date.isValid()) return String(value);
  return date.isSame(now, 'day') ? date.format('HH:mm:ss') : date.format('D MMM, HH:mm');
};

const STATUSES = {
  succeeded: { label: 'Succeeded', icon: 'fa-check-circle text-body-tertiary' },
  failed: { label: 'Failed', icon: 'fa-times-circle text-danger' },
  pending: { label: 'Pending approval', icon: 'fa-clock-o text-warning' },
  expired: { label: 'Expired', icon: 'fa-clock-o text-body-tertiary' },
  rejected: { label: 'Rejected', icon: 'fa-ban text-body-tertiary' },
};

export const statusInfo = (status) => STATUSES[status] || { label: String(status || ''), icon: 'fa-circle-o' };

const expiresAt = (action) => (action.expires_at ? parseDate(action.expires_at) : null);

export const isExpired = (action, now = new Date()) => action.status === 'expired'
  || (action.status === 'pending' && Boolean(expiresAt(action)) && expiresAt(action).isBefore(now));

export const canDecide = (action, now = new Date()) => action.status === 'pending' && !isExpired(action, now);

export const isProposal = (action) => ['pending', 'expired', 'rejected'].includes(action.status)
  || Boolean(action.proposal_preview);

const EXPIRED_SHOWN_DAYS = 7;

// Pending proposals and those expired within the last week, newest first.
export const recentProposals = (actions, now = new Date()) => (actions || [])
  .filter((action) => action.status === 'pending' || (action.status === 'expired'
    && Boolean(expiresAt(action)) && expiresAt(action).isAfter(parseDate(now).subtract(EXPIRED_SHOWN_DAYS, 'days'))))
  .sort((a, b) => String(b.created_at).localeCompare(String(a.created_at)) || b.id - a.id);

export const expiryText = (action, now = new Date()) => {
  if (isExpired(action, now)) return 'Expired';
  const date = expiresAt(action);
  return date ? `Expires ${date.from(now)}` : '';
};

const snakeCase = (type) => String(type || '').replace(/([a-z])([A-Z])/g, '$1_$2').toLowerCase();

// The record a would-be change refers to inside the rolled-back result, matched by id and by type or key.
const findRecord = (node, change, key = '') => {
  if (!node || typeof node !== 'object') return null;
  if (Array.isArray(node)) {
    return node.reduce((found, item) => found || findRecord(item, change, key), null);
  }
  const type = snakeCase(change.type);
  const typeMatches = node.type ? node.type === type : [type, `${type}s`].includes(key) || key === '';
  if (String(node.id) === String(change.id) && typeMatches) return node;
  return Object.entries(node).reduce((found, [k, v]) => found || findRecord(v, change, k), null);
};

const formatNumber = (value) => String(Number(Number(value).toPrecision(6)));

const SMALLER_UNITS = { g: 'mg', l: 'ml', mol: 'mmol' };

// Amounts are stored in g, l or mol; 0.005 l reads as 5 ml, and an empty amount is left out.
const amountText = (amount) => {
  const value = Number(amount && amount.value);
  if (!amount || !amount.unit || !(value > 0)) return null;
  if (value < 1 && SMALLER_UNITS[amount.unit]) return `${formatNumber(value * 1000)} ${SMALLER_UNITS[amount.unit]}`;
  return `${formatNumber(value)} ${amount.unit}`;
};

const valueText = (value) => {
  if (value === null || value === undefined || value === '') return null;
  if (typeof value === 'number') return formatNumber(value);
  if (typeof value === 'string') return value.length > 60 ? `${value.slice(0, 57)}...` : value;
  if (typeof value === 'boolean') return value ? 'yes' : 'no';
  if (Array.isArray(value)) return `${value.length} ${value.length === 1 ? 'item' : 'items'}`;
  if (value.value !== undefined) return [valueText(value.value), value.unit].filter(Boolean).join(' ');
  return null;
};

const SKIPPED_ARGUMENTS = ['id', 'dry_run'];

// "target_amount_value: 2, target_amount_unit: g" reads as "target amount: 2 g"; purity is a fraction.
export const argumentFacts = (args) => Object.entries(args || {})
  .filter(([key]) => !SKIPPED_ARGUMENTS.includes(key)
    && !(key.endsWith('_unit') && args[key.replace(/_unit$/, '_value')] !== undefined))
  .map(([key, value]) => {
    let name = key;
    let text = valueText(value);
    if (key.endsWith('_value')) {
      name = key.replace(/_value$/, '');
      text = [text, args[`${name}_unit`]].filter(Boolean).join(' ');
    } else if (key === 'purity' && typeof value === 'number') {
      text = `${formatNumber(value * 100)} %`;
    }
    return text && `${name.replace(/_/g, ' ')}: ${text}`;
  })
  .filter(Boolean);

const recordFacts = (record) => [
  record.molecule && (record.molecule.sum_formula || record.molecule.iupac_name),
  amountText(record.target_amount),
  record.purity != null && record.purity !== 1 && `purity ${formatNumber(record.purity * 100)} %`,
  record.status,
  record.location,
].filter(Boolean);

// For an update, what the agent asks to set: the call's own arguments when they target this record.
const updateFacts = (args, change) => (args && String(args.id) === String(change.id) ? argumentFacts(args) : []);

const VERBS = { created: 'Create', updated: 'Update', added_to_collection: 'Add' };

// Readable lines for the records a proposal would create or change; falls back to the arguments.
export const previewItems = (action) => {
  const preview = action.proposal_preview || {};
  const changes = Array.isArray(preview.changes) ? preview.changes : [];
  const result = preview.result !== undefined ? preview.result : preview.result_summary;
  if (changes.length === 0) {
    const facts = argumentFacts(action.arguments);
    return facts.length ? [{
      key: 'arguments', verb: 'Call with', type: '', name: '', collection: null, facts, change: null,
    }] : [];
  }
  return changes.map((change) => {
    const record = findRecord(result, change) || {};
    const updates = change.action === 'updated' ? updateFacts(action.arguments, change) : [];
    const name = change.action === 'created'
      ? (record.name || record.label || change.label || '')
      : (change.label || record.short_label || record.name || String(change.id));
    return {
      key: changeKey(change),
      verb: VERBS[change.action] || change.action,
      type: typeLabel(change.type),
      name,
      collection: change.action === 'added_to_collection' ? change.collection_label : null,
      facts: (updates.length ? updates : recordFacts(record)).slice(0, 4),
      change,
    };
  });
};

// History (Versions) entries written by an AI agent through MCP, or by reverting an agent action.
export const isAgentVersion = (version) => Boolean(version) && version.source === 'mcp';

export const isAgentRevertVersion = (version) => Boolean(version) && version.source === 'agent_revert';

// Facts of an agent version for its tooltip; fields the backend does not send are left out.
export const agentVersionFacts = (version, { withState = true } = {}) => [
  version.client || 'AI agent',
  version.agentTool,
  withState && version.agentReviewState && reviewStateInfo(version.agentReviewState).label,
].filter(Boolean).join(' · ');

export const prettyJson = (value) => {
  if (value === null || value === undefined || value === '') return '';
  if (typeof value === 'string') return value;
  return JSON.stringify(value, null, 2);
};

// Search and filter row of the activity view.
export const MIN_QUERY = 2;

export const STATUS_FILTERS = ['succeeded', 'failed', 'pending', 'rejected', 'expired'];

export const NO_FILTERS = {
  toolName: null, apiTokenId: null, status: null, from: null, to: null,
};

export const hasFilters = (filters) => Object.keys(NO_FILTERS).some((key) => Boolean(filters[key]));

// The query the server is sent: trimmed, or empty while it is too short to search.
export const searchQuery = (text) => {
  const query = (text || '').trim().replace(/\s+/g, ' ');
  return query.length >= MIN_QUERY ? query : '';
};

// A picked calendar day as YYYY-MM-DD; the server reads a date-only "to" as the whole day.
export const isoDate = (date) => {
  if (!date) return null;
  const pad = (number) => String(number).padStart(2, '0');
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
};

// The filters as fetcher options.
export const filterOptions = (filters) => ({
  toolName: filters.toolName, apiTokenId: filters.apiTokenId, status: filters.status,
  from: isoDate(filters.from), to: isoDate(filters.to),
});

// 'research_plan' -> 'research plan'
export const elementTypeName = (type) => String(type || '').replace(/_/g, ' ').toLowerCase();

export const emptySearchMessage = ({ q, writeOnly, unreviewedOnly }) => {
  const noun = `${unreviewedOnly ? 'unreviewed ' : ''}${writeOnly ? 'writes' : 'calls'}`;
  return q ? `No ${noun} match "${q}".` : `No ${noun} match these filters.`;
};

const MATCH_FIELDS = {
  arguments: 'in arguments',
  result: 'in result',
  preview: 'in proposal',
  error: 'in error',
  rejection_reason: 'in rejection reason',
};

// "a [[b]] c" -> [{ text: 'a ', marked: false, start: 0 }, { text: 'b', marked: true, start: 2 }, ...]
export const snippetSegments = (snippet) => {
  let start = 0;
  return String(snippet || '').split(/(\[\[.*?\]\])/)
    .filter((part) => part !== '')
    .map((part) => {
      const marked = part.startsWith('[[') && part.endsWith(']]');
      const segment = { text: marked ? part.slice(2, -2) : part, marked, start };
      start += part.length;
      return segment;
    });
};

// Where a search matched, unless the row shows that text already (the error of a failed call, a rejection reason).
export const matchLine = (action) => {
  const { match } = action;
  if (!match || !match.snippet || !MATCH_FIELDS[match.field]) return null;
  if (match.field === 'error' && action.status === 'failed') return null;
  if (match.field === 'rejection_reason' && action.status === 'rejected') return null;
  return { label: MATCH_FIELDS[match.field], segments: snippetSegments(match.snippet) };
};
