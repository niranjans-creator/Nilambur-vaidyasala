# Nilambur Vaidyasala – Supabase + Vercel

Files: `index.html` (public site), `products.html` (featured product storefront), `admin.html` (staff dashboard), `supabase.js` (loads environment-specific public configuration), SQL setup/migrations, `vercel.json`, `logo.png`.

## 1. Supabase (about 15 minutes)
1. supabase.com → **New project** (pick the Mumbai region, `ap-south-1`).
2. **SQL Editor** → open `schema.sql`, make sure the admin email at the bottom is yours, paste, **Run**.
3. **Authentication → Users → Add user**: create the admin with the same email and a strong password (tick auto-confirm).
4. Configure `SUPABASE_URL` and `SUPABASE_ANON_KEY` as Vercel environment variables. The browser reads only this public URL/key from `/api/public-config`; never put `SUPABASE_SERVICE_ROLE_KEY` in frontend files or client-visible variables.
5. To enable customer accounts, run `customer_accounts.sql` in **SQL Editor** after `schema.sql`. Under **Authentication → Sign In / Providers**, enable email/password sign-ups. Under **Authentication → URL Configuration**, allow `http://127.0.0.1:8000/**` for local testing and your deployed site URL for password-reset links.
6. To add the poster's doctors to the admin-managed doctor list, run `doctor_directory.sql` in **SQL Editor**.
7. Run `security_hardening.sql` in **SQL Editor** after the other SQL files. This enforces appointment schedules in the database and moves order creation to a trusted database function that looks up current product prices. Re-run this file after deploying its changes.
8. Run `order_tracking.sql` in **SQL Editor** after `security_hardening.sql`. It adds status history, secure tracking/cancellation RPCs, the admin status RPC, and revokes direct order updates. Run it once; it is safe to re-run.
   Existing orders have no earlier audit trail, so their present status is recorded as a setup baseline; new status changes are dated automatically.

## 2. Vercel
- Easiest: put this folder in a GitHub repo → vercel.com → **Add New → Project** → import it → Framework **Other**, no build command, leave output directory empty → **Deploy**.
- Or CLI: `npm i -g vercel`, then run `vercel` in this folder, and `vercel --prod`.
- Add your own domain under **Project → Settings → Domains**.
- After updating the static files, deploy the project on Vercel with no build command or framework preset (or run `vercel --prod` from the project directory). No build step is needed. Keep `supabase.js` free of credentials and keep `vercel.json` so the CSP remains active.

## Cloudflare Workers (isolated staging and production)

Cloudflare Workers is the current production deployment target; do not deploy production to Vercel. Legacy Vercel files remain in the repository but are not the production hosting configuration. Wrangler uses Node.js compatibility for the existing CommonJS API handlers. Its static output is built from the explicit allowlist in `src/static-assets.mjs`; server files, SQL, dotfiles, secrets, and project configuration are not copied to `dist/`.

The `staging` and `production` Wrangler environments pin to their separate Supabase projects and reject the other environment's Razorpay key mode. Both disable outbound patient email and use Jitsi; staging pages also send `X-Robots-Tag: noindex, nofollow`. Production uses `https://www.nilamburvaidyasala.com` and the two existing domain routes declared in `wrangler.jsonc`; its current observability settings are also recorded there to preserve them on future deployments. Do not put secret values in `wrangler.jsonc` or commit `.dev.vars.staging`.

See [CLOUDFLARE_PRODUCTION.md](./CLOUDFLARE_PRODUCTION.md) for the production secrets, Supabase migration order, readiness checklist, validation commands, and rollback instructions. Production migrations are not executed as part of this preparation.

1. Install the lockfile dependencies and run the local checks:
   ```sh
   npm ci
   npm test
   ```
2. Set `APP_URL` to the staging Worker’s HTTPS `workers.dev` URL in the Cloudflare dashboard for the `staging` environment. Do not use the clinic’s production URL.
3. Add each of these as a **Worker secret** scoped to the `staging` environment, using values from the isolated test projects only:
   ```sh
   npx wrangler secret put SUPABASE_ANON_KEY --env staging
   npx wrangler secret put SUPABASE_SERVICE_ROLE_KEY --env staging
   npx wrangler secret put RAZORPAY_KEY_ID --env staging
   npx wrangler secret put RAZORPAY_KEY_SECRET --env staging
   npx wrangler secret put RAZORPAY_WEBHOOK_SECRET --env staging
   npx wrangler secret put CRON_SECRET --env staging
   ```
   `RAZORPAY_KEY_ID` must start with `rzp_test_`; the webhook URL must point to the staging Worker. Set `APP_URL` as a non-secret environment variable if email-related URLs are ever enabled; staging mail remains disabled.
