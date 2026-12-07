function dispatch(req, res, handlers, defaultHandler) {
  const route = typeof req.query?.__dispatch === 'string'
    ? req.query.__dispatch
    : new URL(req.url || '/', 'http://vercel.local').searchParams.get('__dispatch');
  const handler = route
    ? Object.hasOwn(handlers, route) ? handlers[route] : undefined
    : defaultHandler;

  if (!handler) {
    res.status(404).json({ error: 'Not found' });
    return;
  }
  return handler(req, res);
}

module.exports = dispatch;
