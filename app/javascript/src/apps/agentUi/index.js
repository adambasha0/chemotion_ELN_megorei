// RootStore before routesUtils: loading routesUtils first trips a circular import.
import { rootStore } from 'src/stores/mobx/RootStore';
import { aviatorNavigationWithCollectionId } from 'src/utilities/routesUtils';
// Always `import` the package: a `require` loads its CJS build as a second copy with a second store.
import { configureAgentUi, mountOauthConsent } from '@complat/chemotion-mcp-ui';
import AppModal from 'src/components/common/AppModal';
import { OtpInput } from 'src/components/common/OtpInput';
import { Select } from 'src/components/common/Select';

configureAgentUi({
  AppModal,
  OtpInput,
  Select,
  notify: (notification) => rootStore.notifications.add(notification),
  navigateToElement: ({ collectionId, routeType, id }) => (
    aviatorNavigationWithCollectionId(collectionId, routeType, id, true, true)
  ),
});

// The gem's consent view renders #OauthConsent inside this layout.
mountOauthConsent();
