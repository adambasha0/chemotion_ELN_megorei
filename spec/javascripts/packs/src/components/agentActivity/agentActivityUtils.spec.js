import expect from 'expect';
import {
  argumentFacts, canAccept, canDecide, canRevert, changeKey, changesTotal, elementTarget, expiryText,
  groupBySession, isExpired, isPreview, isProposal, isRemovedByRevert, isRevertedChange, labelFor,
  previewChangesTotal, previewItems, recentProposals, replaceActions, reportHeadline, reportSummary,
  reviewStateInfo, revertPlan, shortTime, statusInfo, typeLabel, withDetail, NO_FILTERS, emptySearchMessage,
  filterOptions, hasFilters, isoDate, matchLine, searchQuery, snippetSegments,
} from 'src/components/agentActivity/agentActivityUtils';

const write = (overrides = {}) => ({
  id: 1,
  write: true,
  status: 'succeeded',
  review_state: 'unreviewed',
  changes: [{ type: 'Sample', id: 3, action: 'created', label: 'CU1-3', collection_id: 9 }],
  ...overrides,
});

describe('agentActivityUtils', () => {
  describe('canAccept / canRevert', () => {
    it('offers both on an unreviewed write with changes', () => {
      expect(canAccept(write())).toBe(true);
      expect(canRevert(write())).toBe(true);
    });

    it('offers revert but not accept once accepted', () => {
      const action = write({ review_state: 'accepted' });
      expect(canAccept(action)).toBe(false);
      expect(canRevert(action)).toBe(true);
    });

    it('lets a partly reverted action be reverted again', () => {
      expect(canRevert(write({ review_state: 'partially_reverted' }))).toBe(true);
    });

    it('offers neither on a reverted action', () => {
      const action = write({ review_state: 'reverted' });
      expect(canAccept(action)).toBe(false);
      expect(canRevert(action)).toBe(false);
    });

    it('offers nothing on a read call', () => {
      const action = write({ write: false, review_state: 'accepted', changes: [] });
      expect(canAccept(action)).toBe(false);
      expect(canRevert(action)).toBe(false);
    });

    it('offers neither when the call changed nothing', () => {
      expect(canAccept(write({ changes: [] }))).toBe(false);
      expect(canRevert(write({ changes: [] }))).toBe(false);
    });
  });

  describe('elementTarget', () => {
    it('links an element into the collection the backend chose', () => {
      expect(elementTarget({ type: 'ResearchPlan', id: 4, collection_id: 9 })).toEqual({
        href: '/mydb/collection/9/research_plan/4', collectionId: 9, routeType: 'research_plan', id: 4,
      });
    });

    it('links a collection to itself', () => {
      expect(elementTarget({ type: 'Collection', id: 9, collection_id: 9 })).toMatchObject({
        href: '/mydb/collection/9', collectionId: 9, routeType: null,
      });
    });

    it('links a comment to the element it is on', () => {
      expect(elementTarget({
        type: 'Comment', id: 7, collection_id: 9, target_type: 'Reaction', target_id: 3,
      })).toEqual({
        href: '/mydb/collection/9/reaction/3', collectionId: 9, routeType: 'reaction', id: 3,
      });
    });

    it('gives no link without a readable collection or for a sub-record type', () => {
      expect(elementTarget({ type: 'Sample', id: 4, collection_id: null })).toBe(null);
      expect(elementTarget({ type: 'Container', id: 4, collection_id: 9 })).toBe(null);
    });
  });

  describe('groupBySession', () => {
    it('groups consecutive actions of a session and keeps their order', () => {
      const sessions = [{ id: 'a', client_name: 'Claude Code' }, { id: 'b', client_name: 'KI-Toolbox' }];
      const actions = [
        { id: 5, agent_session_id: 'a' },
        { id: 4, agent_session_id: 'a' },
        { id: 3, agent_session_id: 'b' },
        { id: 2, agent_session_id: 'a' },
      ];

      const groups = groupBySession(actions, sessions);

      expect(groups.map((g) => [g.session.client_name, g.actions.map((a) => a.id)])).toEqual([
        ['Claude Code', [5, 4]],
        ['KI-Toolbox', [3]],
        ['Claude Code', [2]],
      ]);
      expect(new Set(groups.map((g) => g.key)).size).toEqual(3);
    });

    it('falls back to the client name of an action without a session', () => {
      const [group] = groupBySession([{ id: 1, agent_session_id: null, client_name: 'curl' }], []);

      expect(group.session).toEqual({ id: null, client_name: 'curl' });
    });
  });

  describe('revert reports', () => {
    const report = [
      { type: 'Sample', id: 3, action: 'created', outcome: 'reverted', message: null },
      { type: 'Reaction', id: 8, action: 'updated', outcome: 'conflict', message: 'Changed by U1 after the agent' },
      { type: 'Container', id: 2, action: 'updated', outcome: 'skipped', message: 'Already reverted' },
    ];

    it('counts outcomes', () => {
      expect(reportSummary(report)).toEqual({
        reverted: 1, conflict: 1, skipped: 1, total: 3,
      });
      expect(reportHeadline(report)).toEqual('Reverted 1 of 3 changes · 1 conflict · 1 skipped');
    });

    it('marks a created record its revert deleted, and only that one', () => {
      expect(isRemovedByRevert({ type: 'Sample', id: 3, action: 'created' }, report)).toBe(true);
      expect(isRemovedByRevert({ type: 'Reaction', id: 8, action: 'updated' }, report)).toBe(false);
      expect(isRemovedByRevert({ type: 'Sample', id: 3, action: 'created' }, null)).toBe(false);
    });

    it('names a report entry by the label of its change', () => {
      const changes = [{ type: 'Reaction', id: 8, label: 'CU1-R8' }];
      expect(labelFor(report[1], changes)).toEqual('CU1-R8');
      expect(labelFor(report[2], changes)).toEqual('Analysis 2');
    });
  });

  it('revertPlan says what happens to each change, last change first', () => {
    const action = write({
      changes: [
        { type: 'Collection', id: 1, action: 'created', label: 'AI run' },
        { type: 'Sample', id: 3, action: 'created', label: 'CU1-3' },
        { type: 'Reaction', id: 8, action: 'updated', label: 'CU1-R8' },
      ],
    });

    expect(revertPlan(action).map((line) => `${line.name} ${line.effect}`)).toEqual([
      'Reaction CU1-R8 goes back to its state before this call',
      'Sample CU1-3 is deleted',
      'Collection AI run is deleted if it is still empty',
    ]);
  });

  it('labels types and review states for people', () => {
    expect(typeLabel('ResearchPlan')).toEqual('Research plan');
    expect(typeLabel('ElementalComposition')).toEqual('Elemental composition');
    expect([typeLabel('Container'), typeLabel('Attachment')]).toEqual(['Analysis', 'File']);
    expect(reviewStateInfo('partially_reverted').label).toEqual('Partly reverted');
    expect(reviewStateInfo('pending').label).toEqual('pending');
  });

  it('shortTime shows the time of day for today and the date otherwise', () => {
    const now = new Date(2026, 9, 26, 15, 0, 0);
    expect(shortTime(new Date(2026, 9, 26, 14, 2, 31).toISOString(), now)).toEqual('14:02:31');
    expect(shortTime(new Date(2026, 9, 24, 9, 5, 0).toISOString(), now)).toEqual('24 Oct, 09:05');
  });

  describe('added_to_collection changes', () => {
    const added = {
      type: 'Sample', id: 7834, action: 'added_to_collection', label: 'CU1-77', collection_id: 60,
      collection_label: 'Project X',
    };

    it('open the element inside the collection it was added to', () => {
      expect(elementTarget(added)).toMatchObject({ href: '/mydb/collection/60/sample/7834', collectionId: 60 });
    });

    it('get a distinct key per collection', () => {
      expect(changeKey(added)).not.toEqual(changeKey({ ...added, collection_id: 61 }));
    });

    it('are planned as removed from that collection on revert', () => {
      const action = write({ changes: [added] });
      expect(revertPlan(action)[0]).toMatchObject({ name: 'Sample CU1-77', effect: 'is removed from Project X' });
    });

    it('match only the report entry of the same collection', () => {
      const report = [{
        type: 'Sample', id: 7834, action: 'added_to_collection', collection_id: 61, outcome: 'reverted',
      }];
      expect(isRevertedChange(added, report)).toBe(false);
      expect(isRevertedChange({ ...added, collection_id: 61 }, report)).toBe(true);
      expect(isRemovedByRevert(added, report)).toBe(false);
    });

    it('do not make the updated entry of the same record look reverted', () => {
      const report = [{ type: 'Sample', id: 7834, action: 'added_to_collection', outcome: 'reverted' }];
      expect(isRevertedChange({ type: 'Sample', id: 7834, action: 'updated' }, report)).toBe(false);
    });
  });

  describe('proposals', () => {
    const now = new Date('2026-10-26T12:00:00Z');
    const proposal = (overrides = {}) => ({
      id: 50,
      tool_name: 'create_samples',
      write: true,
      status: 'pending',
      review_state: 'unreviewed',
      changes: [],
      created_at: '2026-10-26T11:00:00Z',
      expires_at: '2026-11-02T11:00:00Z',
      arguments: { collection_id: 53, samples: [{ smiles: 'CCO', name: 'Ethanol' }] },
      proposal_preview: {
        result: {
          created: 1,
          collection: { id: 53, label: 'Agent UI demo', parent_id: null },
          samples: [{
            id: 9001,
            short_label: 'CU1-90',
            name: 'Ethanol',
            molecule: { id: 1, iupac_name: 'ethanol', sum_formula: 'C2H6O' },
            target_amount: { value: 2, unit: 'g' },
          }],
        },
        changes: [{ type: 'Sample', id: 9001, action: 'created', label: 'CU1-90', collection_id: 53 }],
      },
      ...overrides,
    });

    it('a pending proposal offers neither accept nor revert, only a decision', () => {
      expect(canAccept(proposal())).toBe(false);
      expect(canRevert(proposal())).toBe(false);
      expect(canDecide(proposal(), now)).toBe(true);
      expect(isProposal(proposal())).toBe(true);
    });

    it('is expired by status, or once expires_at has passed while the view was open', () => {
      expect(isExpired(proposal({ status: 'expired' }), now)).toBe(true);
      expect(isExpired(proposal({ expires_at: '2026-10-26T11:59:00Z' }), now)).toBe(true);
      expect(canDecide(proposal({ expires_at: '2026-10-26T11:59:00Z' }), now)).toBe(false);
      expect(isExpired(proposal(), now)).toBe(false);
    });

    it('says when it expires', () => {
      expect(expiryText(proposal(), now)).toEqual('Expires in 7 days');
      expect(expiryText(proposal({ status: 'expired' }), now)).toEqual('Expired');
    });

    it('previews a created record with its name and key fields from the rolled-back result', () => {
      expect(previewItems(proposal())).toEqual([{
        key: changeKey(proposal().proposal_preview.changes[0]),
        verb: 'Create',
        type: 'Sample',
        name: 'Ethanol',
        collection: null,
        facts: ['C2H6O', '2 g'],
        change: proposal().proposal_preview.changes[0],
      }]);
    });

    it('reads stored amounts in a handy unit and leaves out an empty one', () => {
      const sample = (id, amount) => ({ id, name: `S${id}`, molecule: { sum_formula: 'CH4' }, target_amount: amount });
      const action = proposal({
        proposal_preview: {
          result: { samples: [sample(1, { value: 0.005, unit: 'l' }), sample(2, { value: 0, unit: 'g' })] },
          changes: [
            { type: 'Sample', id: 1, action: 'created', label: 'CU1-1', collection_id: 53 },
            { type: 'Sample', id: 2, action: 'created', label: 'CU1-2', collection_id: 53 },
          ],
        },
      });

      expect(previewItems(action).map((item) => item.facts)).toEqual([['CH4', '5 ml'], ['CH4']]);
    });

    it('previews an update with the fields the agent asks to set', () => {
      const action = proposal({
        tool_name: 'update_sample',
        arguments: {
          id: 7834, purity: 0.98, target_amount_value: 1.5, target_amount_unit: 'g', location: 'Shelf 2',
        },
        proposal_preview: {
          result: { id: 7834, type: 'sample', short_label: 'CU1-77', purity: 0.98 },
          changes: [{ type: 'Sample', id: 7834, action: 'updated', label: 'CU1-77', collection_id: 53 }],
        },
      });

      expect(previewItems(action)[0]).toMatchObject({
        verb: 'Update', name: 'CU1-77', facts: ['purity: 98 %', 'target amount: 1.5 g', 'location: Shelf 2'],
      });
    });

    it('previews an addition to a collection with the collection name', () => {
      const action = proposal({
        tool_name: 'add_elements_to_collection',
        proposal_preview: {
          result: {},
          changes: [{
            type: 'Sample', id: 7834, action: 'added_to_collection', label: 'CU1-77', collection_id: 60,
            collection_label: 'Project X',
          }],
        },
      });

      expect(previewItems(action)[0]).toMatchObject({ verb: 'Add', name: 'CU1-77', collection: 'Project X' });
    });

    it('does not take a material of another type with the same id for the record', () => {
      const action = proposal({
        proposal_preview: {
          result: { id: 5, type: 'reaction', name: 'Esterification', status: 'Planned',
            materials: [{ id: 5, type: 'sample', name: 'Acetic acid' }] },
          changes: [{ type: 'Reaction', id: 5, action: 'created', label: 'CU1-R5', collection_id: 53 }],
        },
      });

      expect(previewItems(action)[0]).toMatchObject({ name: 'Esterification', facts: ['Planned'] });
    });

    it('falls back to the arguments when the preview lists no changes', () => {
      const action = proposal({ proposal_preview: { result: null, changes: [] }, arguments: { name: 'Plan A' } });
      expect(previewItems(action)).toEqual([expect.objectContaining({ verb: 'Call with', facts: ['name: Plan A'] })]);
    });

    it('keeps pending proposals and those expired in the last week, newest first', () => {
      const older = proposal({ id: 1, created_at: '2026-10-20T10:00:00Z' });
      const newer = proposal({ id: 2, created_at: '2026-10-26T10:00:00Z' });
      const recent = proposal({
        id: 3, status: 'expired', created_at: '2026-10-18T10:00:00Z', expires_at: '2026-10-25T10:00:00Z',
      });
      const stale = proposal({
        id: 4, status: 'expired', created_at: '2026-10-01T10:00:00Z', expires_at: '2026-10-08T10:00:00Z',
      });

      expect(recentProposals([older, stale, recent, newer], now).map((action) => action.id)).toEqual([2, 1, 3]);
    });
  });

  it('argumentFacts pairs values with units and reads objects with a unit', () => {
    expect(argumentFacts({ id: 1, temperature: { value: 80, unit: '°C' }, dry_run: false, status: 'Running' }))
      .toEqual(['temperature: 80 °C', 'status: Running']);
  });

  it('replaceActions swaps in fresh copies by id', () => {
    const data = { total: 2, actions: [{ id: 1, status: 'pending' }, { id: 2, status: 'pending' }] };
    expect(replaceActions(data, [{ id: 2, status: 'succeeded' }, null])).toEqual({
      total: 2, actions: [{ id: 1, status: 'pending' }, { id: 2, status: 'succeeded' }],
    });
  });

  it('statusInfo names the proposal statuses', () => {
    expect(statusInfo('pending').label).toEqual('Pending approval');
    expect(statusInfo('rejected').label).toEqual('Rejected');
  });

  describe('list previews', () => {
    const sample = (id) => ({ type: 'Sample', id, action: 'created', label: `S-${id}` });
    const many = (count) => Array.from({ length: count }, (_, index) => sample(index + 1));

    it('counts all changes, also those the list left out', () => {
      expect(changesTotal(write({ changes: many(10), changes_total: 14 }))).toEqual(14);
      expect(changesTotal(write())).toEqual(1);
      expect(previewChangesTotal({ proposal_preview: { changes: many(10), changes_total: 25 } })).toEqual(25);
      expect(previewChangesTotal({ proposal_preview: { result: {} } })).toEqual(0);
    });

    it('marks a row whose arguments or changes were shortened', () => {
      expect(isPreview(write())).toBe(false);
      expect(isPreview(write({ changes_total: 1, arguments_truncated: false }))).toBe(false);
      expect(isPreview(write({ arguments_truncated: true }))).toBe(true);
      expect(isPreview(write({ changes: many(10), changes_total: 11 }))).toBe(true);
      expect(isPreview({ changes: [], proposal_preview: { changes: many(10), changes_total: 12 } })).toBe(true);
    });

    it('takes the shortened parts from the full action and keeps the live state of the row', () => {
      const row = write({
        review_state: 'accepted', arguments: { name: 'short…' }, arguments_truncated: true,
        changes: many(10), changes_total: 12,
      });
      const detail = write({ review_state: 'unreviewed', arguments: { name: 'long name' }, changes: many(12) });

      const merged = withDetail(row, detail);

      expect(merged.review_state).toEqual('accepted');
      expect(merged.arguments).toEqual({ name: 'long name' });
      expect(merged.arguments_truncated).toBe(false);
      expect(merged.changes).toHaveLength(12);
      expect(withDetail(row, null)).toBe(row);
    });

    it('keeps the changes of a proposal approved after its detail was loaded', () => {
      const approved = { ...write({ changes: many(2) }), proposal_preview: { changes: many(2) } };
      const detailWhilePending = { changes: [], proposal_preview: { changes: many(2) }, arguments: {} };

      expect(withDetail(approved, detailWhilePending).changes).toHaveLength(2);
    });
  });
});

