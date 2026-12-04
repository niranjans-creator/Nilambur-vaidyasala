# PWA testing

Use a local static server (`python3 -m http.server 8080`) and open http://localhost:8080. Do not use real patient data. Local static serving does not implement Vercel APIs or clean URLs; use a separately configured staging environment for integration tests.

- Inspect manifest and service worker in browser developer tools.
- Test install on Android Chrome and iOS Safari (Share > Add to Home Screen).
- Confirm icons, standalone launch and existing navigation.
- Go offline after worker installation; navigate to a page and verify generic offline fallback.
- Inspect Cache Storage: only offline.html should be present. No API, payment or patient responses may be cached by this worker.
- Reconnect and test existing bookings, login, COD orders, online consultations and payment sandbox on staging.
- Test worker update and uninstall. No production deployment or database migration is required for this change.

SVG icons are provisional; validate device support and replace with approved PNG artwork if necessary. Push notifications are not included in this initial version.
