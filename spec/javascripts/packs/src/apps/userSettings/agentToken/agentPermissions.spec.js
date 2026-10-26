import expect from 'expect';
import {
  claudeCodeCommand, collectionRows, collectionsTitle, defaultFormState, formProblem, formStateFrom,
  includedViaParent, scopeSummary, toAgentPermissions, toolChoice, withRecommendedChoices,
} from 'src/apps/userSettings/agentToken/agentPermissions';

const collection = (id, label, ancestry = '/', extra = {}) => ({
  id, label, ancestry, is_locked: false, position: null, ...extra,
});

describe('agentPermissions', () => {
  it('starts new agent tokens as read & write with approval required on all collections', () => {
    expect(toAgentPermissions(defaultFormState())).toEqual({
      access: 'write',
      write_mode: 'propose',
      collections: { mode: 'all', items: [] },
      include_subcollections: true,
      include_shared: true,
      can_create_collections: false,
    });
  });

  it('round-trips a saved config through the form state', () => {
    const saved = {
      access: 'write',
      write_mode: 'direct',
      collections: { mode: 'selected', items: [{ id: 13, access: 'write' }, { id: 20, access: 'read' }] },
      include_subcollections: false,
      include_shared: false,
      can_create_collections: true,
    };

    expect(toAgentPermissions(formStateFrom(saved))).toEqual(saved);
  });

  describe('per-tool approval', () => {
    const tools = [
      { name: 'create_samples', recommended: 'auto' },
      { name: 'update_sample', recommended: 'ask' },
      { name: 'add_comment' },
    ];
    const saved = {
      access: 'write',
      write_mode: 'propose',
      approval: { tools: { create_samples: 'auto', update_sample: 'off' } },
      collections: { mode: 'all', items: [] },
      include_subcollections: true,
      include_shared: true,
      can_create_collections: false,
    };

    it('round-trips a per-tool config', () => {
      const state = formStateFrom(saved);
      expect(state.approval).toEqual('per_tool');
      expect(toAgentPermissions(state)).toEqual(saved);
    });

    it('shows a tool without a choice as what write_mode means for it', () => {
      const state = formStateFrom(saved);
      expect(toolChoice(state, 'add_comment')).toEqual('ask');
      expect(toolChoice({ ...state, writeMode: 'direct' }, 'add_comment')).toEqual('auto');
    });

    it('sends every listed tool explicitly', () => {
      const state = { ...formStateFrom(saved), writeMode: 'direct' };
      expect(toAgentPermissions(state, tools).approval.tools)
        .toEqual({ create_samples: 'auto', update_sample: 'off', add_comment: 'auto' });
    });

    it('fills missing choices with the recommendation, defaulting to ask', () => {
      const state = { ...defaultFormState(), toolApproval: { update_sample: 'off' } };
      expect(withRecommendedChoices(state, tools))
        .toEqual({ create_samples: 'auto', update_sample: 'off', add_comment: 'ask' });
    });

    it('drops the per-tool map for all ask, all direct and read-only', () => {
      const state = formStateFrom(saved);
      expect(toAgentPermissions({ ...state, approval: 'direct' }, tools)).not.toHaveProperty('approval');
      expect(toAgentPermissions({ ...state, approval: 'ask' }, tools).write_mode).toEqual('propose');
      expect(toAgentPermissions({ ...state, access: 'read' }, tools)).not.toHaveProperty('approval');
    });

    it('says so in the token list line', () => {
      expect(scopeSummary(saved)).toEqual('Read & write · approval per tool · all collections');
    });
  });

  it('caps the selected collections of a read-only token at read and never lets it create collections', () => {
    const state = {
      ...defaultFormState(), access: 'read', mode: 'selected', canCreateCollections: true, items: { 13: 'write' },
    };

    expect(toAgentPermissions(state)).toMatchObject({
      access: 'read',
      collections: { mode: 'selected', items: [{ id: 13, access: 'read' }] },
      can_create_collections: false,
    });
  });

  it('sends no items for all collections, even when some were ticked before switching', () => {
    const state = { ...defaultFormState(), mode: 'all', items: { 13: 'write' } };

    expect(toAgentPermissions(state).collections).toEqual({ mode: 'all', items: [] });
  });

  it('asks for a collection when none is selected and the agent may not create one', () => {
    const state = { ...defaultFormState(), mode: 'selected' };

    expect(formProblem(state)).toMatch(/Select at least one collection/);
    expect(formProblem({ ...state, canCreateCollections: true })).toBeNull();
    expect(formProblem({ ...state, items: { 13: 'read' } })).toBeNull();
    expect(formProblem(defaultFormState())).toBeNull();
  });

  describe('collectionRows', () => {
    it('nests own collections by ancestry, sorted, without locked ones such as All', () => {
      const rows = collectionRows([
        collection(2, 'All', '/', { is_locked: true, position: 0 }),
        collection(21, 'read_elements', '/19/20/'),
        collection(19, 'Sharing Demo'),
        collection(20, 'Permission Levels', '/19/'),
        collection(13, 'project CU1-fuchsia'),
        collection(53, 'Agent UI demo', '/', { position: 9 }),
      ]);

      expect(rows.map((row) => [row.id, row.depth])).toEqual([[53, 0], [13, 0], [19, 0], [20, 1], [21, 2]]);
      expect(rows.find((row) => row.id === 21).ancestors).toEqual([19, 20]);
    });

    it('shows a collection whose parent is not in the list at the top level', () => {
      expect(collectionRows([collection(36, 'Orphan', '/99/')]).map((row) => row.depth)).toEqual([0]);
    });
  });

  it('marks descendants of a selected collection as included only when subcollections count', () => {
    const row = { id: 21, ancestors: [19, 20] };
    const state = { ...defaultFormState(), mode: 'selected', items: { 19: 'read' } };

    expect(includedViaParent(row, state)).toBe(true);
    expect(includedViaParent(row, { ...state, includeSubcollections: false })).toBe(false);
    expect(includedViaParent(row, { ...state, items: { 19: 'read', 21: 'write' } })).toBe(false);
  });

  describe('scopeSummary', () => {
    it('reads like the token list line', () => {
      expect(scopeSummary({
        access: 'write', write_mode: 'propose', collections: { mode: 'selected', items: [{ id: 1 }, { id: 2 }] },
      })).toEqual('Read & write · approval required · 2 collections');
    });

    it('covers read-only, direct writes, own collections only and collection creation', () => {
      expect(scopeSummary({ access: 'read', collections: { mode: 'all', items: [] }, include_shared: true }))
        .toEqual('Read only · all collections');
      expect(scopeSummary({
        access: 'write',
        write_mode: 'direct',
        collections: { mode: 'all', items: [] },
        include_shared: false,
        can_create_collections: true,
      })).toEqual('Read & write · changes without approval · all own collections · may create collections');
    });
  });

  it('names selected collections in a tooltip and flags ones that are gone', () => {
    expect(collectionsTitle([{ id: 13, label: 'project', access: 'write' }, { id: 9, label: null, access: 'read' }]))
      .toEqual('project: write\nCollection 9 (no longer available): read');
  });

  it('builds the Claude Code command for this ELN', () => {
    expect(claudeCodeCommand('chemtoken_abc', 'https://eln.example.org')).toEqual(
      'claude mcp add --transport http chemotion https://eln.example.org/api/v1/mcp '
        + "--header 'Authorization: Bearer chemtoken_abc'",
    );
  });
});
