process.env.NODE_ENV = process.env.NODE_ENV || 'development';

const { merge } = require('shakapacker');
const webpackConfig = require('./base');

module.exports = merge(webpackConfig, require('./linkedPackageAliases'));
