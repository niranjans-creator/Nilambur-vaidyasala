import consultationAdmin from '../api/consultation-admin.js';
import consultationCron from '../api/consultation-cron.js';
import consultationDraft from '../api/consultation-draft.js';
import consultationReport from '../api/consultation-report.js';
import createConsultation from '../api/create-consultation.js';
import createOfflineBookingOrder from '../api/create-offline-booking-order.js';
import onlineDoctors from '../api/online-doctors.js';
import paymentPending from '../api/payment-pending.js';
import publicConfig from '../api/public-config.js';
import razorpayWebhook from '../api/razorpay-webhook.js';
import resumeConsultation from '../api/resume-consultation.js';
import verifyConsultation from '../api/verify-consultation.js';
import serverConfig from '../.server/_config.js';
import { STATIC_PATHS } from './static-assets.mjs';

const { assertWorkerConfig } = serverConfig;
const SECURITY_HEADERS = {
  'X-Content-Type-Options': 'nosniff',
  'Referrer-Policy': 'strict-origin-when-cross-origin',
  'Permissions-Policy': 'camera=(), microphone=(), geolocation=()',
  'X-Frame-Options': 'DENY'
};
const CSP_PREFIX = "default-src 'self'; base-uri 'self'; object-src 'none'; frame-ancestors 'none'; form-action 'self' https://api.razorpay.com https://checkout.razorpay.com; img-src 'self' data: https:; style-src 'self' 'unsafe-inline' https://fonts.googleapis.com; font-src 'self' https://fonts.gstatic.com data:; script-src 'self' 'unsafe-inline' https://cdn.jsdelivr.net https://checkout.razorpay.com; frame-src https://api.razorpay.com https://checkout.razorpay.com; connect-src 'self'";
const CSP_PRODUCTION_ORIGIN = ' https://xaylwafgwslrvilbzhrn.supabase.co wss://xaylwafgwslrvilbzhrn.supabase.co';
const CSP_STAGING_ORIGIN = ' https://ypmbuevfebvtfgldtbrb.supabase.co wss://ypmbuevfebvtfgldtbrb.supabase.co';
const CSP_RAZORPAY = ' https://api.razorpay.com';
const MAX_JSON_BODY_BYTES = 1024 * 1024;
const API_HANDLERS = new Map([
  ['/api/consultation-admin', consultationAdmin],
  ['/api/consultation-cron', consultationCron],
  ['/api/consultation-draft', consultationDraft],
  ['/api/consultation-report', consultationReport],
  ['/api/create-consultation', createConsultation],
  ['/api/create-offline-booking-order', createOfflineBookingOrder],
  ['/api/online-doctors', onlineDoctors],
  ['/api/payment-pending', paymentPending],
  ['/api/public-config', publicConfig],
  ['/api/razorpay-webhook', razorpayWebhook],
  ['/api/resume-consultation', resumeConsultation],
  ['/api/verify-consultation', verifyConsultation]
]);
const API_ALIASES = new Map([
  ['/api/consultation-settings', {
    path: '/api/consultation-admin',
    dispatch: 'settings',
    handler: consultationAdmin
  }],
  ['/api/online-slots', {
    path: '/api/online-doctors',
    dispatch: 'slots',
    handler: onlineDoctors
  }],
  ['/api/verify-offline-booking-payment', {
    path: '/api/verify-consultation',
    dispatch: 'offlineBooking',
    handler: verifyConsultation
  }]
]);

function headersFor(url, env) {
  const headers = new Headers(SECURITY_HEADERS);
  const staging = env.APP_ENV === 'staging';
  headers.set(
    'Content-Security-Policy',
    `${CSP_PREFIX}${staging ? CSP_STAGING_ORIGIN : CSP_PRODUCTION_ORIGIN}${CSP_RAZORPAY}`
  );
  if (staging && !url.pathname.startsWith('/api/')) {
    headers.set('X-Robots-Tag', 'noindex, nofollow');
  }
  if (url.pathname.startsWith('/api/')) {
    headers.set('X-Robots-Tag', 'noindex, nofollow');
    headers.set('Cache-Control', 'no-store');
  }
  if (/^\/admin(?:\.html)?$/.test(url.pathname)) {
    headers.set('X-Robots-Tag', 'noindex');
  }
  if (/^\/consult(?:\.html)?$/.test(url.pathname)) {
    headers.set('X-Robots-Tag', 'noindex, follow');
  }
  if (/^\/reset-password(?:\.html)?$/.test(url.pathname)) {
    headers.set('Cache-Control', 'no-store, no-cache, must-revalidate');
    headers.set('Pragma', 'no-cache');
    headers.set('Referrer-Policy', 'no-referrer');
  }
  return headers;
}

function secureResponse(response, url, env) {
  const headers = new Headers(response.headers);
  for (const [name, value] of headersFor(url, env)) headers.set(name, value);
  return new Response(response.body, {
    status: response.status,
    statusText: response.statusText,
    headers
  });
}

function jsonResponse(status, data, url, env, extraHeaders = {}) {
  const headers = headersFor(url, env);
  headers.set('Content-Type', 'application/json; charset=utf-8');
  for (const [name, value] of Object.entries(extraHeaders)) headers.set(name, value);
  return new Response(JSON.stringify(data), { status, headers });
}

async function readJsonBody(request) {
  if (!request.body) return {};
  const reader = request.body.getReader();
  const chunks = [];
  let size = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.byteLength;
      if (size > MAX_JSON_BODY_BYTES) {
        await reader.cancel();
        return { error: 'too-large' };
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }

  const bytes = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  try {
    return JSON.parse(new TextDecoder().decode(bytes) || '{}');
  } catch {
    return { error: 'invalid-json' };
  }
}

