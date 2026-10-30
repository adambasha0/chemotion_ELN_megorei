/* eslint-disable react/forbid-prop-types */
import React, { Component } from 'react';
import PropTypes from 'prop-types';
import {
  Pagination, Spinner, Alert, Form
} from 'react-bootstrap';
import { AgGridReact } from 'ag-grid-react';
import VersionsFetcher from 'src/fetchers/VersionsFetcher';
import VersionsTableChanges from 'src/apps/mydb/elements/details/VersionsTableChanges';
import AgentVersionBadge from 'src/components/agentActivity/AgentVersionBadge';
import AgentVersionPanel from 'src/components/agentActivity/AgentVersionPanel';
import AgentActivityStore from 'src/components/agentActivity/agentActivityStore';
import { isAgentRevertVersion, isAgentVersion } from 'src/components/agentActivity/agentActivityUtils';
import { elementShowOrNew } from 'src/utilities/routesUtils';
import DetailActions from 'src/stores/alt/actions/DetailActions';
import SamplesFetcher from 'src/fetchers/SamplesFetcher';
import ResearchPlansFetcher from 'src/fetchers/ResearchPlansFetcher';
import ScreensFetcher from 'src/fetchers/ScreensFetcher';
import WellplatesFetcher from 'src/fetchers/WellplatesFetcher';
import DeviceDescriptionFetcher from 'src/fetchers/DeviceDescriptionFetcher';
import moment from 'moment';

export default class VersionsTable extends Component {
  constructor(props) {
    super(props);

    this.state = {
      versions: [],
      page: 1,
      pages: 1,
      perPage: 10,
      totalElements: 0,
      TableChangesId: -1,
      renderRevertView: false,
      agentOnly: false,
      agentPanel: null,
      loaded: false,
    };
  }

  componentDidMount() {
    this.fetchVersions();
  }

  handlePagerClick = (eventKey) => {
    this.setState({ TableChangesId: -1, agentPanel: null });
    if (eventKey === 'prev') {
      this.setState((state) => ({
        page: state.page + 1
      }), this.fetchVersions);
    } else {
      this.setState((state) => ({
        page: state.page - 1
      }), this.fetchVersions);
    }
  };

  reloadEntity = () => {
    const {
      id, type, element, parent
    } = this.props;
    const entityType = type.slice(0, -1);

    switch (entityType) {
      case 'sample': {
        SamplesFetcher.fetchById(id).then((result) => {
          parent.setState({ sample: result });
          // The inventory tab stays mounted and keeps its own copy of the chemical, which a revert may have changed.
          parent.chemicalTabRef?.current?.fetchChemical(result);
        });
        break;
      }
      case 'reaction': {
        DetailActions.close(element, true);
        break;
      }
      case 'research_plan': {
        ResearchPlansFetcher.fetchById(id).then((result) => {
          parent.setState({ researchPlan: result });
        });
        break;
      }
      case 'screen': {
        ScreensFetcher.fetchById(id).then((result) => {
          parent.setState({ screen: result });
        });
        break;
      }
      case 'wellplate': {
        WellplatesFetcher.fetchById(id).then((result) => {
          parent.setState({ wellplate: result });
        });
        break;
      }
      case 'device_description': {
        DeviceDescriptionFetcher.fetchById(id).then((result) => {
          parent.setDeviceDescription(result);
        });
        break;
      }
      default:
        // do nothing
    }

    elementShowOrNew({
      type: entityType,
      params: { [`${entityType}ID`]: id }
    });
  };

  handleRevert = (changes) => VersionsFetcher.revert(changes)
    .then(() => this.fetchVersions())
    .then(() => this.reloadEntity())
    .then(() => this.refreshAgentPanel());

  nextPanelKey = () => {
    this.panelKey = (this.panelKey || 0) + 1;
    return this.panelKey;
  };

  // A field revert in History can change the review state of an agent action, so reload the panel and the badge.
  refreshAgentPanel = () => {
    AgentActivityStore.refreshCounts();
    this.setState((state) => (state.agentPanel
      ? { agentPanel: { ...state.agentPanel, key: this.nextPanelKey() } } : null));
  };

  onSelectionChanged = ({ api }) => {
    const selectedRows = api.getSelectedRows();
    const {
      totalElements, pages, page, perPage
    } = this.state;
    const { versions } = this.state;
    if (selectedRows.length === 0) return;
    if (page === pages) {
      this.setState({ TableChangesId: versions.length - selectedRows[0].id, renderRevertView: false });
    } else {
      this.setState({
        TableChangesId: totalElements - (page - 1) * perPage - selectedRows[0].id,
        renderRevertView: false
      });
    }
    const selectedVersion = versions.find((version) => version.id === selectedRows[0].id);
    this.setState({
      agentPanel: isAgentVersion(selectedVersion) || isAgentRevertVersion(selectedVersion)
        ? { key: this.nextPanelKey(), version: selectedVersion }
        : null,
    });
    const updatedVersion = {
      ...selectedVersion,
      changes: selectedVersion.changes.map((change) => ({
        ...change,
        fields: change.fields.map((field) => ({
          ...field,
          previousValue: field.oldValue,
        }))
      }))
    };

    const updatedVersions = versions.map((version) => (version.id === selectedRows[0].id ? updatedVersion : version));

    this.setState({ versions: updatedVersions });
  };

