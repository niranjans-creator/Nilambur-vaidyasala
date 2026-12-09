const STAGING_SUPABASE_URL = 'https://ypmbuevfebvtfgldtbrb.supabase.co';
const STAGING_PROJECT_REF = 'ypmbuevfebvtfgldtbrb';
const PRODUCTION_SUPABASE_URL = 'https://xaylwafgwslrvilbzhrn.supabase.co';
const PRODUCTION_PROJECT_REF = 'xaylwafgwslrvilbzhrn';
const PRODUCTION_APP_URL = 'https://www.nilamburvaidyasala.com';

function isPreviewEnvironment(environment = process.env) {
  return environment.VERCEL_ENV === 'preview' || environment.APP_ENV === 'staging';
}

function configuredSupabaseUrl(environment = process.env) {
  const raw = environment.SUPABASE_URL;
  if (!raw) throw new Error('SUPABASE_URL is not configured');

  let url;
  try {
    url = new URL(raw);
  } catch {
    throw new Error('SUPABASE_URL is invalid');
  }

  const isSupabaseHost = /^[a-z0-9-]+\.supabase\.co$/i.test(url.hostname);
  const isLocalHost = ['localhost', '127.0.0.1'].includes(url.hostname)
    && !isPreviewEnvironment(environment)
    && !['production', 'staging'].includes(environment.APP_ENV)
    && environment.NODE_ENV !== 'production';
  if ((!isSupabaseHost && !isLocalHost)
    || (isSupabaseHost && url.protocol !== 'https:')
    || (isSupabaseHost && url.port)
    || (isLocalHost && !['http:', 'https:'].includes(url.protocol))
    || url.username || url.password || url.pathname !== '/' || url.search || url.hash) {
    throw new Error('SUPABASE_URL must be a Supabase project URL');
  }

  if ((isPreviewEnvironment(environment) || environment.APP_ENV === 'staging')
    && url.origin !== STAGING_SUPABASE_URL) {
    throw new Error('Preview and staging must use the configured test Supabase project');
  }
  if (environment.APP_ENV === 'production' && url.origin !== PRODUCTION_SUPABASE_URL) {
    throw new Error('Cloudflare Worker production must use the configured production Supabase project');
  }
  return url.origin;
}

function jwtPayload(value) {
  if (typeof value !== 'string') return null;
  const parts = value.split('.');
  if (parts.length !== 3) return null;
  try {
    return JSON.parse(Buffer.from(parts[1], 'base64url').toString('utf8'));
  } catch {
    return null;
  }
}

function keyMatchesProject(payload, projectRef) {
  if (projectRef && payload.ref && payload.ref !== projectRef) return false;
  const issuer = typeof payload.iss === 'string' ? payload.iss : '';
  const issuerMatch = issuer.match(/^https:\/\/([a-z0-9-]+)\.supabase\.co\/?$/i);
  return !issuerMatch || !projectRef || issuerMatch[1] === projectRef;
}

function isPublicAnonKey(value, projectRef) {
  if (typeof value !== 'string') return false;
  if (/^sb_publishable_[A-Za-z0-9_-]{20,}$/.test(value)) return true;

  const payload = jwtPayload(value);
  return payload?.role === 'anon' && keyMatchesProject(payload, projectRef);
}

function publicSupabaseConfig(environment = process.env) {
  const supabaseUrl = configuredSupabaseUrl(environment);
  const projectRef = new URL(supabaseUrl).hostname.match(/^([a-z0-9-]+)\.supabase\.co$/i)?.[1];
  const supabaseAnonKey = environment.SUPABASE_ANON_KEY;
  if (!isPublicAnonKey(supabaseAnonKey, projectRef)) {
    throw new Error('SUPABASE_ANON_KEY must be a Supabase publishable or anon key');
  }
  return { supabaseUrl, supabaseAnonKey };
}

