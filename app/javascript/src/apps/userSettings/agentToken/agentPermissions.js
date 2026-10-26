// Form state <-> api_tokens.agent_permissions (claude-work/mcp/agent-permissions-contract.md).

// approval: 'ask' (every write is a proposal), 'direct', or 'per_tool' (toolApproval: tool name => auto|ask|off).
// New agent tokens start safe: read & write, but every change waits for the user's approval.
export const defaultFormState = () => ({
  access: 'write',
  approval: 'ask',
  toolApproval: {},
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
  const toolApproval = { ...((permissions.approval && permissions.approval.tools) || {}) };
  let approval = permissions.write_mode === 'propose' ? 'ask' : 'direct';
  if (Object.keys(toolApproval).length > 0) approval = 'per_tool';
  return {
    access: permissions.access === 'read' ? 'read' : 'write',
    approval,
    toolApproval,
    writeMode: permissions.write_mode === 'direct' ? 'direct' : 'propose',
    mode: collections.mode === 'selected' ? 'selected' : 'all',
    includeShared: permissions.include_shared !== false,
    includeSubcollections: permissions.include_subcollections !== false,
    canCreateCollections: Boolean(permissions.can_create_collections),
    items,
  };
};

// What a write tool does under per-tool approval: its own choice, else what the saved write_mode means for it.
export const toolChoice = (state, toolName) => state.toolApproval[toolName]
  || ((state.writeMode || 'propose') === 'direct' ? 'auto' : 'ask');

// Switching to per tool fills the tools without a choice with the server's recommendation.
// @param tools [Array<Object>] the write tools of GET /users/auth_token/agent_tools
export const withRecommendedChoices = (state, tools) => {
  const toolApproval = { ...state.toolApproval };
  (tools || []).forEach((tool) => {
    if (!toolApproval[tool.name]) toolApproval[tool.name] = tool.recommended || 'ask';
  });
  return toolApproval;
};

// Per tool, every listed tool is sent explicitly and write tools added later default to ask.
const approvalConfig = (state, tools) => {
  if (state.access === 'read' || state.approval !== 'per_tool') {
    return { write_mode: state.approval === 'direct' ? 'direct' : 'propose' };
  }
  const choices = { ...state.toolApproval };
  (tools || []).forEach((tool) => { choices[tool.name] = toolChoice(state, tool.name); });
  return { write_mode: 'propose', approval: { tools: choices } };
};

// A read-only token caps every collection at read, so its items are sent as read.
export const toAgentPermissions = (state, tools = []) => {
  const items = state.mode === 'selected'
    ? Object.entries(state.items).map(([id, access]) => ({
      id: Number(id), access: state.access === 'read' ? 'read' : access,
    }))
    : [];
  return {
    access: state.access,
    ...approvalConfig(state, tools),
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
  const perTool = permissions.approval && Object.keys(permissions.approval.tools || {}).length > 0;
  if (write && perTool) parts.push('approval per tool');
  else if (write) parts.push(permissions.write_mode === 'propose' ? 'approval required' : 'changes without approval');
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
