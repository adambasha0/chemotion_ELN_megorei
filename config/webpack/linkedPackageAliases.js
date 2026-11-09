// The agent UI package is linked from ../chemotion_mcp/frontend and has its own node_modules.
// Resolve these from the ELN's node_modules so the bundle holds one copy of each.
const path = require('path');

const SHARED = ['react', 'react-dom', 'react-bootstrap', 'prop-types', 'react-datepicker', 'moment'];
const root = path.resolve(__dirname, '../..');

module.exports = {
  resolve: {
    alias: Object.fromEntries(SHARED.map((name) => [name, path.join(root, 'node_modules', name)])),
  },
};