  toggleRevertView = () => this.setState((prevState) => ({ renderRevertView: !prevState.renderRevertView }));

  // The server applies the filter to the whole history, so the list starts again at its newest page.
  handleAgentOnlyChange = (event) => {
    if (this.gridApi) this.gridApi.deselectAll();
    this.setState({
      agentOnly: event.target.checked, page: 1, TableChangesId: -1, renderRevertView: false, agentPanel: null,
    }, this.fetchVersions);
  };

  // An agent revert adds versions, so the selection index is stale; the agent panel stays to show its report.
  handleAgentReverted = () => {
    if (this.gridApi) this.gridApi.deselectAll();
    this.setState({ TableChangesId: -1, renderRevertView: false });
    return this.fetchVersions().then(() => this.reloadEntity());
  };

  fetchVersions() {
    const { type, id } = this.props;
    const { page, agentOnly } = this.state;
    this.requestId = (this.requestId || 0) + 1;
    const { requestId } = this;

    return VersionsFetcher.fetch({
      type, id, page, agentOnly
    }).then((result) => {
      // Only the newest request may fill the table when the filter or page changed meanwhile.
      if (!result || requestId !== this.requestId) return false;

      return this.setState({
        versions: result.elements || [],
        page: result.page || 1,
        pages: result.pages || 1,
        perPage: result.perPage || 10,
        totalElements: result.totalElements || 0,
        loaded: true,
      });
    });
  }

  render() {
    const {
      versions, page, pages, TableChangesId, renderRevertView, agentOnly, agentPanel, loaded
    } = this.state;
    const {
      isEdited, element, type, id
    } = this.props;
    const entityType = type.slice(0, -1);

    if (element.isNew) {
      return (
        <Alert variant="info">
          {`Save the ${entityType} to enable the history tab.`}
        </Alert>
      );
    }

    const pagination = () => (
      <Pagination>
        <Pagination.Item
          previous
          href="#"
          onClick={() => this.handlePagerClick('prev')}
          disabled={page >= pages}
        >
          &larr; Older versions
        </Pagination.Item>
        <Pagination.Item
          next
          href="#"
          onClick={() => this.handlePagerClick('next')}
          disabled={page <= 1}
        >
          Newer versions &rarr;
        </Pagination.Item>
      </Pagination>
    );

    const columns = [
      {
        field: 'id',
        headerName: '#',
        flex: 1,
      },
      {
        field: 'createdAt',
        headerName: 'Modified on',
        valueFormatter: (p) => moment(p.value).format('YYYY-MM-DD HH:mm:ss'),
        tooltipValueGetter: (p) => moment(p.value).fromNow(),
        flex: 3,
      },
      {
        field: 'userName',
        headerName: 'Author',
        flex: 3,
        cellRendererSelector: (p) => (isAgentVersion(p.data) || isAgentRevertVersion(p.data)
          ? { component: AgentVersionBadge } : undefined),
        wrapText: true,
        autoHeight: true,
      },
      {
        field: 'changes',
        headerName: 'Changes',
        valueFormatter: (p) => p.value.map((c) => c.name).join(','),
        flex: 5,
      },
    ];

    return !loaded ? (
      <Spinner animation="border" role="status" variant="primary">
        <span className="visually-hidden">Loading...</span>
      </Spinner>
    ) : (
      <>
        <style>
          {`
            .reset-expansion-style {
              background: white;
            }
          `}
        </style>
        <Form.Check
          type="switch"
          id="versions-agent-only"
          className="mb-2"
          label="AI agent changes only"
          checked={agentOnly}
          onChange={this.handleAgentOnlyChange}
        />
        <div className="ag-theme-balham">
          <AgGridReact
            columnDefs={columns}
            rowData={versions}
            overlayNoRowsTemplate={agentOnly ? 'No AI agent changes in this history.' : 'No versions yet.'}
            onGridReady={({ api }) => { this.gridApi = api; }}
            domLayout="autoHeight"
            tooltipShowDelay="500"
            rowSelection="single"
            onSelectionChanged={this.onSelectionChanged}
          />
          {pagination()}
        </div>
        {agentPanel && (
          <AgentVersionPanel
            key={agentPanel.key}
            version={agentPanel.version}
            element={{ type: entityType, id, label: element.short_label || element.name }}
            onReverted={this.handleAgentReverted}
          />
        )}
        {TableChangesId !== -1 && (
          <VersionsTableChanges
            data={versions[TableChangesId]}
            handleRevert={this.handleRevert}
            isEdited={isEdited}
            renderRevertView={renderRevertView}
            toggleRevertView={this.toggleRevertView}
          />
        )}
      </>
    );
  }
}

VersionsTable.propTypes = {
  type: PropTypes.string.isRequired,
  id: PropTypes.number.isRequired,
  element: PropTypes.object.isRequired,
  parent: PropTypes.object.isRequired,
  isEdited: PropTypes.bool.isRequired,
};