function assertRazorpayConfig(environment = process.env) {
  const keyId = environment.RAZORPAY_KEY_ID;
  if (!keyId || !environment.RAZORPAY_KEY_SECRET) {
    throw new Error('Razorpay server configuration is missing');
  }
  if ((isPreviewEnvironment(environment) || environment.APP_ENV === 'staging')
    && !keyId.startsWith('rzp_test_')) {
    throw new Error('Preview and staging require Razorpay test credentials');
  }
  if ((environment.APP_ENV === 'production' || environment.VERCEL_ENV === 'production')
    && !keyId.startsWith('rzp_live_')) {
    throw new Error('Production requires live Razorpay credentials');
  }
}

function assertWorkerConfig(environment = process.env) {
  const appEnv = environment.APP_ENV;
  if (!['staging', 'production'].includes(appEnv)) {
    throw new Error('Cloudflare Worker environment must be staging or production');
  }

  const expectedUrl = appEnv === 'production' ? PRODUCTION_SUPABASE_URL : STAGING_SUPABASE_URL;
  const projectRef = appEnv === 'production' ? PRODUCTION_PROJECT_REF : STAGING_PROJECT_REF;
  if (configuredSupabaseUrl(environment) !== expectedUrl) {
    throw new Error(`Cloudflare Worker ${appEnv} must use its configured Supabase project`);
  }
  publicSupabaseConfig(environment);

  const serviceRoleKey = environment.SUPABASE_SERVICE_ROLE_KEY;
  if (!serviceRoleKey) throw new Error('Server Supabase configuration is missing');
  const serviceRolePayload = jwtPayload(serviceRoleKey);
  if (serviceRolePayload) {
    if (serviceRolePayload.role !== 'service_role'
      || !keyMatchesProject(serviceRolePayload, projectRef)) {
      throw new Error(`Cloudflare Worker ${appEnv} requires its matching service-role key`);
    }
  } else if (!/^sb_secret_[A-Za-z0-9_-]{20,}$/.test(serviceRoleKey)) {
    throw new Error(`Cloudflare Worker ${appEnv} service-role key is invalid`);
  }

  assertRazorpayConfig(environment);
  if (!environment.RAZORPAY_WEBHOOK_SECRET || !environment.CRON_SECRET) {
    throw new Error(`${appEnv} webhook or cron configuration is missing`);
  }
  if (environment.EMAILS_ENABLED !== 'false' || environment.MEETING_PROVIDER !== 'jitsi') {
    throw new Error(`${appEnv} must disable patient emails and use Jitsi meetings`);
  }
  configuredAppUrl(environment);
}

function configuredAppUrl(environment = process.env) {
  if (environment.APP_ENV === 'production') {
    if (environment.APP_URL !== PRODUCTION_APP_URL) {
      throw new Error('Cloudflare production APP_URL must be the configured clinic URL');
    }
    return PRODUCTION_APP_URL;
  }

  if (environment.APP_ENV === 'staging') {
    const raw = environment.APP_URL;
    if (!raw) throw new Error('Cloudflare staging APP_URL is not configured');

    let url;
    try {
      url = new URL(raw);
    } catch {
      throw new Error('Cloudflare staging APP_URL is invalid');
    }
    if (url.protocol !== 'https:' || !url.hostname.endsWith('.workers.dev')
      || url.username || url.password || url.pathname !== '/' || url.search || url.hash) {
      throw new Error('Cloudflare staging APP_URL must be an HTTPS workers.dev URL');
    }
    return url.origin;
  }

  if (isPreviewEnvironment(environment)) {
    const host = environment.VERCEL_URL;
    if (!host || !/^[a-z0-9.-]+$/i.test(host)) {
      throw new Error('Vercel Preview URL is unavailable');
    }
    return `https://${host}`;
  }
  return environment.APP_URL || 'https://nilamburvaidyasala.com';
}

module.exports = {
  assertRazorpayConfig,
  assertWorkerConfig,
  configuredAppUrl,
  configuredSupabaseUrl,
  isPreviewEnvironment,
  publicSupabaseConfig
};
