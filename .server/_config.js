const STAGING_SUPABASE_URL = 'https://ypmbuevfebvtfgldtbrb.supabase.co';

function isPreviewEnvironment() {
  return process.env.VERCEL_ENV === 'preview';
}

function configuredSupabaseUrl() {
  const raw = process.env.SUPABASE_URL;
  if (!raw) throw new Error('SUPABASE_URL is not configured');

  let url;
  try {
    url = new URL(raw);
  } catch {
    throw new Error('SUPABASE_URL is invalid');
  }

  const isSupabaseHost = /^[a-z0-9-]+\.supabase\.co$/i.test(url.hostname);
  const isLocalHost = ['localhost', '127.0.0.1'].includes(url.hostname)
    && process.env.VERCEL_ENV !== 'preview'
    && process.env.NODE_ENV !== 'production';
  if ((!isSupabaseHost && !isLocalHost)
    || (isSupabaseHost && url.protocol !== 'https:')
    || (isSupabaseHost && url.port)
    || (isLocalHost && !['http:', 'https:'].includes(url.protocol))
    || url.username || url.password || url.pathname !== '/' || url.search || url.hash) {
    throw new Error('SUPABASE_URL must be a Supabase project URL');
  }

  if (isPreviewEnvironment() && url.origin !== STAGING_SUPABASE_URL) {
    throw new Error('Vercel Preview must use the configured test Supabase project');
  }
  return url.origin;
}

function isPublicAnonKey(value) {
  if (typeof value !== 'string') return false;
  if (/^sb_publishable_[A-Za-z0-9_-]{20,}$/.test(value)) return true;

  const parts = value.split('.');
  if (parts.length !== 3) return false;
  try {
    const payload = JSON.parse(Buffer.from(parts[1], 'base64url').toString('utf8'));
    return payload.role === 'anon';
  } catch {
    return false;
  }
}

function publicSupabaseConfig() {
  const supabaseUrl = configuredSupabaseUrl();
  const supabaseAnonKey = process.env.SUPABASE_ANON_KEY;
  if (!isPublicAnonKey(supabaseAnonKey)) {
    throw new Error('SUPABASE_ANON_KEY must be a Supabase publishable or anon key');
  }
  return { supabaseUrl, supabaseAnonKey };
}

function assertRazorpayConfig() {
  const keyId = process.env.RAZORPAY_KEY_ID;
  if (!keyId || !process.env.RAZORPAY_KEY_SECRET) {
    throw new Error('Razorpay server configuration is missing');
  }
  if (isPreviewEnvironment() && !keyId.startsWith('rzp_test_')) {
    throw new Error('Vercel Preview requires Razorpay test credentials');
  }
}

function configuredAppUrl() {
  if (isPreviewEnvironment()) {
    const host = process.env.VERCEL_URL;
    if (!host || !/^[a-z0-9.-]+$/i.test(host)) {
      throw new Error('Vercel Preview URL is unavailable');
    }
    return `https://${host}`;
  }
  return process.env.APP_URL || 'https://nilamburvaidyasala.com';
}

module.exports = {
  assertRazorpayConfig,
  configuredAppUrl,
  configuredSupabaseUrl,
  isPreviewEnvironment,
  publicSupabaseConfig
};
