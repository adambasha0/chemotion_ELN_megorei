import React from 'react';
import PropTypes from 'prop-types';
import { Badge, OverlayTrigger, Tooltip } from 'react-bootstrap';
import AgentActivityStore from 'src/components/agentActivity/agentActivityStore';
import { agentVersionFacts, isAgentRevertVersion } from 'src/components/agentActivity/agentActivityUtils';

// Author cell of a Versions tab entry written by an AI agent (source 'mcp') or by reverting one ('agent_revert').
const AgentVersionBadge = ({ value, data }) => {
  const revert = isAgentRevertVersion(data);
  const text = revert
    ? 'This undid a change of an AI agent. Click to open that agent action.'
    : `${agentVersionFacts(data)}. Click to open it in AI agent activity.`;
  const open = () => { if (data.agentActionId) AgentActivityStore.open({ actionId: data.agentActionId }); };

  return (
    <span className="agent-version-author">
      <span>{value}</span>
      <OverlayTrigger placement="top" overlay={<Tooltip id={`agent-version-${data.id}`}>{text}</Tooltip>}>
        <Badge
          as="button"
          type="button"
          bg={revert ? 'light' : 'info'}
          text={revert ? 'dark' : undefined}
          className={revert ? 'border' : 'border-0'}
          onClick={open}
        >
          {revert ? 'Agent change reverted' : 'AI agent'}
        </Badge>
      </OverlayTrigger>
      {data.approvedBy && (
        <Badge bg="light" text="dark" className="border">{`Approved by ${data.approvedBy}`}</Badge>
      )}
    </span>
  );
};

AgentVersionBadge.propTypes = {
  value: PropTypes.string,
  data: PropTypes.shape({
    id: PropTypes.number,
    source: PropTypes.string,
    client: PropTypes.string,
    agentActionId: PropTypes.number,
    agentTool: PropTypes.string,
    agentReviewState: PropTypes.string,
    approvedBy: PropTypes.string,
  }).isRequired,
};

AgentVersionBadge.defaultProps = {
  value: '',
};

export default AgentVersionBadge;
