const { publicSupabaseConfig } = require('../.server/_config');

module.exports = function(req, res) {
  res.setHeader('Cache-Control', 'no-store, private, max-age=0');
  res.setHeader('Pragma', 'no-cache');
  res.setHeader('Content-Type', 'application/json; charset=utf-8');
  if (req.method !== 'GET') {
    res.setHeader('Allow', 'GET');
    res.status(405).json({ error: 'Method not allowed' });
    return;
  }

  try {
    res.status(200).json(publicSupabaseConfig());
  } catch (error) {
    console.error('Public Supabase configuration error:', error.message);
    res.status(503).json({ error: 'Supabase browser configuration is unavailable' });
  }
};