describe('activity search helpers', () => {
  it('searchQuery trims and folds spaces, and drops a query shorter than two characters', () => {
    expect([searchQuery('  benz   aldehyde '), searchQuery(' b '), searchQuery(null)])
      .toEqual(['benz aldehyde', '', '']);
  });

  it('isoDate gives the picked calendar day', () => {
    expect([isoDate(new Date(2026, 0, 5, 23, 59)), isoDate(null)]).toEqual(['2026-01-05', null]);
  });

  it('hasFilters is true once any filter is set', () => {
    expect([hasFilters(NO_FILTERS), hasFilters({ ...NO_FILTERS, status: 'failed' })]).toEqual([false, true]);
  });

  it('filterOptions turns the dates into days for the fetcher', () => {
    expect(filterOptions({ ...NO_FILTERS, apiTokenId: 3, to: new Date(2026, 9, 30) })).toEqual({
      toolName: null, apiTokenId: 3, status: null, from: null, to: '2026-10-30',
    });
  });

  it('emptySearchMessage names what was searched', () => {
    expect([
      emptySearchMessage({ q: 'nmr', writeOnly: true, unreviewedOnly: false }),
      emptySearchMessage({ q: '', writeOnly: false, unreviewedOnly: true }),
    ]).toEqual(['No writes match "nmr".', 'No unreviewed calls match these filters.']);
  });

  it('snippetSegments splits a snippet into plain and marked text', () => {
    expect(snippetSegments('Benzaldehyde [[batch]] B')).toEqual([
      { text: 'Benzaldehyde ', marked: false, start: 0 },
      { text: 'batch', marked: true, start: 13 },
      { text: ' B', marked: false, start: 22 },
    ]);
  });

  it('matchLine names the field, unless the row already shows that text', () => {
    const match = (field, status = 'succeeded') => matchLine({ status, match: { field, snippet: 'a [[b]]' } });
    expect([match('result').label, match('preview').label, match('error').label]).toEqual([
      'in result', 'in proposal', 'in error',
    ]);
    expect([match('error', 'failed'), match('rejection_reason', 'rejected'), match('tool'), matchLine({})])
      .toEqual([null, null, null, null]);
  });
});
