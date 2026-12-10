import React, { Component, useContext } from 'react';
import { observer } from 'mobx-react';

import ElementDragLayer from 'src/components/ElementDragLayer';
import Sidebar from 'src/apps/mydb/mainNavigation/sidebar/Sidebar';
import Topbar from 'src/apps/mydb/mainNavigation/topbar/Topbar';

import FlowViewerModal from 'src/apps/generic/FlowViewerModal';
import Elements from 'src/apps/mydb/elements/Elements';
import ErrorBoundary from 'src/components/common/ErrorBoundary';
import InboxModal from 'src/apps/mydb/inbox/InboxModal';
import Calendar from 'src/components/calendar/Calendar';
import LoadingModal from 'src/components/common/LoadingModal';
import ProgressModal from 'src/components/common/ProgressModal';
import Notifications from 'src/components/Notifications';
import SampleTaskInbox from 'src/components/sampleTaskInbox/SampleTaskInbox';
import WorkshopGuideDrawer from 'src/components/workshopGuide/WorkshopGuideDrawer';
import UIActions from 'src/stores/alt/actions/UIActions';
import UserActions from 'src/stores/alt/actions/UserActions';
import InboxActions from 'src/stores/alt/actions/InboxActions';
import { StoreContext } from 'src/stores/mobx/RootStore';
import OnEventListen from 'src/utilities/UserTemplatesHelpers';

// The weighing tasks and the calendar stay mounted while closed, so their boundaries follow the
// show flag; it is read here, not in App, so that opening one does not render the app again.
const SampleTaskInboxBoundary = observer(() => {
  const { sampleTasks } = useContext(StoreContext);
  return (
    <ErrorBoundary show={sampleTasks.inboxVisible} onHide={sampleTasks.hideSampleTaskInbox}>
      <SampleTaskInbox />
    </ErrorBoundary>
  );
});

const CalendarBoundary = observer(() => {
  const { calendar } = useContext(StoreContext);
  return (
    <ErrorBoundary show={calendar.show_calendar} onHide={() => calendar.closeCalendar()}>
      <Calendar />
    </ErrorBoundary>
  );
});

class App extends Component {
  componentDidMount() {
    UserActions.fetchOlsRxno();
    UserActions.fetchOlsChmo();
    UserActions.fetchOlsBao();
    UserActions.fetchProfile();
    UserActions.setUsertemplates();
    UserActions.fetchUserLabels();
    UserActions.fetchGenericEls();
    UserActions.fetchSegmentKlasses();
    UserActions.fetchDatasetKlasses();
    UserActions.fetchUnitsSystem();
    UserActions.fetchEditors();
    UserActions.fetchKetcherOptions();
    UIActions.initialize.defer();
    this.patchExternalLibraries();

    window.addEventListener('storage', this.handleStorageChange);

    // user templates
    this.removeLocalStorageEventListener();
    this.storageListener();
  }

  componentWillUnmount() {
    this.removeLocalStorageEventListener();
  }

  removeLocalStorageEventListener() {
    window.removeEventListener('storage', this.storageListener);
  }

  storageListener() {
    window.addEventListener(
      'storage',
      OnEventListen,
      false
    );
  }

  patchExternalLibraries() {
    const { plugins } = require('@citation-js/core');
    plugins.input.add('@doi/api', {
      parseType: {
        dataType: 'String',
        predicate: /\b(https?:\/\/(?:dx\.)?doi\.org\/(10[.][0-9]{4,}(?:[.][0-9]+)*\/(?:(?!["&\'])\S)+))\b/i,
        extends: '@else/url'
      }
    });

    plugins.input.add('@doi/id', {
      parseType: {
        dataType: 'String',
        predicate: /\b(10[.][0-9]{4,}(?:[.][0-9]+)*\/(?:(?!["&\'])\S)+)\b/
      }
    });
  }

  renderContent() {
    return (
      <div className="mydb-app d-flex vh-100">
        <Sidebar />
        <div className="d-flex flex-column flex-grow-1">
          <Topbar />
          <ErrorBoundary>
            <Elements />
          </ErrorBoundary>
        </div>
      </div>
    );
  }

  renderModals() {
    return (
      <>
        <ErrorBoundary><Notifications /></ErrorBoundary>
        <LoadingModal />
        <ProgressModal />
        <ErrorBoundary onHide={() => UIActions.showGenericWorkflowModal(false)}>
          <FlowViewerModal />
        </ErrorBoundary>
        <ErrorBoundary onHide={InboxActions.toggleInboxModal}>
          <InboxModal />
        </ErrorBoundary>
        <SampleTaskInboxBoundary />
        <CalendarBoundary />
        <ErrorBoundary><WorkshopGuideDrawer /></ErrorBoundary>
      </>
    );
  }

  render() {
    return (
      <>
        <ElementDragLayer />
        {this.renderContent()}
        {this.renderModals()}
      </>
    );
  }
}

export default App;