4. For local staging development, run `npm run build:worker` and `npx wrangler dev --env staging`. Put test-only values in the ignored `.dev.vars.staging` file; the staging configuration does not contain credential values.
5. To deploy staging later, first confirm the environment secrets and target Worker name, then run `npm run build:worker && npx wrangler deploy --env staging`. No deployment, DNS change, database modification, or use of live credentials was performed for this migration.

The Worker applies the existing security headers, clean URLs, `/index` redirect, product detail rewrites, and PWA assets. The Cron Trigger preserves the actual `vercel.json` schedule of `0 0 * * *` (daily at midnight UTC). The separate sentence later in this README saying the job runs every five minutes conflicts with that Vercel configuration; this migration preserves the configured schedule rather than silently changing it.

## Order feature checklist
- Guest tracking: correct order code and phone display the order; a wrong phone shows only “We couldn't find an order with those details”.
- Signed-in customer: each own order has a Track button and an eligible order can be cancelled.
- Guest can cancel an eligible guest order after matching both its code and phone.
- Cancellation is idempotent: cancelling the same eligible order twice leaves it cancelled.
- A shipped or delivered order cannot be cancelled and shows the support phone number.
- A customer cannot cancel another customer's order, even with its order code and phone.
- Admin sees the cancellation timestamp/reason; cancelled status controls are locked and the database RPC refuses reopening.
- Verify bookings and new COD order placement still work after the migration and deployment.

## Using it
- Public site `/`: customers can create accounts, sign in, manage a profile, and see bookings/orders made while signed in. Patients can also book without an account; double booking is blocked by the database. Customers can place cash-on-delivery orders.
- Appointment schedules: General Physician and Skin & Beauty Care Monday–Saturday, 9 am–5 pm; Orthopaedics & Sports Injury Monday/Thursday 10 am–12 pm; Spine & Back Care Sunday 3–5 pm. Weekday 30-minute booking slots run through 4:30 pm. Re-run `security_hardening.sql` in Supabase after updating the schedule validator.
- Admin `/admin`: sign in to manage products and doctors (with photo upload), see charts, update order/booking status, search and export CSV. Cancelling a booking frees its slot.
- `vercel.json` adds browser security headers and a Content Security Policy allowing the production and isolated staging Supabase project hosts. If either project URL or external assets change, update that policy too.

Existing anonymous bookings and orders are not automatically associated with customer accounts; only new bookings and orders made while signed in appear in an account.

## Good to know
- Free Supabase projects can pause after a period of inactivity, and Vercel's free Hobby plan is for non-commercial use. See SUPABASE+VERCEL notes in the chat reply and check both pricing pages.
- The browser Supabase publishable key is public by design. Never put a Supabase secret/service-role key in frontend files. Set production Auth redirect URLs in Supabase to the deployed HTTPS domain only, require MFA for staff accounts, and keep the admin allowlist limited to current staff.

## Consultation booking and payment flows

Online video consultations live in `consult.html`, `privacy.html`, `online_consultations.sql`, and `api/`. The public clinic-visit form in `index.html` uses a separate Razorpay order and verification flow for its fixed ₹99 booking fee; payment records the booking request, and clinic staff confirm the appointment separately. The doctor's consultation fee remains separate. The consultation email sender uses Resend's transactional API because it supports authenticated domain sending and idempotency keys; verify `nilamburvaidyasala.com` with SPF, DKIM, and DMARC before enabling patient mail.

### Setup order

