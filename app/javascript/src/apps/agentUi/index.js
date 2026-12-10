// RootStore before routesUtils: loading routesUtils first trips a circular import.
import { rootStore } from 'src/stores/mobx/RootStore';
import { aviatorNavigationWithCollectionId } from 'src/utilities/routesUtils';
// Always `import` the package: a `require` loads its CJS build as a second copy with a second store.
import { configureAgentUi, mountOauthConsent } from '@complat/chemotion-mcp-ui';
import AppModal from 'src/components/common/AppModal';
import ElementActions from 'src/stores/alt/actions/ElementActions';
import UserStore from 'src/stores/alt/stores/UserStore';
import { OtpInput } from 'src/components/common/OtpInput';
import { Select } from 'src/components/common/Select';

// The action that loads an open element afresh, per element type.
const FETCH_BY_ID = {
  sample: 'fetchSampleById',
  reaction: 'fetchReactionById',
  wellplate: 'fetchWellplateById',
  screen: 'fetchScreenById',
  research_plan: 'fetchResearchPlanById',
  device_description: 'fetchDeviceDescriptionById',
  cell_line: 'tryFetchCellLineElById',
  vessel: 'fetchVesselElById',
  sequence_based_macromolecule_sample: 'fetchSequenceBasedMacromoleculeSampleById',
};

const isGenericType = (type) => (UserStore.getState().genericEls || []).some(({ name }) => name === type);

configureAgentUi({
  AppModal,
  OtpInput,
  Select,
  notify: (notification) => rootStore.notifications.add(notification),
  navigateToElement: ({ collectionId, routeType, id }) => (
    aviatorNavigationWithCollectionId(collectionId, routeType, id, true, true)
  ),
  // The "Reload" of the hint on an open element an agent changed.
  reloadElement: ({ type, id }) => {
    if (isGenericType(type)) {
      ElementActions.fetchGenericElById(id, type);
    } else if (FETCH_BY_ID[type]) {
      ElementActions[FETCH_BY_ID[type]](id);
    }
  },
  // The lists of the current collection, after an agent changed elements of these types; not while a dialog is
  // open (false: the package asks again later).
  refreshElements: ({ types }) => {
    if (document.querySelector('.modal.show')) return false;
    types.forEach((type) => ElementActions.refreshElements(type));
    return true;
  },
});

// The gem's consent view renders #OauthConsent inside this layout.
mountOauthConsent();