function queryParameters(url) {
  const query = {};
  for (const [key, value] of url.searchParams) {
    if (Object.hasOwn(query, key)) {
      query[key] = Array.isArray(query[key]) ? [...query[key], value] : [query[key], value];
    } else {
      query[key] = value;
    }
  }
  return query;
}

class VercelResponse {
  constructor() {
    this.statusCode = 200;
    this.headers = new Headers();
    this.body = undefined;
  }

  setHeader(name, value) {
    this.headers.set(name, value);
  }

  status(statusCode) {
    this.statusCode = statusCode;
    return this;
  }

  json(data) {
    this.headers.set('Content-Type', 'application/json; charset=utf-8');
    this.body = JSON.stringify(data);
    return this;
  }
}

async function handleApi(request, url, env) {
  let handler = API_HANDLERS.get(url.pathname);
  const alias = API_ALIASES.get(url.pathname);
  let handlerUrl = new URL(url);
  if (alias) {
    handler = alias.handler;
    handlerUrl.pathname = alias.path;
    handlerUrl.searchParams.set('__dispatch', alias.dispatch);
  }
  if (!handler) return jsonResponse(404, { error: 'Not found' }, url, env);

  try {
    assertWorkerConfig();
  } catch {
    return jsonResponse(503, { error: 'Worker service configuration is unavailable' }, url, env);
  }

  if (typeof handler.fetch === 'function') {
    try {
      return secureResponse(await handler.fetch(request), url, env);
    } catch {
      return jsonResponse(500, { error: 'Request could not be completed' }, url, env);
    }
  }

  let body;
  if (request.method !== 'GET' && request.method !== 'HEAD') {
    const parsedBody = await readJsonBody(request);
    if (parsedBody?.error === 'too-large') {
      return jsonResponse(413, { error: 'Request body is too large' }, url, env);
    }
    if (parsedBody?.error === 'invalid-json') {
      return jsonResponse(400, { error: 'Request body must be valid JSON' }, url, env);
    }
    if (request.headers.get('content-type')?.toLowerCase().includes('application/json')) {
      body = parsedBody;
    }
  }

  const req = {
    method: request.method,
    url: `${handlerUrl.pathname}${handlerUrl.search}`,
    headers: Object.fromEntries(request.headers),
    query: queryParameters(handlerUrl),
    body
  };
  const res = new VercelResponse();
  try {
    await handler(req, res);
  } catch {
    return jsonResponse(500, { error: 'Request could not be completed' }, url, env);
  }

  const headers = headersFor(url, env);
  for (const [name, value] of res.headers) headers.set(name, value);
  if (res.body === undefined) {
    return new Response(null, { status: res.statusCode, headers });
  }
  return new Response(res.body, { status: res.statusCode, headers });
}

function cleanAssetPath(pathname) {
  if (pathname === '/') return '/index.html';
  if (pathname.split('/').some(part => part.startsWith('.'))) return null;
  const normalized = pathname.length > 1 ? pathname.replace(/\/+$/, '') : pathname;
  return STATIC_PATHS.get(normalized) || null;
}

async function handleStatic(request, url, env) {
  if (url.pathname === '/index') {
    const destination = new URL('/', url.origin);
    destination.search = url.search;
    return secureResponse(new Response(null, {
      status: 308,
      headers: { Location: destination.href }
    }), url, env);
  }

  let assetUrl = new URL(url);
  let requestedAsset = cleanAssetPath(url.pathname);
  if (url.pathname === '/products') {
    requestedAsset = '/products.html';
  } else if (url.pathname.startsWith('/products/')) {
    let slug;
    try {
      slug = decodeURIComponent(url.pathname.slice('/products/'.length).replace(/\/+$/, ''));
    } catch {
      return jsonResponse(400, { error: 'Invalid product path' }, url, env);
    }
    if (!slug || slug.length > 200 || /[\u0000-\u001f\u007f]/.test(slug)) {
      return jsonResponse(400, { error: 'Invalid product path' }, url, env);
    }
    requestedAsset = '/product-detail.html';
    assetUrl.pathname = '/product-detail';
    assetUrl.searchParams.set('slug', slug);
  }

  if (!requestedAsset) return jsonResponse(404, { error: 'Not found' }, url, env);
  if (request.method !== 'GET' && request.method !== 'HEAD') {
    return jsonResponse(405, { error: 'Method not allowed' }, url, env, { Allow: 'GET, HEAD' });
  }
  if (!env.ASSETS) return jsonResponse(503, { error: 'Static assets are unavailable' }, url, env);

  try {
    const assetRequest = new Request(assetUrl, request);
    return secureResponse(await env.ASSETS.fetch(assetRequest), url, env);
  } catch {
    return jsonResponse(500, { error: 'Static asset request failed' }, url, env);
  }
}

async function fetchHandler(request, env) {
  const url = new URL(request.url);
  if (url.pathname.startsWith('/api/')) return handleApi(request, url, env);
  return handleStatic(request, url, env);
}

async function scheduledHandler(controller, env, ctx) {
  const url = new URL('https://worker.internal/api/consultation-cron');
  const request = new Request(url, {
    method: 'POST',
    headers: { Authorization: `Bearer ${process.env.CRON_SECRET || ''}` }
  });
  const task = handleApi(request, url, env).then(response => {
    if (!response.ok) throw new Error(`Consultation cron failed with HTTP ${response.status}`);
  });
  ctx.waitUntil(task);
  await task;
}

export default {
  fetch: fetchHandler,
  scheduled: scheduledHandler
};