1. In Supabase SQL Editor, run `online_consultations.sql` after `schema.sql`, `customer_accounts.sql` (if enabled), and `security_hardening.sql`. It creates private consultation tables and RPCs; re-running the same file is supported.
2. Run `offline_booking_payments.sql` after `schema.sql`, `customer_accounts.sql`, and `security_hardening.sql`. It adds payment metadata without changing existing bookings, creates the private 15-minute offline-slot reservation/payment records, and disables direct public booking inserts so new online clinic reservations must use verified payment. For an existing database, apply `offline_booking_payment_reconciliation_migration.sql` once if it has not already been applied; then apply `offline_booking_reservation_fix.sql` to replace the reservation RPC. Do not rerun the reconciliation migration.
3. Confirm the four current doctors are in `public.doctors`. In `/admin`, sign in and open **Online consultations** to set the fee and each doctor's weekly video availability. Video slots are independent of clinic visit hours.
4. In Razorpay, enable UPI checkout and create a webhook pointing to `https://YOUR_DOMAIN/api/razorpay-webhook`. Subscribe to `payment.captured` and `order.paid`, and copy the webhook secret.
5. Verify `nilamburvaidyasala.com` with Resend and configure SPF/DKIM/DMARC. The sender and clinic-copy inbox must both be `niranjans@nilamburvaidyasala.com`.
6. Add these **names only** under Vercel Project → Settings → Environment Variables, for Preview/Production as needed:

   - `SUPABASE_URL`
   - `SUPABASE_ANON_KEY` (publishable/anon key; returned only by `/api/public-config`)
   - `SUPABASE_SERVICE_ROLE_KEY`
   - `RAZORPAY_KEY_ID`
   - `RAZORPAY_KEY_SECRET`
   - `RAZORPAY_WEBHOOK_SECRET`
   - `CLINIC_EMAIL`
   - `RESEND_API_KEY`
   - `CRON_SECRET`
   - `APP_URL`
   - `EMAILS_ENABLED`
   - Optional: `MEETING_PROVIDER`, `JITSI_DOMAIN`

   For **Vercel Preview**, scope values to Preview and use only isolated Supabase project `ypmbuevfebvtfgldtbrb` and Razorpay test credentials (`RAZORPAY_KEY_ID` must start with `rzp_test_`). Set `EMAILS_ENABLED=false` and `MEETING_PROVIDER=jitsi`; Preview code blocks Resend and Google Calendar invitations regardless of email settings. Configure the Razorpay webhook in **Test Mode** to the Preview deployment URL ending in `/api/razorpay-webhook`, subscribing to `payment.captured` and `order.paid`, and use its test webhook secret. Keep test-project Auth email delivery disabled or routed to a test inbox and use synthetic patient addresses. `VERCEL_ENV` and `VERCEL_URL` are supplied by Vercel. The public config endpoint returns HTTP 503 if Supabase configuration is missing or Preview points anywhere other than the test project; there is no production fallback. It returns only the Supabase URL and public anon/publishable key—service-role and payment secrets remain server-only. Configure production separately with its production Supabase project and live Razorpay keys. Enable production mail only with `EMAILS_ENABLED=true`.

   For isolated database testing, run [test_database_setup.sql](./test_database_setup.sql) only in the separate Supabase test project. The Vercel Preview database and Razorpay configuration must also use their test environments; no production database or payment fallback is used.
6. Redeploy on Vercel with no build command. `vercel.json` retains the existing CSP and adds Razorpay Checkout/API script, frame, connection, and form destinations. It also schedules the reminder/cleanup endpoint every five minutes; ensure the Vercel plan/project supports Cron Jobs at that cadence.
7. Publish `privacy.html` and have the clinic review the retention/deletion terms and telemedicine notice before collecting health information. Supabase, Vercel, Resend, and the meeting provider must be configured for the clinic's privacy and retention obligations.

### Consultation checklist

- Complete a guest consultation: select a live doctor, complete consent/questionnaire, upload a permitted report, choose an available slot, pay by UPI, and see the confirmation and calendar file.
- Close checkout and resume the saved payment; also check a failed payment and choose another time.
- Simulate two patients selecting the same slot; only one reservation should succeed.
- Let a payment hold expire and confirm the time becomes available again.
- Close the browser after payment and confirm the signed webhook completes the booking; resend a duplicate webhook and confirm there is no duplicate confirmation email.
- Select a red-flag symptom and confirm payment is blocked.
- Temporarily misconfigure email delivery and confirm the booking still becomes confirmed and the failed email is queued for retry.
- Sign in as one customer and confirm they can read only their own consultation; try a second account and anonymous table/storage access to confirm denial.
- In admin, filter by doctor/date/status, open reports, copy the meeting link, resend mail, reschedule, cancel, mark completed/no-show, export CSV, and mark a Razorpay-refunded payment as refunded.
- Verify existing clinic booking, product/order checkout, and admin flows still work after deployment.

### Security and privacy review notes

Consultation and payment records have RLS enabled, with client writes revoked and only the authenticated owner allowed to select their own consultation row. Public slot lookup returns times only. All payment confirmation, admin actions, and private file links use server-side endpoints; reports are in a private bucket and signed for short periods. Payment verification checks the Razorpay HMAC, fetches payment details server-side, and uses a unique attempt record plus an idempotent database RPC. Email delivery is queued separately so provider failure does not reverse a paid booking. Request attempts are limited by a keyed IP hash over a ten-minute window. Meeting links are high entropy, but default public Jitsi rooms do not provide identity-based access control; use a private provider/managed tenant for sensitive sessions. The privacy page describes a three-year target retention period; the clinic should verify legal applicability and deletion obligations before launch.
