import expect from 'expect';
import HistoryVersion from 'src/models/HistoryVersion';

describe('HistoryVersion', () => {
  it('carries the agent fields of a version written through MCP', () => {
    const version = new HistoryVersion({
      id: 1, time: '2026-10-26T14:02:31Z', user: 'U', changes: [], source: 'mcp', agent_action_id: 41, client: 'Claude',
    });
    expect([version.source, version.agentActionId, version.client]).toEqual(['mcp', 41, 'Claude']);
  });

  it('leaves them empty for an ordinary version', () => {
    const version = new HistoryVersion({
      id: 1, time: '2026-10-26T14:02:31Z', user: 'U', changes: [],
    });
    expect([version.source, version.agentActionId, version.client]).toEqual([null, null, null]);
  });

  it('reads the review fields and leaves missing ones null', () => {
    const base = {
      id: 4, time: '2026-10-26T10:36:18.273Z', user: 'User1 Complat', changes: [], source: 'mcp', agent_action_id: 90,
    };
    const full = new HistoryVersion({
      ...base,
      agent_tool: 'update_sample',
      agent_session_id: 's-1',
      agent_review_state: 'accepted',
      approved_by: 'User1 Complat',
    });
    expect(full).toMatchObject({
      agentTool: 'update_sample', agentSessionId: 's-1', agentReviewState: 'accepted', approvedBy: 'User1 Complat',
    });
    expect(new HistoryVersion(base)).toMatchObject({ agentTool: null, agentReviewState: null, approvedBy: null });
  });
});
