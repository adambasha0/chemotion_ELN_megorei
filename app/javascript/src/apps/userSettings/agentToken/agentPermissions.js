// Form state <-> api_tokens.agent_permissions (claude-work/mcp/agent-permissions-contract.md).

// New agent tokens start safe: read & write, but every change waits for the user's approval.
export const defaultFormState = () => ({
  access: 'write',
  approval: true,
  mode: 'all',
  includeShared: true,
  includeSubcollections: true,
  canCreateCollections: false,
  items: {},
});

// @param permissions [Object] a token's agent_permissions
export const formStateFrom = (permissions) => {
  if (!permissions) return defaultFormState();
  const collections = permissions.collections || {};
  const items = {};
  (collections.items || []).forEach((item) => { items[item.id] = item.access; });
  return {
    access: permissions.access === 'read' ? 'read' : 'write',
    approval: permissions.write_mode === 'propose',
    mode: collections.mode === 'selected' ? 'selected' : 'all',
    includeShared: permissions.include_shared !== false,
    includeSubcollections: permissions.include_subcollections !== false,
    canCreateCollections: Boolean(permissions.can_create_collections),
    items,
  };
};

// A read-only token caps every collection at read, so its items are sent as read.
export const toAgentPermissions = (state) => {
  const items = state.mode === 'selected'
    ? Object.entries(state.items).map(([id, access]) => ({
      id: Number(id), access: state.access === 'read' ? 'read' : access,
    }))
    : [];
  return {
    access: state.access,
    write_mode: state.approval ? 'propose' : 'direct',
    collections: { mode: state.mode, items },
    include_subcollections: state.includeSubcollections,
    include_shared: state.includeShared,
    can_create_collections: state.access === 'write' && state.canCreateCollections,
  };
};

// Why the form cannot be saved yet, or null.
export const formProblem = (state) => {
  if (state.mode === 'selected' && Object.keys(state.items).length === 0 && !state.canCreateCollections) {
    return 'Select at least one collection, or allow the agent to create its own.';
  }
  return null;
};

const parentId = (ancestry) => {
  const ids = String(ancestry || '').split('/').filter(Boolean);
  return ids.length ? Number(ids[ids.length - 1]) : null;
};

const byPosition = (a, b) => {
  const pa = a.position == null ? Infinity : a.position;
  const pb = b.position == null ? Infinity : b.position;
  return pa - pb || String(a.label).localeCompare(String(b.label));
};

// Flat own collections (GET /collections "own") as depth-first rows; locked ones such as "All" are left out.
export const collectionRows = (collections) => {
  const usable = (collections || []).filter((collection) => !collection.is_locked);
  const ids = new Set(usable.map((collection) => collection.id));
  const children = new Map();
  usable.forEach((collection) => {
    const parent = ids.has(parentId(collection.ancestry)) ? parentId(collection.ancestry) : null;
    if (!children.has(parent)) children.set(parent, []);
    children.get(parent).push(collection);
  });
  const rows = [];
  const walk = (parent, depth, ancestors) => {
    (children.get(parent) || []).sort(byPosition).forEach((collection) => {
      rows.push({
        id: collection.id, label: collection.label, depth, ancestors,
      });
      walk(collection.id, depth + 1, [...ancestors, collection.id]);
    });
  };
  walk(null, 0, []);
  return rows;
};

// A row the token reaches through a selected ancestor when subcollections are included.
export const includedViaParent = (row, state) => state.includeSubcollections
  && state.items[row.id] === undefined
  && row.ancestors.some((id) => state.items[id] !== undefined);

const plural = (count, word) => `${count} ${word}${count === 1 ? '' : 's'}`;

// One line describing an agent token, e.g. "Read & write · approval required · 2 collections".
export const scopeSummary = (permissions) => {
  if (!permissions) return '';
  const write = permissions.access === 'write';
  const collections = permissions.collections || {};
  const parts = [write ? 'Read & write' : 'Read only'];
  if (write) parts.push(permissions.write_mode === 'propose' ? 'approval required' : 'changes without approval');
  if (collections.mode === 'selected') {
    parts.push(plural((collections.items || []).length, 'collection'));
  } else {
    parts.push(permissions.include_shared === false ? 'all own collections' : 'all collections');
  }
  if (write && permissions.can_create_collections) parts.push('may create collections');
  return parts.join(' · ');
};

// Tooltip naming the selected collections; a missing label means the collection is gone or inaccessible.
export const collectionsTitle = (agentCollections) => (agentCollections || [])
  .map((item) => `${item.label || `Collection ${item.id} (no longer available)`}: ${item.access}`)
  .join('\n');

// `claude mcp add` line for Claude Code; the ELN serves MCP under /api/v1/mcp.
export const claudeCodeCommand = (token, origin = window.location.origin) => 'claude mcp add --transport http '
  + `chemotion ${origin}/api/v1/mcp --header 'Authorization: Bearer ${token}'`;
