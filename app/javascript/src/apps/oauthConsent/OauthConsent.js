import React, { useEffect, useState } from 'react';
import PropTypes from 'prop-types';
import {
  Alert, Badge, Button, Card, Col, Form, Row,
} from 'react-bootstrap';
import UsersFetcher from 'src/fetchers/UsersFetcher';
import CollectionsFetcher from 'src/fetchers/CollectionsFetcher';
import AgentPermissionsForm from 'src/apps/userSettings/agentToken/AgentPermissionsForm';
import {
  collectionRows, defaultFormState, formProblem, formStateFrom, toAgentPermissions,
} from 'src/apps/userSettings/agentToken/agentPermissions';

const HiddenFields = ({ fields }) => Object.entries(fields).map(([name, value]) => (
  <input key={name} type="hidden" name={name} value={value} />
));

// The client describes itself; only the host serving a metadata document client ID is checked.
const ClientDetails = ({ client }) => (
  <dl className="oauth-consent__client">
    {client.uri && (
      <>
        <dt>Website</dt>
        <dd>{`${client.uri} (stated by the app)`}</dd>
      </>
    )}
    <dt>Client ID</dt>
    <dd className="text-break">
      {client.clientId}
      {client.registration === 'dcr' && ' (registered by the app itself)'}
    </dd>
    <dt>Returns to</dt>
    <dd>{client.redirectTo}</dd>
  </dl>
);

const clientShape = PropTypes.shape({
  name: PropTypes.string.isRequired,
  uri: PropTypes.string,
  clientId: PropTypes.string.isRequired,
  registration: PropTypes.oneOf(['cimd', 'dcr']).isRequired,
  redirectTo: PropTypes.string.isRequired,
});

ClientDetails.propTypes = { client: clientShape.isRequired };

// Consent page of the OAuth authorization endpoint (Oauth::AuthorizationsController): the user picks what the app
// may do, as for an AI agent token. The form posts natively so the server can redirect back to the app.
const OauthConsent = ({
  action, authenticityToken, params, client, userName, blocked, error, permissions, days: initialDays, maxDays,
}) => {
  const [state, setState] = useState(() => (permissions ? formStateFrom(permissions) : defaultFormState()));
  const [days, setDays] = useState(initialDays);
  const [collections, setCollections] = useState({ rows: [], loading: true });
  const [tools, setTools] = useState([]);

  useEffect(() => {
    if (blocked) return undefined;
    let cancelled = false;
    CollectionsFetcher.fetchCollections()
      .then((json) => collectionRows((json && json.own) || []))
      .catch(() => [])
      .then((rows) => { if (!cancelled) setCollections({ rows, loading: false }); });
    UsersFetcher.fetchAgentTools()
      .catch(() => [])
      .then((list) => { if (!cancelled) setTools(list); });
    return () => { cancelled = true; };
  }, [blocked]);

  const problem = formProblem(state);
  const daysValid = Number.isInteger(days) && days >= 1 && days <= maxDays;

  return (
    <div className="oauth-consent">
      <Card>
        <Card.Header as="h5">Connect an AI app to Chemotion</Card.Header>
        <Card.Body>
          <Form method="post" action={action}>
            <HiddenFields
              fields={{
                ...params,
                authenticity_token: authenticityToken,
                agent_permissions: JSON.stringify(toAgentPermissions(state, tools)),
              }}
            />
            <p>
              <strong>{client.name}</strong>
              <Badge bg="light" text="dark" className="ms-2 border">unverified</Badge>
              {` wants to work in Chemotion as an AI agent for ${userName}.`}
            </p>
            <ClientDetails client={client} />
            {error && <Alert variant="danger">{error}</Alert>}
            {blocked ? <Alert variant="warning">{blocked}</Alert> : (
              <>
                <hr />
                <AgentPermissionsForm
                  state={state}
                  rows={collections.rows}
                  loadingCollections={collections.loading}
                  problem={problem}
                  tools={tools}
                  onChange={(patch) => setState((current) => ({ ...current, ...patch }))}
                />
                <Row className="mt-3">
                  <Form.Label column xs={3} htmlFor="oauth-consent-days">Days valid</Form.Label>
                  <Col xs={3}>
                    <Form.Control
                      id="oauth-consent-days"
                      name="expires_in_days"
                      type="number"
                      min={1}
                      max={maxDays}
                      value={Number.isNaN(days) ? '' : days}
                      isInvalid={!daysValid}
                      onKeyDown={(event) => { if (event.key === 'Enter') event.preventDefault(); }}
                      onChange={(event) => setDays(parseInt(event.target.value, 10))}
                    />
                  </Col>
                </Row>
                <p className="text-body-secondary mt-3 mb-0">
                  The app is listed under Account settings &gt; API tokens, where you can change these permissions
                  or revoke it. What it does is listed under AI agent activity.
                </p>
              </>
            )}
            <div className="oauth-consent__actions">
              <Button type="submit" name="decision" value="deny" variant="outline-secondary">
                {blocked ? 'Back to the app' : 'Deny'}
              </Button>
              {!blocked && (
                <Button
                  type="submit"
                  name="decision"
                  value="allow"
                  variant="primary"
                  disabled={Boolean(problem) || !daysValid}
                >
                  Allow
                </Button>
              )}
            </div>
          </Form>
        </Card.Body>
      </Card>
    </div>
  );
};

OauthConsent.propTypes = {
  action: PropTypes.string.isRequired,
  authenticityToken: PropTypes.string.isRequired,
  params: PropTypes.objectOf(PropTypes.string).isRequired,
  client: clientShape.isRequired,
  userName: PropTypes.string.isRequired,
  blocked: PropTypes.string,
  error: PropTypes.string,
  permissions: PropTypes.shape({}),
  days: PropTypes.number,
  maxDays: PropTypes.number.isRequired,
};

OauthConsent.defaultProps = {
  blocked: null,
  error: null,
  permissions: null,
  days: 30,
};

export default OauthConsent;
