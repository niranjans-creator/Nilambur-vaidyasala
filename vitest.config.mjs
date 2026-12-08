import { Buffer } from 'node:buffer';
import { cloudflareTest } from '@cloudflare/vitest-plugin';
import { defineConfig } from 'vitest/config';

const syntheticKeys = {
  SUPABASE_ANON_KEY: `eyJhbGciOiJub25lIn0.${Buffer.from(JSON.stringify({
    role: 'anon',
    ref: 'ypmbuevfebvtfgldtbrb'
  })).toString('base64url')}.synthetic`,
  SUPABASE_SERVICE_ROLE_KEY: `eyJhbGciOiJub25lIn0.${Buffer.from(JSON.stringify({
    role: 'service_role',
    ref: 'ypmbuevfebvtfgldtbrb'
  })).toString('base64url')}.synthetic`
};

export default defineConfig({
  plugins: [
    cloudflareTest({
      wrangler: {
        configPath: './wrangler.jsonc',
        environment: 'staging'
      },
      miniflare: {
        bindings: {
          APP_ENV: 'staging',
          APP_URL: 'https://nilambur-pwa-v2-staging.test.workers.dev',
          SUPABASE_URL: 'https://ypmbuevfebvtfgldtbrb.supabase.co',
          RAZORPAY_KEY_ID: 'rzp_test_synthetic',
          RAZORPAY_KEY_SECRET: 'synthetic-razorpay-key-secret',
          RAZORPAY_WEBHOOK_SECRET: 'synthetic-razorpay-webhook-secret',
          CRON_SECRET: 'synthetic-worker-cron-secret',
          EMAILS_ENABLED: 'false',
          MEETING_PROVIDER: 'jitsi',
          ...syntheticKeys
        }
      }
    })
  ],
  test: {
    include: ['test/**/*.test.js'],
    deps: {
      optimizer: {
        ssr: {
          enabled: true,
          include: ['@supabase/supabase-js']
        }
      }
    }
  }
});
