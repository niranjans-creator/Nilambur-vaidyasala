# Cloudflare Workers production readiness

This documents the production Worker and isolated staging environment; this
change does not deploy either Worker. The production Worker currently serves
both `www.nilamburvaidyasala.com/*` and `nilamburvaidyasala.com/*`. Those
verified routes and the current observability settings are declared in
`wrangler.jsonc` so future deployments retain them.

## Environment isolation

| Setting | Staging | Production |
| --- | --- | --- |
| Worker | `nilambur-pwa-v2-staging` | `nilambur-pwa-v2-production` |
| Public routes | Isolated `workers.dev` hostname | `www.nilamburvaidyasala.com/*`, `nilamburvaidyasala.com/*` |
| `APP_ENV` | `staging` | `production` |
| `APP_URL` | Existing HTTPS `workers.dev` URL | `https://www.nilamburvaidyasala.com` |
| `SUPABASE_URL` | `https://ypmbuevfebvtfgldtbrb.supabase.co` | `https://xaylwafgwslrvilbzhrn.supabase.co` |
| `RAZORPAY_KEY_ID` prefix | `rzp_test_` | `rzp_live_` |
| `EMAILS_ENABLED` | `false` | `false` |
| `MEETING_PROVIDER` | `jitsi` | `jitsi` |

Worker API requests fail closed unless the selected profile, Supabase URL and
key roles, payment key mode, webhook secret, cron secret, app URL, meeting
provider, and email setting agree. There is no production-to-staging or
staging-to-production credential fallback. The `SUPABASE_ANON_KEY` is stored
as an encrypted Worker secret too; `/api/public-config` intentionally returns
that public browser key, but never returns server or payment credentials.
Staging responses include `X-Robots-Tag: noindex, nofollow`; production keeps
its existing page-specific SEO behavior.

## Required production configuration

These are ordinary Wrangler vars in `wrangler.jsonc`; none is a credential:

- `APP_ENV=production`
- `APP_URL=https://www.nilamburvaidyasala.com`
- `SUPABASE_URL=https://xaylwafgwslrvilbzhrn.supabase.co`
- `EMAILS_ENABLED=false`
- `MEETING_PROVIDER=jitsi`

These **encrypted secrets** are already configured for the production Worker.
Do not replace or rotate them as part of SEO work. For a new Worker only, add
them through Cloudflare's secure secret prompt. Never put their values in
source, Wrangler vars, shell history, or logs:

- `SUPABASE_ANON_KEY` — production project's anon/publishable key
- `SUPABASE_SERVICE_ROLE_KEY` — production project's service-role/secret key
- `RAZORPAY_KEY_ID` — production live key ID beginning `rzp_live_`
- `RAZORPAY_KEY_SECRET` — production live key secret
- `RAZORPAY_WEBHOOK_SECRET` — secret for the production Razorpay webhook
- `CRON_SECRET` — a newly generated, high-entropy secret, distinct from staging

The Razorpay webhook must target
`https://www.nilamburvaidyasala.com/api/razorpay-webhook` and subscribe to
`payment.captured` and `order.paid`. Keep email disabled until the production
email sender, domain authentication, inboxes, and delivery/retry behavior have
been reviewed and approved. No Resend secret is needed while disabled.

## Supabase migration plan — do not run as part of this preparation

First inspect the production project's schema and migration history. Do not
replay non-idempotent baseline SQL against an already initialized project.
For a new project, or to identify unapplied files on an existing one, use this
dependency order:

1. `schema.sql` — baseline tables, RLS, functions, and admin list. Review and
   replace the example admin email with the approved production admin before
   execution; create the same user in Supabase Auth.
2. `customer_accounts.sql` — user/profile support; depends on step 1.
3. `doctor_directory.sql` — required doctor directory seed; depends on step 1.
4. `security_hardening.sql` — database-authoritative schedules/order placement;
   depends on steps 1–2.
5. `order_tracking.sql` — order history and tracking/cancellation RPCs; depends
   on steps 1 and 4.
