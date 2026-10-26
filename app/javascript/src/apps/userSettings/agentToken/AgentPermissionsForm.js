import React from 'react';
import PropTypes from 'prop-types';
import {
  Col, Form, Row, Spinner, ToggleButton, ToggleButtonGroup,
} from 'react-bootstrap';
import { includedViaParent } from 'src/apps/userSettings/agentToken/agentPermissions';

export const formStateShape = PropTypes.shape({
  access: PropTypes.oneOf(['read', 'write']).isRequired,
  approval: PropTypes.bool.isRequired,
  mode: PropTypes.oneOf(['all', 'selected']).isRequired,
  includeShared: PropTypes.bool.isRequired,
  includeSubcollections: PropTypes.bool.isRequired,
  canCreateCollections: PropTypes.bool.isRequired,
  items: PropTypes.objectOf(PropTypes.oneOf(['read', 'write'])).isRequired,
});

const rowShape = PropTypes.shape({
  id: PropTypes.number.isRequired,
  label: PropTypes.string.isRequired,
  depth: PropTypes.number.isRequired,
  ancestors: PropTypes.arrayOf(PropTypes.number).isRequired,
});

const CollectionRow = ({
  row, state, disabled, onToggle, onAccess,
}) => {
  const access = state.items[row.id];
  const selected = access !== undefined;
  const readOnly = state.access === 'read';

  return (
    <div className="agent-token-tree__row" style={{ paddingLeft: `${row.depth * 1.25}rem` }}>
      <Form.Check
        type="checkbox"
        id={`agent-collection-${row.id}`}
        label={row.label}
        checked={selected}
        disabled={disabled}
        onChange={() => onToggle(row.id)}
      />
      <span className="agent-token-tree__access">
        {selected && (
          <ToggleButtonGroup
            type="radio"
            size="sm"
            name={`agent-collection-access-${row.id}`}
            value={readOnly ? 'read' : access}
            onChange={(value) => onAccess(row.id, value)}
          >
            <ToggleButton
              id={`agent-collection-${row.id}-read`}
              value="read"
              variant="outline-secondary"
              disabled={disabled}
            >
              Read
            </ToggleButton>
            <ToggleButton
              id={`agent-collection-${row.id}-write`}
              value="write"
              variant="outline-secondary"
              disabled={disabled || readOnly}
            >
              Write
            </ToggleButton>
          </ToggleButtonGroup>
        )}
        {!selected && includedViaParent(row, state) && <span className="small text-body-secondary">included</span>}
      </span>
    </div>
  );
};

CollectionRow.propTypes = {
  row: rowShape.isRequired,
  state: formStateShape.isRequired,
  disabled: PropTypes.bool.isRequired,
  onToggle: PropTypes.func.isRequired,
  onAccess: PropTypes.func.isRequired,
};

const CollectionTree = ({
  rows, loading, state, disabled, onChange,
}) => {
  const toggle = (id) => {
    const items = { ...state.items };
    if (items[id] === undefined) items[id] = state.access; else delete items[id];
    onChange({ items });
  };
  const setAccess = (id, access) => onChange({ items: { ...state.items, [id]: access } });

  let content = rows.map((row) => (
    <CollectionRow
      key={row.id}
      row={row}
      state={state}
      disabled={disabled}
      onToggle={toggle}
      onAccess={setAccess}
    />
  ));
  if (loading) content = <div className="text-center py-4"><Spinner animation="border" size="sm" /></div>;
  else if (rows.length === 0) content = <div className="text-body-secondary p-2">You have no collections yet.</div>;

  return (
    <div className={`agent-token-tree${disabled ? ' agent-token-tree--disabled' : ''}`} aria-disabled={disabled}>
      {content}
    </div>
  );
};

CollectionTree.propTypes = {
  rows: PropTypes.arrayOf(rowShape).isRequired,
  loading: PropTypes.bool.isRequired,
  state: formStateShape.isRequired,
  disabled: PropTypes.bool.isRequired,
  onChange: PropTypes.func.isRequired,
};

