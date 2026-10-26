import { useEffect, useState } from 'react';
import AgentActionsFetcher from 'src/fetchers/AgentActionsFetcher';
import { isPreview, withDetail } from 'src/components/agentActivity/agentActivityUtils';

// The full version of a listed action, fetched once it is wanted (Details opened, all changes asked for).
// @return [Object] action (the row merged with its full version), loading, error and retry
const useActionDetail = (action, wanted) => {
  const [state, setState] = useState({ id: null, detail: null, error: null });
  const settled = state.id === action.id;
  const loading = Boolean(wanted) && !settled && isPreview(action);

  useEffect(() => {
    if (!loading) return undefined;
    let cancelled = false;
    AgentActionsFetcher.fetchAction(action.id)
      .then((detail) => { if (!cancelled) setState({ id: action.id, detail, error: null }); })
      .catch((e) => {
        if (!cancelled) setState({ id: action.id, detail: null, error: e.message || 'Request failed' });
      });
    return () => { cancelled = true; };
  }, [loading, action.id]);

  return {
    action: withDetail(action, settled ? state.detail : null),
    loading,
    error: settled ? state.error : null,
    retry: () => setState({ id: null, detail: null, error: null }),
  };
};

export default useActionDetail;