6. `online_consultations.sql` — private consultation/payment tables and RPCs;
   depends on steps 1, 2, and 4.
7. `offline_booking_payments.sql` — fixed ₹99 booking fee, reservation/payment
   tables, and idempotent confirmation/reconciliation; depends on steps 1, 2,
   and 4.

`offline_booking_payment_reconciliation_migration.sql` is **conditional** for
an existing database only: inspect for the legacy `conflict_payment_id` schema
and corresponding unapplied migration before selecting it. When that legacy
state is confirmed, apply it after the original offline booking payment schema
and before `offline_booking_reservation_fix.sql`. Do not run either legacy
upgrade on a fresh project; the current `offline_booking_payments.sql` already
contains the reconciliations and corrected reservation procedure.
`test_database_setup.sql` is test-only and must never be run in production.

After review, apply only the required unapplied migrations, in the order above,
through the team's approved Supabase change process. This document and this
change do not execute database SQL.

## Pre-deployment checklist

- [ ] Confirm the production Supabase project ref is
      `xaylwafgwslrvilbzhrn`; verify its Auth redirect/site URLs and storage
      buckets/policies against the production domain.
- [ ] Review schema state and apply approved, unapplied SQL only; confirm
      doctors, admin access, RLS, private consultation reports, and RPCs.
- [ ] Confirm all six production secrets listed above remain configured.
      Verify their source project/mode in the provider dashboards without
      printing or copying values into logs; do not replace them for this change.
- [ ] Verify `RAZORPAY_KEY_ID` is live, test UPI checkout/refund reconciliation
      in an approved safe procedure, and configure the production webhook URL,
      events, and matching webhook secret.
- [ ] Confirm production email is still disabled and no email secret/config is
      active. Enable mail only after the sender/domain/inbox review.
- [ ] Run `npm test`, `npm run build:worker`, and the production Wrangler dry
      run from the repository root.
- [ ] Review output/diff, then deploy only with change approval. Confirm the
      production routes in `wrangler.jsonc` match the existing Cloudflare
      bindings and do not add, remove, or redirect production routes as part of
      this change.
- [ ] Confirm production observability remains enabled with query-string
      redaction, persisted invocation logs, and traces disabled, as declared
      in `wrangler.jsonc`.
- [ ] Smoke-test public pages/PWA, authentication, admin, product store,
      consultation booking/payment, ₹99 offline booking, webhook idempotency,
      duplicate-payment reconciliation, cron, and staging independently.

## Validation and deployment commands

The following checks are safe to run before deployment:

```sh
npm test
npm run build:worker
npx wrangler deploy --env production --dry-run
git diff --check
```

After approval, add secrets interactively. Wrangler prompts for each value;
enter it only in the secure prompt and do not echo it:

```sh
npx wrangler secret put SUPABASE_ANON_KEY --env production
npx wrangler secret put SUPABASE_SERVICE_ROLE_KEY --env production
npx wrangler secret put RAZORPAY_KEY_ID --env production
npx wrangler secret put RAZORPAY_KEY_SECRET --env production
npx wrangler secret put RAZORPAY_WEBHOOK_SECRET --env production
npx wrangler secret put CRON_SECRET --env production
npm run build:worker
npx wrangler deploy --env production
```

The final deploy command updates the production Worker and applies the
verified routes and observability settings from `wrangler.jsonc`. It does not
change DNS. Do not run it until production deployment is explicitly approved.

## Rollback

For a bad Worker version, inspect deployed versions and restore the last
known-good version. Do not detach production routes, change staging, or execute
reverse SQL as an unapproved rollback:

```sh
npx wrangler versions list --env production
npx wrangler rollback <known-good-version-id> --env production
```

Review the listed versions and supply the confirmed rollback target's ID.
Then verify the production hostname, payment webhook, authentication, and
admin/store/consultation flows. Database migrations are not automatically
reversed by a Worker rollback; follow the separately approved database
recovery plan if a migration had been applied.
