// The agent UI package is linked from ../chemotion_mcp/frontend and has its own node_modules.
// Its imports of these resolve from the ELN's node_modules so the bundle holds one copy of each.
// The rule is limited to the package: other modules (e.g. @mui with its own prop-types) keep theirs.
const fs = require('fs');
const path = require('path');

const SHARED = ['react', 'react-dom', 'react-bootstrap', 'prop-types', 'react-datepicker', 'moment'];
const root = path.resolve(__dirname, '../..');
const linked = path.join(root, 'node_modules', '@complat', 'chemotion-mcp-ui');

module.exports = fs.existsSync(linked) ? {
  module: {
    rules: [{
      include: fs.realpathSync(linked),
      resolve: {
        alias: Object.fromEntries(SHARED.map((name) => [name, path.join(root, 'node_modules', name)])),
      },
    }],
  },
} : {};
