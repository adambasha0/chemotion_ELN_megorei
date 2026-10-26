import React from 'react';
import PropTypes from 'prop-types';
import { clientTitle, formatTime } from 'src/components/agentActivity/agentActivityUtils';

export const plural = (count, word) => `${count} ${word}${count === 1 ? '' : 's'}`;

export const sessionShape = PropTypes.shape({
  id: PropTypes.string,
  client_name: PropTypes.string,
  client_version: PropTypes.string,
  api_token_name: PropTypes.string,
  created_at: PropTypes.string,
  action_count: PropTypes.number,
  write_count: PropTypes.number,
});

// Client, token, start and counts of one agent session; children are its buttons.
const AgentSessionHeader = ({ session, children }) => {
  const facts = [
    session.api_token_name && `Token ${session.api_token_name}`,
    session.created_at && `Started ${formatTime(session.created_at)}`,
    session.action_count != null && plural(session.action_count, 'call'),
    session.write_count != null && plural(session.write_count, 'write'),
  ].filter(Boolean);

  return (
    <div className="agent-session__head">
      <div>
        <div className="agent-session__title">{clientTitle(session)}</div>
        <div className="agent-session__facts">{facts.length ? facts.join(' · ') : 'No session recorded'}</div>
      </div>
      {children}
    </div>
  );
};

AgentSessionHeader.propTypes = {
  session: sessionShape.isRequired,
  children: PropTypes.node,
};

AgentSessionHeader.defaultProps = {
  children: null,
};

export default AgentSessionHeader;
