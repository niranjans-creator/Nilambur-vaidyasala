import { createHmac } from 'node:crypto';
import { createExecutionContext, createScheduledController, waitOnExecutionContext } from 'cloudflare:test';
import { env, exports } from 'cloudflare:workers';
import { afterEach, describe, expect, it, vi } from 'vitest';
import worker from '../src/worker.mjs';
import serverConfig from '../.server/_config.js';

const ORIGIN = 'https://nilambur-pwa-v2-staging.test.workers.dev';
const SUPABASE_ORIGIN = 'https://ypmbuevfebvtfgldtbrb.supabase.co';
const PRODUCTION_SUPABASE_ORIGIN = 'https://xaylwafgwslrvilbzhrn.supabase.co';
const STAGING_PROJECT_REF = 'ypmbuevfebvtfgldtbrb';
const PRODUCTION_PROJECT_REF = 'xaylwafgwslrvilbzhrn';

function syntheticJwt(role, ref) {
  const payload = Buffer.from(JSON.stringify({ role, ref })).toString('base64url');
  return `eyJhbGciOiJub25lIn0.${payload}.synthetic`;
}

function workerEnvironment(profile) {
  const production = profile === 'production';
  const projectRef = production ? PRODUCTION_PROJECT_REF : STAGING_PROJECT_REF;
  return {
    APP_ENV: profile,
    APP_URL: production
      ? 'https://www.nilamburvaidyasala.com'
      : 'https://nilambur-pwa-v2-staging.niranjan-6f8.workers.dev',
    SUPABASE_URL: production ? PRODUCTION_SUPABASE_ORIGIN : SUPABASE_ORIGIN,
    SUPABASE_ANON_KEY: syntheticJwt('anon', projectRef),
    SUPABASE_SERVICE_ROLE_KEY: syntheticJwt('service_role', projectRef),
    RAZORPAY_KEY_ID: production ? 'rzp_live_synthetic' : 'rzp_test_synthetic',
    RAZORPAY_KEY_SECRET: 'synthetic-razorpay-key-secret',
    RAZORPAY_WEBHOOK_SECRET: 'synthetic-razorpay-webhook-secret',
    CRON_SECRET: 'synthetic-worker-cron-secret',
    EMAILS_ENABLED: 'false',
    MEETING_PROVIDER: 'jitsi'
  };
}

function request(path, init) {
  return exports.default.fetch(new Request(`${ORIGIN}${path}`, {
    redirect: 'manual',
    ...init
  }));
}

function requestFor(profile, path) {
  const request = new Request(`${ORIGIN}${path}`, { redirect: 'manual' });
  const environment = { ...workerEnvironment(profile), ASSETS: env.ASSETS };
  return worker.fetch(request, environment, createExecutionContext());
}

function mockFetch(handler = () => {
  throw new Error('Unexpected outbound request in Worker integration test');
}) {
  const outbound = vi.fn(handler);
  vi.stubGlobal('fetch', outbound);
  return outbound;
}

afterEach(() => {
  vi.unstubAllGlobals();
});

