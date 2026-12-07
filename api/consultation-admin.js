const dispatch = require('../.server/dispatch');
const admin = require('../.server/handlers/consultation-admin');
const settings = require('../.server/handlers/consultation-settings');

module.exports = (req, res) => dispatch(req, res, { settings }, admin);
