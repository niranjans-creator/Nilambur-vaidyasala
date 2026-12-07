const dispatch = require('../.server/dispatch');
const doctors = require('../.server/handlers/online-doctors');
const slots = require('../.server/handlers/online-slots');

module.exports = (req, res) => dispatch(req, res, { slots }, doctors);