describe('Cloudflare Worker integration', () => {
  it.each(['staging', 'production'])('accepts isolated %s configuration', profile => {
    expect(() => serverConfig.assertWorkerConfig(workerEnvironment(profile))).not.toThrow();
  });

  it('rejects credentials or settings from the other environment', () => {
    const production = workerEnvironment('production');
    expect(() => serverConfig.assertWorkerConfig({
      ...production,
      SUPABASE_URL: SUPABASE_ORIGIN
    })).toThrow();
    expect(() => serverConfig.assertWorkerConfig({
      ...production,
      SUPABASE_SERVICE_ROLE_KEY: syntheticJwt('service_role', STAGING_PROJECT_REF)
    })).toThrow();
    expect(() => serverConfig.assertWorkerConfig({
      ...production,
      SUPABASE_ANON_KEY: syntheticJwt('anon', STAGING_PROJECT_REF)
    })).toThrow();
    expect(() => serverConfig.assertWorkerConfig({
      ...production,
      RAZORPAY_KEY_ID: 'rzp_test_synthetic'
    })).toThrow();

    const staging = workerEnvironment('staging');
    expect(() => serverConfig.assertWorkerConfig({
      ...staging,
      SUPABASE_URL: PRODUCTION_SUPABASE_ORIGIN
    })).toThrow();
    expect(() => serverConfig.assertWorkerConfig({
      ...staging,
      RAZORPAY_KEY_ID: 'rzp_live_synthetic'
    })).toThrow();
    expect(() => serverConfig.assertWorkerConfig({
      ...production,
      EMAILS_ENABLED: 'true'
    })).toThrow();
  });

  it('routes API aliases and enforces the admin authorization boundary', async () => {
    const alias = await request('/api/online-slots?doctor_id=not-used', { method: 'POST' });
    expect(alias.status).toBe(405);
    expect(alias.headers.get('allow')).toBe('GET');

    const offlinePayment = await request('/api/verify-offline-booking-payment', {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: '{}'
    });
    expect(offlinePayment.status).toBe(400);

    const settings = await request('/api/consultation-settings');
    expect(settings.status).toBe(403);
    expect(await settings.json()).toEqual({ error: 'Admin access required' });
    expect(settings.headers.get('x-robots-tag')).toBe('noindex, nofollow');
    expect((await request('/api/unknown-endpoint')).status).toBe(404);
  });

  it('exposes only the test Supabase public config and blocks live staging endpoints', async () => {
    const config = await request('/api/public-config');
    expect(config.status).toBe(200);
    const body = await config.json();
    expect(body.supabaseUrl).toBe(SUPABASE_ORIGIN);
    expect(body.supabaseAnonKey).toBe(env.SUPABASE_ANON_KEY);
    expect(JSON.stringify(body)).not.toContain(env.SUPABASE_SERVICE_ROLE_KEY);

    const saved = new Map([
      ['SUPABASE_URL', process.env.SUPABASE_URL],
      ['RAZORPAY_KEY_ID', process.env.RAZORPAY_KEY_ID],
      ['SUPABASE_SERVICE_ROLE_KEY', process.env.SUPABASE_SERVICE_ROLE_KEY]
    ]);
    try {
      process.env.SUPABASE_URL = 'https://xaylwafgwslrvilbzhrn.supabase.co';
      expect((await request('/api/public-config')).status).toBe(503);
      process.env.SUPABASE_URL = saved.get('SUPABASE_URL');
      process.env.RAZORPAY_KEY_ID = 'rzp_live_synthetic';
      expect((await request('/api/public-config')).status).toBe(503);
      process.env.RAZORPAY_KEY_ID = saved.get('RAZORPAY_KEY_ID');
      delete process.env.SUPABASE_SERVICE_ROLE_KEY;
      expect((await request('/api/public-config')).status).toBe(503);
    } finally {
      for (const [key, value] of saved) {
        if (value === undefined) delete process.env[key];
        else process.env[key] = value;
      }
    }
  });

  it('verifies Razorpay webhook signatures against the original raw request bytes', async () => {
    const outbound = mockFetch(async input => {
      const url = new URL(input instanceof Request ? input.url : input);
      if (url.origin === SUPABASE_ORIGIN && url.pathname.endsWith('/offline_booking_payments')) {
        return Response.json({
          id: 'offline-attempt',
          reference: 'NV-TEST01',
          razorpay_order_id: 'order_synthetic',
          booking_fee_paise: 9900
        });
      }
      if (url.origin === 'https://api.razorpay.com' && url.pathname === '/v1/payments/pay_synthetic') {
        return Response.json({
          id: 'pay_synthetic',
          order_id: 'order_synthetic',
          amount: 9900,
          currency: 'INR',
          status: 'captured'
        });
      }
      if (url.origin === SUPABASE_ORIGIN && url.pathname.endsWith('/rpc/confirm_offline_booking_payment')) {
        return Response.json({
          status: 'confirmed',
          booking_status: 'confirmed',
          reference: 'NV-TEST01'
        });
      }
      throw new Error(`Unexpected outbound request: ${url.href}`);
    });

    const raw = '{\n  "event":"payment.captured",\n  "payload":{"payment":{"entity":{"id":"pay_synthetic","order_id":"order_synthetic","amount":9900,"currency":"INR","status":"captured"}}}\n}';
    const signature = createHmac('sha256', env.RAZORPAY_WEBHOOK_SECRET).update(raw).digest('hex');
    const wrongBody = await request('/api/razorpay-webhook', {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-razorpay-signature': signature },
      body: raw.replace('"event"', '"event" ')
    });
    expect(wrongBody.status).toBe(401);
    expect(outbound).not.toHaveBeenCalled();

    const accepted = await request('/api/razorpay-webhook?__dispatch=consultation-admin', {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-razorpay-signature': signature },
      body: raw
    });
    expect(accepted.status).toBe(200);
    expect(await accepted.json()).toEqual({
      received: true,
      payment_received: true,
      status: 'confirmed',
      reference: 'NV-TEST01'
    });
    expect(outbound).toHaveBeenCalledTimes(3);
  });

  it('keeps production SEO pages indexable and staging pages noindex', async () => {
    const publicPages = [
      '/',
      '/about',
      '/products',
      '/online-consultation',
      '/privacy',
      '/doctor-adarsh',
      '/doctor-ameen',
      '/doctor-ramya',
      '/doctor-raniya',
      '/doctor-salim',
      '/doctor-sheji',
      '/doctor-sripriya'
    ];

    for (const path of publicPages) {
      const production = await requestFor('production', path);
      expect(production.status).toBe(200);
      expect(production.headers.get('x-robots-tag')).toBeNull();
      expect(await production.text()).toContain('name="robots" content="index, follow');

      const staging = await requestFor('staging', path);
      expect(staging.status).toBe(200);
      expect(staging.headers.get('x-robots-tag')).toBe('noindex, nofollow');
    }

    const robots = await requestFor('production', '/robots.txt');
    expect(await robots.text()).toContain('Sitemap: https://www.nilamburvaidyasala.com/sitemap.xml');

    const sitemap = await requestFor('production', '/sitemap.xml');
    expect(await sitemap.text()).toContain('https://www.nilamburvaidyasala.com/doctor-adarsh');

    const stagingRobots = await requestFor('staging', '/robots.txt');
    expect(stagingRobots.headers.get('x-robots-tag')).toBe('noindex, nofollow');
    const stagingSitemap = await requestFor('staging', '/sitemap.xml');
    expect(stagingSitemap.headers.get('x-robots-tag')).toBe('noindex, nofollow');

    const booking = await requestFor('production', '/consult');
    expect(booking.headers.get('x-robots-tag')).toBe('noindex, follow');
    const admin = await requestFor('production', '/admin');
    expect(admin.headers.get('x-robots-tag')).toBe('noindex');
  });

  it('serves clean URLs, product rewrites, security headers, and PWA assets', async () => {
    const home = await request('/');
    expect(home.status).toBe(200);
    expect(await home.text()).toContain('Nilambur Vaidyasala');
    expect(home.headers.get('x-content-type-options')).toBe('nosniff');
    expect(home.headers.get('x-frame-options')).toBe('DENY');
    expect(home.headers.get('x-robots-tag')).toBe('noindex, nofollow');
    expect(home.headers.get('content-security-policy')).not.toContain('xaylwafgwslrvilbzhrn');

    const consult = await request('/consult');
    expect(consult.status).toBe(200);
    expect(consult.headers.get('x-robots-tag')).toBe('noindex, follow');

    const products = await request('/products');
    expect(products.status).toBe(200);
    expect(products.headers.get('x-robots-tag')).toBe('noindex, nofollow');
    expect(await products.text()).toContain('Nilambur Vaidyasala Store');
    const product = await request('/products/ashwagandha-oil?campaign=test');
    expect(product.status).toBe(200);
    expect(await product.text()).toContain('product-detail');

    const redirect = await request('/index?source=test');
    expect(redirect.status).toBe(308);
    const destination = new URL(redirect.headers.get('location'));
    expect(destination.pathname).toBe('/');
    expect(destination.search).toBe('?source=test');

    const reset = await request('/reset-password');
    expect(reset.status).toBe(200);
    expect(reset.headers.get('cache-control')).toBe('no-store, no-cache, must-revalidate');
    expect(reset.headers.get('referrer-policy')).toBe('no-referrer');
    expect(await reset.text()).toContain('exchangeCodeForSession');

    const serviceWorker = await request('/service-worker.js');
    expect(serviceWorker.status).toBe(200);
    expect(await serviceWorker.text()).toContain('offline.html');
    expect((await request('/manifest.webmanifest')).status).toBe(200);
    const offline = await request('/offline.html', { redirect: 'follow' });
    expect(offline.status).toBe(200);
    expect(await offline.text()).toContain('You are offline');
  });

  it.each([
    '/.server/_config.js',
    '/api/_consult.js',
    '/customer_accounts.sql',
    '/schema.sql',
    '/.env',
    '/package.json',
    '/wrangler.jsonc'
  ])('does not expose server or configuration file %s', async path => {
    const response = await request(path);
    expect(response.status).toBe(404);
    expect(await response.text()).not.toContain('SUPABASE_SERVICE_ROLE_KEY');
  });

  it('runs the configured cron endpoint in staging without sending patient email', async () => {
    let emailRequest = false;
    const outbound = mockFetch(async input => {
      const url = new URL(input instanceof Request ? input.url : input);
      if (url.origin === 'https://api.resend.com') {
        emailRequest = true;
        throw new Error('Staging must not send email');
      }
      if (url.origin !== SUPABASE_ORIGIN) throw new Error(`Unexpected host: ${url.origin}`);
      if (url.pathname.includes('/online_consultation_email_jobs')) {
        return Response.json([]);
      }
      if (url.pathname.includes('/online_consultations')) {
        return input instanceof Request && input.method === 'PATCH'
          ? new Response(null, { status: 204 })
          : Response.json([]);
      }
      throw new Error(`Unexpected cron request: ${url.href}`);
    });
    const controller = createScheduledController({
      scheduledTime: new Date('2026-12-08T00:00:00.000Z'),
      cron: '0 0 * * *'
    });
    const context = createExecutionContext();

    await worker.scheduled(controller, env, context);
    await waitOnExecutionContext(context);

    expect(outbound).toHaveBeenCalled();
    expect(emailRequest).toBe(false);
  });
});
