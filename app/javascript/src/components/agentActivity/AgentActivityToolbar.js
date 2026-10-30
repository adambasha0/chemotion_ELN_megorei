import React from 'react';
import PropTypes from 'prop-types';
import {
  Button, Form, InputGroup, ToggleButton, ToggleButtonGroup,
} from 'react-bootstrap';
import DatePicker from 'react-datepicker';
import { Select } from 'src/components/common/Select';
import { STATUS_FILTERS, statusInfo } from 'src/components/agentActivity/agentActivityUtils';

// Search box, scope toggles and the Filters button above the activity list.
export const AgentActivityToolbar = ({
  search, onSearchChange, onSearchSubmit, onSearchClear,
  writeOnly, onWriteOnlyChange, unreviewedOnly, onUnreviewedOnlyChange,
  filtersOpen, filtersActive, onToggleFilters,
}) => (
  <div className="agent-activity__toolbar">
    <div className="agent-activity__search">
      <i className="fa fa-search agent-activity__search-icon" aria-hidden="true" />
      <Form.Control
        id="agent-activity-search"
        size="sm"
        value={search}
        placeholder="Search tools, arguments, results, errors"
        aria-label="Search the agent activity"
        autoComplete="off"
        onChange={(event) => onSearchChange(event.target.value)}
        onKeyDown={(event) => { if (event.key === 'Enter') onSearchSubmit(); }}
      />
      {search && (
        <button
          type="button"
          className="agent-activity__search-clear"
          aria-label="Clear search"
          onClick={onSearchClear}
        >
          <i className="fa fa-times-circle" aria-hidden="true" />
        </button>
      )}
    </div>
    <ToggleButtonGroup
      type="radio"
      name="agent-activity-scope"
      size="sm"
      value={writeOnly ? 'writes' : 'all'}
      onChange={(value) => onWriteOnlyChange(value === 'writes')}
    >
      <ToggleButton id="agent-activity-writes" value="writes" variant="outline-secondary">Writes only</ToggleButton>
      <ToggleButton id="agent-activity-all" value="all" variant="outline-secondary">All calls</ToggleButton>
    </ToggleButtonGroup>
    <Form.Check
      type="switch"
      id="agent-activity-unreviewed"
      label="Unreviewed only"
      checked={unreviewedOnly}
      onChange={(event) => onUnreviewedOnlyChange(event.target.checked)}
    />
    <Button
      size="sm"
      variant={filtersActive ? 'primary' : 'light'}
      className="agent-activity__filters-toggle"
      active={filtersOpen}
      aria-expanded={filtersOpen}
      aria-controls="agent-activity-filters"
      onClick={onToggleFilters}
    >
      <i className="fa fa-filter me-1" aria-hidden="true" />
      Filters
    </Button>
  </div>
);

AgentActivityToolbar.propTypes = {
  search: PropTypes.string.isRequired,
  onSearchChange: PropTypes.func.isRequired,
  onSearchSubmit: PropTypes.func.isRequired,
  onSearchClear: PropTypes.func.isRequired,
  writeOnly: PropTypes.bool.isRequired,
  onWriteOnlyChange: PropTypes.func.isRequired,
  unreviewedOnly: PropTypes.bool.isRequired,
  onUnreviewedOnlyChange: PropTypes.func.isRequired,
  filtersOpen: PropTypes.bool.isRequired,
  filtersActive: PropTypes.bool.isRequired,
  onToggleFilters: PropTypes.func.isRequired,
};

const toolOptions = (tools) => [
  { label: 'Writes', options: tools.filter((tool) => tool.write) },
  { label: 'Reads', options: tools.filter((tool) => !tool.write) },
].map((group) => ({
  ...group, options: group.options.map((tool) => ({ value: tool.name, label: tool.name })),
})).filter((group) => group.options.length > 0);

const tokenOptions = (tokens) => tokens.map((token) => ({
  value: token.id, label: token.revoked ? `${token.name} (revoked)` : token.name,
}));

const STATUS_OPTIONS = STATUS_FILTERS.map((status) => ({ value: status, label: statusInfo(status).label }));

const selected = (options, value) => options.flatMap((option) => option.options || [option])
  .find((option) => option.value === value) || null;

// The filter row; `options` is null until the choices have loaded.
export const AgentActivityFilters = ({
  filters, options, active, onChange, onClear,
}) => {
  const tools = toolOptions(options ? options.tools : []);
  const tokens = tokenOptions(options ? options.apiTokens : []);
  const datePicker = (key, placeholder) => (
    <DatePicker
      selected={filters[key]}
      placeholderText={placeholder}
      onChange={(date) => onChange({ [key]: date })}
      isClearable
      dateFormat="dd-MM-yy"
      popperPlacement="bottom-start"
    />
  );
  return (
    <div id="agent-activity-filters" className="agent-activity__filters">
      <Select
        size="sm"
        aria-label="Tool"
        placeholder="Tool: any"
        isClearable
        isLoading={!options}
        options={tools}
        value={selected(tools, filters.toolName)}
        onChange={(option) => onChange({ toolName: option ? option.value : null })}
      />
      <Select
        size="sm"
        aria-label="Agent"
        placeholder="Agent: any"
        isClearable
        isLoading={!options}
        options={tokens}
        value={selected(tokens, filters.apiTokenId)}
        onChange={(option) => onChange({ apiTokenId: option ? option.value : null })}
      />
      <Select
        size="sm"
        aria-label="Status"
        placeholder="Status: any"
        isClearable
        options={STATUS_OPTIONS}
        value={selected(STATUS_OPTIONS, filters.status)}
        onChange={(option) => onChange({ status: option ? option.value : null })}
      />
      <InputGroup size="sm" className="agent-activity__dates">
        {datePicker('from', 'From')}
        {datePicker('to', 'To')}
      </InputGroup>
      <Button size="sm" variant="light" className={active ? undefined : 'invisible'} onClick={onClear}>
        <i className="fa fa-times-circle me-1" aria-hidden="true" />
        Clear
      </Button>
    </div>
  );
};

AgentActivityFilters.propTypes = {
  filters: PropTypes.shape({
    toolName: PropTypes.string,
    apiTokenId: PropTypes.number,
    status: PropTypes.string,
    from: PropTypes.instanceOf(Date),
    to: PropTypes.instanceOf(Date),
  }).isRequired,
  options: PropTypes.shape({
    tools: PropTypes.arrayOf(PropTypes.shape({ name: PropTypes.string, write: PropTypes.bool })),
    apiTokens: PropTypes.arrayOf(PropTypes.shape({
      id: PropTypes.number, name: PropTypes.string, revoked: PropTypes.bool,
    })),
  }),
  active: PropTypes.bool.isRequired,
  onChange: PropTypes.func.isRequired,
  onClear: PropTypes.func.isRequired,
};

AgentActivityFilters.defaultProps = {
  options: null,
};
