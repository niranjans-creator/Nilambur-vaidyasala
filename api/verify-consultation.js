const dispatch = require('../.server/dispatch');
const consultation = require('../.server/handlers/verify-consultation');
const offlineBooking = require('../.server/handlers/verify-offline-booking-payment');

module.exports = (req, res) => dispatch(req, res, { offlineBooking }, consultation);