// Options that do not apply stay visible but disabled, so switching access or mode moves nothing.
const AgentPermissionsForm = ({
  state, rows, loadingCollections, problem, onChange,
}) => {
  const readOnly = state.access === 'read';
  const selected = state.mode === 'selected';
  const keptElsewhere = Object.keys(state.items).filter((id) => !rows.some((row) => String(row.id) === id)).length;

  return (
    <>
      <Row className="mb-3">
        <Form.Label column xs={3}>Access</Form.Label>
        <Col xs={9}>
          <ToggleButtonGroup
            type="radio"
            name="agent-token-access"
            value={state.access}
            onChange={(access) => onChange({ access })}
          >
            <ToggleButton id="agent-token-access-read" value="read" variant="outline-primary">Read only</ToggleButton>
            <ToggleButton id="agent-token-access-write" value="write" variant="outline-primary">
              Read &amp; write
            </ToggleButton>
          </ToggleButtonGroup>
          <Form.Check
            type="switch"
            id="agent-token-approval"
            className="mt-3"
            label="Changes need my approval"
            checked={!readOnly && state.approval}
            disabled={readOnly}
            onChange={(event) => onChange({ approval: event.target.checked })}
          />
          <Form.Text className="agent-token-form__help">
            The agent only proposes changes; you approve or reject each one under AI agent activity.
          </Form.Text>
          <Form.Check
            type="switch"
            id="agent-token-create-collections"
            className="mt-2"
            label="May create collections"
            checked={!readOnly && state.canCreateCollections}
            disabled={readOnly}
            onChange={(event) => onChange({ canCreateCollections: event.target.checked })}
          />
        </Col>
      </Row>
      <Row>
        <Form.Label column xs={3}>Collections</Form.Label>
        <Col xs={9}>
          <Form.Check
            type="radio"
            id="agent-token-mode-all"
            name="agent-token-mode"
            className="mt-2"
            label="All my collections"
            checked={!selected}
            onChange={() => onChange({ mode: 'all' })}
          />
          <Form.Check
            type="switch"
            id="agent-token-shared"
            className="agent-token-form__sub"
            label="Include collections shared with me"
            checked={state.includeShared}
            disabled={selected}
            onChange={(event) => onChange({ includeShared: event.target.checked })}
          />
          <Form.Check
            type="radio"
            id="agent-token-mode-selected"
            name="agent-token-mode"
            className="mt-2"
            label="Selected collections"
            checked={selected}
            onChange={() => onChange({ mode: 'selected' })}
          />
          <div className="agent-token-form__sub">
            <Form.Check
              type="switch"
              id="agent-token-subcollections"
              label="Include subcollections"
              checked={state.includeSubcollections}
              disabled={!selected}
              onChange={(event) => onChange({ includeSubcollections: event.target.checked })}
            />
            <CollectionTree
              rows={rows}
              loading={loadingCollections}
              state={state}
              disabled={!selected}
              onChange={onChange}
            />
            <div className="agent-token-form__hint">
              {selected && problem && <span className="text-danger">{problem}</span>}
              {selected && !problem && keptElsewhere > 0
                && `${keptElsewhere} more selected ${keptElsewhere === 1 ? 'collection is' : 'collections are'} `
                  + 'kept (not in your own collections).'}
            </div>
          </div>
        </Col>
      </Row>
    </>
  );
};

AgentPermissionsForm.propTypes = {
  state: formStateShape.isRequired,
  rows: PropTypes.arrayOf(rowShape).isRequired,
  loadingCollections: PropTypes.bool.isRequired,
  problem: PropTypes.string,
  onChange: PropTypes.func.isRequired,
};

AgentPermissionsForm.defaultProps = {
  problem: null,
};

export default AgentPermissionsForm;
