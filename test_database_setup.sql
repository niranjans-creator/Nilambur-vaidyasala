-- Fresh Supabase TEST project only. This file is intentionally self-contained.
-- Execution order: schema.sql -> customer_accounts.sql -> security_hardening.sql
-- -> doctor_directory.sql -> online_consultations.sql -> order_tracking.sql
-- -> offline_booking_payments.sql -> explicit RLS and Data API grants.
-- No admin identity is seeded. Add an approved test admin after creating its
-- user in this TEST project's Auth; do not put a personal email in this file.
-- Requires Supabase-managed auth/storage schemas and anon/authenticated/service_role roles.
-- No patient rows, API keys, passwords, or payment secrets are seeded here.
-- Execute once from top to bottom in the Supabase SQL Editor for the TEST project.

create extension if not exists pgcrypto with schema extensions;


-- 01. BEGIN schema.sql
-- Run this whole file once in Supabase > SQL Editor.
create table products(
  id uuid primary key default gen_random_uuid(),
  name text not null, description text,
  price numeric not null check (price >= 0),
  category text, emoji text, image_url text,
  active boolean not null default true,
  created_at timestamptz not null default now());

create table doctors(
  id uuid primary key default gen_random_uuid(),
  name text not null, dept text, qualification text, experience text, photo_url text,
  created_at timestamptz not null default now());

create table bookings(
  id uuid primary key default gen_random_uuid(),
  ref text, dept text not null,
  appt_date date not null, appt_time text not null,
  name text not null check (char_length(name) <= 100),
  age int check (age between 0 and 120),
  phone text not null check (char_length(phone) <= 20),
  note text check (char_length(note) <= 500),
  status text not null default 'new' check (status in ('new','confirmed','completed','cancelled')),
  created_at timestamptz not null default now());
-- One active booking per department/date/time: blocks double booking.
create unique index one_booking_per_slot on bookings(dept, appt_date, appt_time) where status <> 'cancelled';

create table orders(
  id uuid primary key default gen_random_uuid(),
  oid text, name text not null check (char_length(name) <= 100),
  phone text not null check (char_length(phone) <= 20),
  addr text, pin text,
  items jsonb not null check (jsonb_typeof(items) = 'array'),
  total numeric not null check (total >= 0),
  payment text not null default 'COD',
  status text not null default 'new' check (status in ('new','confirmed','shipped','delivered','cancelled')),
  created_at timestamptz not null default now());

-- Keep appointment validity on the database side too; browser checks can be bypassed.
create function validate_booking_schedule() returns trigger language plpgsql
set search_path = '' as $$
declare dow int; slot_minutes int;
begin
  if new.dept not in ('General Physician','Orthopaedics & Sports Injury','Spine & Back Care','Skin & Beauty Care') then
    raise exception 'Invalid department';
  end if;
  dow := extract(dow from new.appt_date);
  slot_minutes := split_part(new.appt_time, ':', 1)::int * 60 + split_part(new.appt_time, ':', 2)::int;
  if new.appt_time !~ '^(09|10|11|12|14|15|16):(00|30)$' then raise exception 'Invalid appointment time'; end if;
  if new.dept = 'Orthopaedics & Sports Injury' and (dow not in (1,4) or slot_minutes < 600 or slot_minutes >= 720) then raise exception 'Outside consultation schedule'; end if;
  if new.dept = 'Spine & Back Care' and (dow <> 0 or slot_minutes < 900 or slot_minutes >= 1020) then raise exception 'Outside consultation schedule'; end if;
  if new.dept in ('General Physician','Skin & Beauty Care') and (dow not in (1,2,3,4,5,6) or slot_minutes not in (540,570,600,630,660,690,720,750,840,870,900,930,960,990)) then raise exception 'Outside consultation schedule'; end if;
  return new;
end $$;
create trigger bookings_validate_schedule before insert or update of dept, appt_date, appt_time on bookings
for each row execute function validate_booking_schedule();

create table admins(email text primary key);
create function is_admin() returns boolean language sql security definer stable set search_path = public as
$$ select exists(select 1 from admins where email = (auth.jwt() ->> 'email')) $$;
grant execute on function is_admin() to anon, authenticated;

-- Public can see booked TIMES only (no patient data).
create function taken_slots(d date, dp text) returns table(appt_time text) language sql security definer set search_path = public as
$$ select b.appt_time from bookings b where b.appt_date = d and b.dept = dp and b.status <> 'cancelled' $$;
grant execute on function taken_slots(date, text) to anon, authenticated;

alter table products enable row level security;
alter table doctors  enable row level security;
alter table bookings enable row level security;
alter table orders   enable row level security;
alter table admins   enable row level security;

create policy "public reads live products" on products for select using (active or is_admin());
create policy "admin writes products" on products for all to authenticated using (is_admin()) with check (is_admin());
create policy "public reads doctors" on doctors for select using (true);
create policy "admin writes doctors" on doctors for all to authenticated using (is_admin()) with check (is_admin());
create policy "public creates bookings" on bookings for insert to anon, authenticated with check (status = 'new');
create policy "admin manages bookings" on bookings for all to authenticated using (is_admin()) with check (is_admin());
create policy "public creates orders" on orders for insert to anon, authenticated with check (status = 'new' and payment = 'COD');
create policy "admin manages orders" on orders for all to authenticated using (is_admin()) with check (is_admin());

-- Storage is Supabase-managed. After this SQL completes, use Dashboard > Storage:
-- create public bucket "images" and private bucket "consultation-reports".
-- In Storage > Policies, add these policies on storage.objects:
--   "public reads images": SELECT, target role public, USING (bucket_id = 'images').
--   "admin writes images": ALL, target role authenticated,
--     USING and WITH CHECK (bucket_id = 'images' AND public.is_admin()).
-- Do not add anon/authenticated policies for consultation-reports; APIs use signed URLs.
-- Set consultation-reports to a 5 MB limit and allow JPEG, PNG, WebP, and PDF only.
-- Do not ALTER, GRANT, or create/drop policies on Supabase-owned storage tables here.

-- Add an approved test admin manually after creating that user in this TEST
-- project's Auth: INSERT INTO public.admins(email) VALUES ('<TEST_ADMIN_EMAIL>');
-- 01. END schema.sql


-- 02. BEGIN customer_accounts.sql
-- Run once in Supabase SQL Editor after schema.sql to enable customer accounts.

alter table public.bookings
  add column if not exists user_id uuid references auth.users(id) on delete set null;
alter table public.orders
  add column if not exists user_id uuid references auth.users(id) on delete set null;

create index if not exists bookings_user_id_created_at_idx
  on public.bookings(user_id, created_at desc);
create index if not exists orders_user_id_created_at_idx
  on public.orders(user_id, created_at desc);

create table if not exists public.profiles(
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null default '',
  phone text not null default '',
  created_at timestamptz not null default now());

alter table public.profiles enable row level security;
grant select, insert, update on public.profiles to authenticated;

drop policy if exists "customers read own profile" on public.profiles;
create policy "customers read own profile" on public.profiles
  for select to authenticated using (id = auth.uid());
drop policy if exists "customers create own profile" on public.profiles;
create policy "customers create own profile" on public.profiles
  for insert to authenticated with check (id = auth.uid());
drop policy if exists "customers update own profile" on public.profiles;
create policy "customers update own profile" on public.profiles
  for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

create or replace function public.create_customer_profile()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.profiles(id, full_name, phone)
  values (
    new.id,
    coalesce(new.raw_user_meta_data ->> 'full_name', ''),
    coalesce(new.raw_user_meta_data ->> 'phone', '')
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists create_customer_profile on auth.users;
create trigger create_customer_profile
  after insert on auth.users
  for each row execute function public.create_customer_profile();

insert into public.profiles(id, full_name, phone)
select id,
       coalesce(raw_user_meta_data ->> 'full_name', ''),
       coalesce(raw_user_meta_data ->> 'phone', '')
from auth.users
on conflict (id) do nothing;

drop policy if exists "public creates bookings" on public.bookings;
create policy "public creates bookings" on public.bookings
  for insert to anon with check (status = 'new' and user_id is null);
drop policy if exists "customers create bookings" on public.bookings;
create policy "customers create bookings" on public.bookings
  for insert to authenticated with check (status = 'new' and user_id = auth.uid());
drop policy if exists "customers read own bookings" on public.bookings;
create policy "customers read own bookings" on public.bookings
  for select to authenticated using (user_id = auth.uid());

drop policy if exists "public creates orders" on public.orders;
create policy "public creates orders" on public.orders
  for insert to anon with check (status = 'new' and payment = 'COD' and user_id is null);
drop policy if exists "customers create orders" on public.orders;
create policy "customers create orders" on public.orders
  for insert to authenticated with check (
    status = 'new' and payment = 'COD' and user_id = auth.uid()
  );
drop policy if exists "customers read own orders" on public.orders;
create policy "customers read own orders" on public.orders
  for select to authenticated using (user_id = auth.uid());
-- 02. END customer_accounts.sql


-- 03. BEGIN security_hardening.sql
-- Apply after schema.sql and customer_accounts.sql in Supabase SQL Editor.
-- Restricts writes and makes prices, totals, and appointment schedules authoritative.

create or replace function public.validate_booking_schedule() returns trigger
language plpgsql set search_path = '' as $$
declare dow int; slot_minutes int;
begin
  if new.dept not in ('General Physician','Orthopaedics & Sports Injury','Spine & Back Care','Skin & Beauty Care') then raise exception 'Invalid department'; end if;
  dow := extract(dow from new.appt_date);
  slot_minutes := split_part(new.appt_time, ':', 1)::int * 60 + split_part(new.appt_time, ':', 2)::int;
  if new.appt_time !~ '^(09|10|11|12|13|14|15|16):(00|30)$' then raise exception 'Invalid appointment time'; end if;
  if new.dept = 'Orthopaedics & Sports Injury' and (dow not in (1,4) or slot_minutes < 600 or slot_minutes >= 720) then raise exception 'Outside consultation schedule'; end if;
  if new.dept = 'Spine & Back Care' and (dow <> 0 or slot_minutes < 900 or slot_minutes >= 1020) then raise exception 'Outside consultation schedule'; end if;
  if new.dept in ('General Physician','Skin & Beauty Care') and (dow not in (1,2,3,4,5,6) or slot_minutes < 540 or slot_minutes >= 1020) then raise exception 'Outside consultation schedule'; end if;
  return new;
end $$;
drop trigger if exists bookings_validate_schedule on public.bookings;
create trigger bookings_validate_schedule before insert or update of dept, appt_date, appt_time on public.bookings
for each row execute function public.validate_booking_schedule();

-- Remove broad writes; customers can only submit bookings and call the trusted order RPC.
drop policy if exists "public creates bookings" on public.bookings;
drop policy if exists "customers create bookings" on public.bookings;
create policy "public creates anonymous bookings" on public.bookings for insert to anon
  with check (status = 'new' and user_id is null);
create policy "customers create own bookings" on public.bookings for insert to authenticated
  with check (status = 'new' and user_id = auth.uid());

drop policy if exists "public creates orders" on public.orders;
drop policy if exists "customers create orders" on public.orders;
revoke insert on public.orders from anon, authenticated;

create or replace function public.place_order(p_name text, p_phone text, p_addr text, p_pin text, p_items jsonb)
returns table(order_code text, order_total numeric)
language plpgsql security definer set search_path = '' as $$
declare item jsonb; product_id uuid; qty int; product_row record; order_items jsonb := '[]'::jsonb; subtotal numeric := 0; shipping numeric; code text;
begin
  if char_length(trim(coalesce(p_name,''))) < 2 or char_length(p_name) > 100 then raise exception 'Invalid name'; end if;
  if p_phone !~ '^[+0-9][0-9 -]{7,14}$' then raise exception 'Invalid phone'; end if;
  if char_length(trim(coalesce(p_addr,''))) < 8 or char_length(p_addr) > 1000 then raise exception 'Invalid address'; end if;
  if p_pin !~ '^[0-9]{6}$' then raise exception 'Invalid PIN code'; end if;
  if coalesce(jsonb_typeof(p_items),'') <> 'array' or jsonb_array_length(p_items) = 0 or jsonb_array_length(p_items) > 50 then raise exception 'Invalid items'; end if;
  for item in select value from jsonb_array_elements(p_items) loop
    if item->>'id' is null or coalesce(item->>'q','') !~ '^[1-9][0-9]{0,2}$' then raise exception 'Invalid item quantity'; end if;
    product_id := (item->>'id')::uuid; qty := (item->>'q')::int;
    select id, name, price into product_row from public.products where id = product_id and active;
    if not found then raise exception 'Product unavailable'; end if;
    subtotal := subtotal + product_row.price * qty;
    order_items := order_items || jsonb_build_array(jsonb_build_object('id', product_row.id, 'n', product_row.name, 'q', qty, 'p', product_row.price));
  end loop;
  shipping := case when subtotal = 0 or subtotal >= 999 then 0 else 60 end;
  code := 'NV' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10));
  insert into public.orders(oid,name,phone,addr,pin,items,total,payment,status,user_id)
  values(code,trim(p_name),trim(p_phone),trim(p_addr),p_pin,order_items,subtotal+shipping,'COD','new',auth.uid());
  return query select code, subtotal + shipping;
end $$;
revoke all on function public.place_order(text,text,text,text,jsonb) from public;
grant execute on function public.place_order(text,text,text,text,jsonb) to anon, authenticated;

-- Admin policies are intentionally limited to authenticated users whose email is in admins.
-- Customers retain their own-row read policies from customer_accounts.sql.
-- 03. END security_hardening.sql


-- 04. BEGIN doctor_directory.sql
-- Seed the doctors and departments shown on the clinic poster.
-- Safe to run again; also corrects the former spelling of Dr. Salim's name.
update public.doctors
set name = 'Dr. Salim M. Thamban'
where lower(name) = lower('Dr. Salim M. Thonnur')
  and not exists (
    select 1 from public.doctors existing
    where lower(existing.name) = lower('Dr. Salim M. Thamban')
  );

update public.doctors
set name = 'Dr. Mohammed Ameen'
where lower(name) = lower('Dr. Muhammad Ameen')
  and not exists (
    select 1 from public.doctors existing
    where lower(existing.name) = lower('Dr. Mohammed Ameen')
  );

update public.doctors
set dept = 'Liver & Skin Care',
    qualification = 'B.A.M.S.',
    photo_url = 'doctor-adarsh.jpg'
where lower(name) = lower('Dr. Adarsh');

insert into public.doctors(name, dept, qualification, photo_url)
select d.name, d.dept, d.qualification, d.photo_url
from (values
  ('Dr. Sheji U.K.', 'General Physician', 'B.A.M.S.', 'doctor-sheji.jpg'),
  ('Dr. Mohammed Ameen', 'Orthopaedics & Sports Injury', 'B.A.M.S.', 'doctor-ameen.jpg'),
  ('Dr. Salim M. Thamban', 'Spine & Back Care', 'B.A.M.S.', 'doctor-salim.jpg'),
  ('Dr. Sripriya R.U.', 'Skin & Beauty Care', 'B.A.M.S.', 'doctor-sripriya.jpg'),
  ('Dr. Adarsh', 'Liver & Skin Care', 'B.A.M.S.', 'doctor-adarsh.jpg')
) as d(name, dept, qualification, photo_url)
where not exists (
  select 1 from public.doctors existing
  where lower(existing.name) = lower(d.name)
);
-- 04. END doctor_directory.sql


-- 05. BEGIN online_consultations.sql
-- Online consultations. Run after schema.sql, customer_accounts.sql, and security_hardening.sql.
-- All sensitive writes, payment confirmation, mail queue operations and file access use server-only APIs.

create table if not exists public.doctor_online_slots (
  id uuid primary key default gen_random_uuid(),
  doctor_id uuid not null references public.doctors(id) on delete cascade,
  weekday smallint not null check (weekday between 0 and 6),
  start_time time not null,
  end_time time not null,
  slot_minutes smallint not null check (slot_minutes in (15,20)),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  check (end_time > start_time),
  unique (doctor_id, weekday, start_time, end_time)
);
create index if not exists doctor_online_slots_lookup_idx
  on public.doctor_online_slots(doctor_id, weekday) where is_active;

create table if not exists public.online_consultation_settings (
  singleton boolean primary key default true check (singleton),
  fee_paise integer not null default 15000 check (fee_paise between 100 and 10000000),
  updated_at timestamptz not null default now()
);
insert into public.online_consultation_settings(singleton, fee_paise)
values (true, 15000) on conflict (singleton) do nothing;

create table if not exists public.online_consultations (
  id uuid primary key default gen_random_uuid(),
  reference text not null unique,
  user_id uuid references auth.users(id) on delete set null,
  access_token_hash text not null,
  doctor_id uuid not null references public.doctors(id) on delete restrict,
  doctor_name text not null check (char_length(doctor_name) between 2 and 120),
  department text not null check (char_length(department) between 2 and 120),
  qualification text not null default '' check (char_length(qualification) <= 120),
  patient_name text not null check (char_length(patient_name) between 2 and 120),
  age smallint not null check (age between 1 and 120),
  gender text not null check (gender in ('female','male','nonbinary','prefer_not_to_say')),
  phone text not null check (phone ~ '^[+0-9][0-9 -]{7,14}$'),
  patient_email text not null check (patient_email ~* '^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$'),
  questionnaire jsonb not null check (jsonb_typeof(questionnaire) = 'object'),
  uploaded_files jsonb not null default '[]'::jsonb check (jsonb_typeof(uploaded_files) = 'array'),
  appointment_date date,
  appointment_time time,
  timezone text not null default 'Asia/Kolkata' check (timezone = 'Asia/Kolkata'),
  status text not null default 'payment_pending' check (status in ('payment_pending','pending_payment','payment_conflict','confirmed','completed','no_show','cancelled','expired')),
  payment_status text not null default 'pending' check (payment_status in ('pending','paid','failed','refunded')),
  amount_paise integer not null default 15000 check (amount_paise between 100 and 10000000),
  razorpay_order_id text unique,
  razorpay_payment_id text unique,
  paid_at timestamptz,
  hold_expires_at timestamptz,
  meeting_url text not null,
  report_html text,
  report_generated_at timestamptz,
  cancellation_reason text check (char_length(cancellation_reason) <= 500),
  terminal_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check ((appointment_date is null) = (appointment_time is null))
);
alter table public.online_consultations add column if not exists terminal_at timestamptz;
alter table public.online_consultations add column if not exists report_html text;
alter table public.online_consultations add column if not exists report_generated_at timestamptz;

create index if not exists online_consultations_user_created_idx
  on public.online_consultations(user_id, created_at desc);
create index if not exists online_consultations_date_idx
  on public.online_consultations(appointment_date, appointment_time);
create index if not exists online_consultations_terminal_idx
  on public.online_consultations(terminal_at) where terminal_at is not null;
create unique index if not exists one_active_online_consultation_per_slot
  on public.online_consultations(doctor_id, appointment_date, appointment_time)
  where status in ('pending_payment','confirmed');

create table if not exists public.online_consultation_events (
  id bigint generated always as identity primary key,
  consultation_id uuid not null references public.online_consultations(id) on delete cascade,
  status text not null,
  note text not null default '',
  created_at timestamptz not null default now()
);
create index if not exists online_consultation_events_consultation_idx
  on public.online_consultation_events(consultation_id, created_at);

create table if not exists public.online_consultation_payments (
  id uuid primary key default gen_random_uuid(),
  consultation_id uuid not null references public.online_consultations(id) on delete cascade,
  razorpay_order_id text not null unique,
  razorpay_payment_id text unique,
  amount_paise integer not null check (amount_paise between 100 and 10000000),
  state text not null default 'created' check (state in ('created','paid','refund_required','refunded','failed')),
  created_at timestamptz not null default now(),
  paid_at timestamptz
);
create index if not exists online_consultation_payments_consultation_idx
  on public.online_consultation_payments(consultation_id, created_at desc);

create table if not exists public.online_consultation_email_jobs (
  id uuid primary key default gen_random_uuid(),
  consultation_id uuid not null references public.online_consultations(id) on delete cascade,
  kind text not null check (kind in ('patient_confirmation','clinic_confirmation','patient_reminder','clinic_reminder','clinic_payment_conflict') or kind like 'resend\_%' or kind like 'patient_report\_%'),
  state text not null default 'pending' check (state in ('pending','sending','sent','failed')),
  attempt_count integer not null default 0,
  last_error text,
  updated_at timestamptz not null default now(),
  sent_at timestamptz,
  unique (consultation_id, kind)
);
create index if not exists online_consultation_email_jobs_retry_idx
  on public.online_consultation_email_jobs(state, updated_at);

create table if not exists public.online_consultation_rate_limits (
  key_hash text primary key,
  window_started_at timestamptz not null default now(),
  attempts integer not null default 0
);

alter table public.doctor_online_slots enable row level security;
alter table public.online_consultation_settings enable row level security;
alter table public.online_consultations enable row level security;
alter table public.online_consultation_events enable row level security;
alter table public.online_consultation_payments enable row level security;
alter table public.online_consultation_email_jobs enable row level security;
alter table public.online_consultation_rate_limits enable row level security;

revoke all on public.doctor_online_slots, public.online_consultation_settings,
  public.online_consultation_events, public.online_consultation_payments, public.online_consultation_email_jobs,
  public.online_consultation_rate_limits from public, anon, authenticated;
revoke all on public.online_consultations from public, anon, authenticated;
grant select on public.online_consultations to authenticated;
drop policy if exists "patients read own online consultations" on public.online_consultations;
create policy "patients read own online consultations" on public.online_consultations
  for select to authenticated using (user_id = auth.uid());

-- The private consultation-reports bucket is configured in the Dashboard above.
-- Patients receive short-lived signed upload URLs; browser roles get no access policy.

create or replace function public.reserve_online_consultation(
  p_consultation_id uuid, p_date date, p_time time
) returns boolean language plpgsql security definer set search_path = '' as $$
declare reserved_id uuid; local_now timestamp;
begin
  local_now := now() at time zone 'Asia/Kolkata';
  if p_date < local_now::date or (p_date = local_now::date and p_time <= local_now::time) then return false; end if;
  update public.online_consultations c
  set appointment_date=p_date, appointment_time=p_time, status='pending_payment',
      hold_expires_at=now()+interval '15 minutes', updated_at=now()
  where c.id=p_consultation_id and c.status in ('payment_pending','expired')
    and c.payment_status='pending'
    and exists (
      select 1 from public.doctor_online_slots s
      where s.doctor_id=c.doctor_id and s.weekday=extract(dow from p_date)::smallint and s.is_active
        and p_time >= s.start_time and p_time < s.end_time
        and mod(extract(epoch from (p_time-s.start_time))::integer/60,s.slot_minutes)=0
    )
  returning c.id into reserved_id;
  return reserved_id is not null;
exception when unique_violation then return false;
end;
$$;

create or replace function public.release_online_consultation_hold(p_consultation_id uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare released_id uuid;
begin
  update public.online_consultations set status='payment_pending', hold_expires_at=null,
    razorpay_order_id=null, updated_at=now()
  where id=p_consultation_id and status='pending_payment' and payment_status='pending'
  returning id into released_id;
  return released_id is not null;
end;
$$;

create or replace function public.reschedule_online_consultation(p_consultation_id uuid,p_date date,p_time time)
returns boolean language plpgsql security definer set search_path = '' as $$
declare changed_id uuid; local_now timestamp;
begin
  local_now := now() at time zone 'Asia/Kolkata';
  if p_date < local_now::date or (p_date = local_now::date and p_time <= local_now::time) then return false; end if;
  update public.online_consultations c set appointment_date=p_date,appointment_time=p_time,terminal_at=null,updated_at=now()
  where c.id=p_consultation_id and c.status in ('confirmed','payment_conflict') and exists (
    select 1 from public.doctor_online_slots s
    where s.doctor_id=c.doctor_id and s.weekday=extract(dow from p_date)::smallint and s.is_active
      and p_time >= s.start_time and p_time < s.end_time
      and mod(extract(epoch from (p_time-s.start_time))::integer/60,s.slot_minutes)=0
  ) returning c.id into changed_id;
  if changed_id is not null then
    update public.online_consultations set status='confirmed',cancellation_reason=null,updated_at=now() where id=p_consultation_id;
    insert into public.online_consultation_events(consultation_id,status,note)
    values(p_consultation_id,'confirmed','Rescheduled by clinic');
  end if;
  return changed_id is not null;
exception when unique_violation then return false;
end;
$$;

create or replace function public.confirm_online_consultation_payment(
  p_order_id text, p_payment_id text, p_amount_paise integer, p_currency text
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.online_consultations%rowtype; pay public.online_consultation_payments%rowtype;
begin
  select * into pay from public.online_consultation_payments where razorpay_order_id=p_order_id for update;
  if not found then return null; end if;
  select * into c from public.online_consultations where id=pay.consultation_id for update;
  if p_amount_paise <> pay.amount_paise or p_currency <> 'INR' then raise exception 'Payment amount mismatch'; end if;
  if pay.state in ('paid','refunded') then return jsonb_build_object('consultation_id',c.id,'newly_confirmed',false); end if;
  if c.payment_status='paid' then
    update public.online_consultation_payments set state='refund_required',razorpay_payment_id=p_payment_id,paid_at=now() where id=pay.id;
    insert into public.online_consultation_email_jobs(consultation_id,kind) values(c.id,'clinic_payment_conflict') on conflict (consultation_id,kind) do nothing;
    return jsonb_build_object('consultation_id',c.id,'newly_confirmed',false,'payment_conflict',true);
  end if;
  begin
    update public.online_consultations set status='confirmed',payment_status='paid',
      razorpay_payment_id=p_payment_id,paid_at=now(),hold_expires_at=null,updated_at=now()
    where id=c.id and status in ('pending_payment','payment_pending') and appointment_date is not null;
  exception when unique_violation then
    update public.online_consultation_payments set state='refund_required',razorpay_payment_id=p_payment_id,paid_at=now() where id=pay.id;
    update public.online_consultations set status='payment_conflict',payment_status='paid',paid_at=now(),razorpay_payment_id=p_payment_id,terminal_at=coalesce(terminal_at,now()),updated_at=now() where id=c.id;
    insert into public.online_consultation_events(consultation_id,status,note) values(c.id,'payment_conflict','Payment received after the original slot was no longer available');
    insert into public.online_consultation_email_jobs(consultation_id,kind) values(c.id,'clinic_payment_conflict') on conflict (consultation_id,kind) do nothing;
    return jsonb_build_object('consultation_id',c.id,'newly_confirmed',false,'payment_conflict',true);
  end;
  if not found then
    update public.online_consultation_payments set state='refund_required',razorpay_payment_id=p_payment_id,paid_at=now() where id=pay.id;
    update public.online_consultations set status='payment_conflict',payment_status='paid',paid_at=now(),razorpay_payment_id=p_payment_id,terminal_at=coalesce(terminal_at,now()),updated_at=now() where id=c.id;
    insert into public.online_consultation_events(consultation_id,status,note) values(c.id,'payment_conflict','Payment received after consultation state changed');
    insert into public.online_consultation_email_jobs(consultation_id,kind) values(c.id,'clinic_payment_conflict') on conflict (consultation_id,kind) do nothing;
    return jsonb_build_object('consultation_id',c.id,'newly_confirmed',false,'payment_conflict',true);
  end if;
  update public.online_consultation_payments set state='paid',razorpay_payment_id=p_payment_id,paid_at=now() where id=pay.id;
  insert into public.online_consultation_events(consultation_id,status,note)
    values (c.id,'confirmed','Payment verified; consultation confirmed');
  insert into public.online_consultation_email_jobs(consultation_id,kind)
    values (c.id,'patient_confirmation'),(c.id,'clinic_confirmation')
    on conflict (consultation_id,kind) do nothing;
  return jsonb_build_object('consultation_id',c.id,'newly_confirmed',true,'payment_conflict',false);
end;
$$;

create or replace function public.allow_online_consult_request(p_key_hash text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare n integer;
begin
  delete from public.online_consultation_rate_limits where window_started_at < now()-interval '1 day';
  insert into public.online_consultation_rate_limits(key_hash,window_started_at,attempts)
    values(p_key_hash,now(),1)
  on conflict(key_hash) do update set
    window_started_at=case when now()-public.online_consultation_rate_limits.window_started_at >= interval '10 minutes' then now() else public.online_consultation_rate_limits.window_started_at end,
    attempts=case when now()-public.online_consultation_rate_limits.window_started_at >= interval '10 minutes' then 1 else public.online_consultation_rate_limits.attempts+1 end
  returning attempts into n;
  return n <= 5;
end;
$$;

create or replace function public.claim_online_consult_email_job(p_job_id uuid)
returns setof public.online_consultation_email_jobs language plpgsql security definer set search_path = '' as $$
begin
  return query update public.online_consultation_email_jobs j
    set state='sending',attempt_count=j.attempt_count+1,updated_at=now()
    where j.id=p_job_id and (j.state in ('pending','failed') or (j.state='sending' and j.updated_at < now()-interval '15 minutes'))
    returning j.*;
end;
$$;

create or replace function public.finish_online_consult_email_job(p_job_id uuid,p_success boolean,p_error text default null)
returns void language sql security definer set search_path = '' as $$
  update public.online_consultation_email_jobs
  set state=case when p_success then 'sent' else 'failed' end,
      last_error=case when p_success then null else left(coalesce(p_error,'Email send failed'),1000) end,
      sent_at=case when p_success then now() else sent_at end,updated_at=now()
  where id=p_job_id and state='sending'
$$;

revoke all on function public.reserve_online_consultation(uuid,date,time) from public, anon, authenticated;
revoke all on function public.release_online_consultation_hold(uuid) from public, anon, authenticated;
revoke all on function public.reschedule_online_consultation(uuid,date,time) from public, anon, authenticated;
revoke all on function public.confirm_online_consultation_payment(text,text,integer,text) from public, anon, authenticated;
revoke all on function public.allow_online_consult_request(text) from public, anon, authenticated;
revoke all on function public.claim_online_consult_email_job(uuid) from public, anon, authenticated;
revoke all on function public.finish_online_consult_email_job(uuid,boolean,text) from public, anon, authenticated;
grant execute on function public.reserve_online_consultation(uuid,date,time) to service_role;
grant execute on function public.release_online_consultation_hold(uuid) to service_role;
grant execute on function public.reschedule_online_consultation(uuid,date,time) to service_role;
grant execute on function public.confirm_online_consultation_payment(text,text,integer,text) to service_role;
grant execute on function public.allow_online_consult_request(text) to service_role;
grant execute on function public.claim_online_consult_email_job(uuid) to service_role;
grant execute on function public.finish_online_consult_email_job(uuid,boolean,text) to service_role;
-- 05. END online_consultations.sql


-- 06. BEGIN order_tracking.sql
-- Order tracking and customer cancellation. Run after security_hardening.sql.
-- All customer-facing order lookup/change operations go through narrow RPCs.

alter table public.orders add column if not exists cancelled_at timestamptz;
alter table public.orders add column if not exists cancel_reason text;
update public.orders
set cancelled_at = coalesce(cancelled_at, created_at),
    cancel_reason = coalesce(nullif(cancel_reason, ''), 'Previously cancelled')
where status = 'cancelled';

create table if not exists public.order_events (
  id bigint generated always as identity primary key,
  order_id uuid not null references public.orders(id) on delete cascade,
  status text not null check (status in ('new','confirmed','shipped','delivered','cancelled')),
  note text not null default '',
  created_at timestamptz not null default now()
);
create index if not exists order_events_order_created_idx on public.order_events(order_id, created_at);
alter table public.order_events enable row level security;
revoke all on public.order_events from public, anon, authenticated;

-- Backfill one placed event per existing order; safe to repeat.
insert into public.order_events(order_id, status, note, created_at)
select o.id, 'new', 'Order placed', o.created_at
from public.orders o
where not exists (
  select 1 from public.order_events e where e.order_id = o.id and e.status = 'new'
);
insert into public.order_events(order_id, status, note, created_at)
select o.id, 'cancelled', coalesce(nullif(o.cancel_reason, ''), 'Previously cancelled'), coalesce(o.cancelled_at, o.created_at)
from public.orders o
where o.status = 'cancelled'
  and not exists (select 1 from public.order_events e where e.order_id = o.id and e.status = 'cancelled');
-- Existing orders do not have a prior status audit trail. Record the current
-- non-new state at migration time, clearly marked as a baseline in its note.
insert into public.order_events(order_id, status, note, created_at)
select o.id, o.status, 'Status baseline at tracking setup; earlier history unavailable', clock_timestamp()
from public.orders o
where o.status not in ('new','cancelled')
  and not exists (select 1 from public.order_events e where e.order_id = o.id and e.status = o.status);

create or replace function public.record_order_status_event()
returns trigger language plpgsql security definer set search_path = '' as $$
declare event_note text;
begin
  if tg_op = 'INSERT' then
    insert into public.order_events(order_id, status, note, created_at)
    values (new.id, new.status, 'Order placed', new.created_at);
    return new;
  end if;
  if new.status is distinct from old.status then
    event_note := case
      when new.status = 'cancelled' then coalesce(nullif(new.cancel_reason, ''), 'Cancelled by staff')
      when new.status = 'confirmed' then 'Order confirmed'
      when new.status = 'shipped' then 'Order shipped'
      when new.status = 'delivered' then 'Order delivered'
      else 'Order status updated'
    end;
    insert into public.order_events(order_id, status, note)
    values (new.id, new.status, event_note);
  end if;
  return new;
end;
$$;
drop trigger if exists orders_record_status_event on public.orders;
create trigger orders_record_status_event
after insert or update of status on public.orders
for each row execute function public.record_order_status_event();

-- Store only a keyed hash of the phone number for the anonymous 10-attempt /
-- 15-minute lookup and cancellation limit. No client role can inspect either table.
create table if not exists public.order_lookup_secret (
  singleton boolean primary key default true check (singleton),
  secret text not null
);
alter table public.order_lookup_secret enable row level security;
revoke all on public.order_lookup_secret from public, anon, authenticated;
insert into public.order_lookup_secret(singleton, secret)
values (true, gen_random_uuid()::text)
on conflict (singleton) do nothing;

create table if not exists public.order_lookup_attempts (
  phone_hash text primary key,
  window_started_at timestamptz not null default now(),
  attempts integer not null default 0
);
create index if not exists order_lookup_attempts_window_started_idx on public.order_lookup_attempts(window_started_at);
alter table public.order_lookup_attempts enable row level security;
revoke all on public.order_lookup_attempts from public, anon, authenticated;

create or replace function public.order_lookup_allowed(p_phone_hash text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare current_attempts integer;
begin
  delete from public.order_lookup_attempts
  where window_started_at < clock_timestamp() - interval '1 day';
  insert into public.order_lookup_attempts(phone_hash, window_started_at, attempts)
  values (p_phone_hash, clock_timestamp(), 1)
  on conflict (phone_hash) do update set
    window_started_at = case
      when clock_timestamp() - public.order_lookup_attempts.window_started_at >= interval '15 minutes'
        then clock_timestamp()
      else public.order_lookup_attempts.window_started_at
    end,
    attempts = case
      when clock_timestamp() - public.order_lookup_attempts.window_started_at >= interval '15 minutes'
        then 1
      else public.order_lookup_attempts.attempts + 1
    end
  returning attempts into current_attempts;
  return current_attempts <= 10;
end;
$$;
revoke all on function public.order_lookup_allowed(text) from public, anon, authenticated;

create or replace function public.track_order(p_code text, p_phone text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare result jsonb; normalized_phone text; phone_digest text; allowed boolean;
begin
  if coalesce(p_code, '') !~ '^NV[A-F0-9]{10}$'
     or coalesce(p_phone, '') !~ '^[+0-9][0-9 -]{7,14}$' then
    return null;
  end if;
  normalized_phone := regexp_replace(p_phone, '[^0-9]', '', 'g');
  if char_length(normalized_phone) not between 8 and 15 then return null; end if;
  select encode(sha256(convert_to(s.secret || ':' || normalized_phone, 'UTF8')), 'hex')
    into phone_digest from public.order_lookup_secret s where s.singleton;
  allowed := public.order_lookup_allowed(phone_digest);
  if not allowed then return null; end if;

  select jsonb_build_object(
    'code', o.oid,
    'placed_at', o.created_at,
    'items', o.items,
    'total', o.total,
    'pin', o.pin,
    'status', o.status,
    'cancelled_at', o.cancelled_at,
    'cancel_reason', o.cancel_reason,
    'events', coalesce((
      select jsonb_agg(jsonb_build_object('status', e.status, 'note', e.note, 'created_at', e.created_at) order by e.created_at)
      from public.order_events e where e.order_id = o.id
    ), '[]'::jsonb)
  ) into result
  from public.orders o
  where upper(o.oid) = upper(p_code)
    and (
      (auth.uid() is not null and o.user_id = auth.uid())
      or (o.user_id is null and regexp_replace(o.phone, '[^0-9]', '', 'g') = normalized_phone)
    );
  return result;
end;
$$;
revoke all on function public.track_order(text, text) from public;
grant execute on function public.track_order(text, text) to anon, authenticated;

create or replace function public.cancel_order(p_code text, p_phone text, p_reason text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare target public.orders%rowtype; normalized_phone text; phone_digest text; allowed boolean;
begin
  if coalesce(p_code, '') !~ '^NV[A-F0-9]{10}$'
     or coalesce(p_phone, '') !~ '^[+0-9][0-9 -]{7,14}$'
     or (p_reason is not null and (char_length(p_reason) > 200 or p_reason not in ('ordered by mistake','found a better price','delivery too slow','other'))) then
    return null;
  end if;
  normalized_phone := regexp_replace(p_phone, '[^0-9]', '', 'g');
  if char_length(normalized_phone) not between 8 and 15 then return null; end if;
  select encode(sha256(convert_to(s.secret || ':' || normalized_phone, 'UTF8')), 'hex')
    into phone_digest from public.order_lookup_secret s where s.singleton;
  allowed := public.order_lookup_allowed(phone_digest);
  if not allowed then return null; end if;

  select * into target from public.orders o
  where upper(o.oid) = upper(p_code)
    and (
      (auth.uid() is not null and o.user_id = auth.uid())
      or (o.user_id is null and regexp_replace(o.phone, '[^0-9]', '', 'g') = normalized_phone)
    )
  for update;
  if not found then return null; end if;
  if target.status = 'cancelled' then
    return jsonb_build_object('status', target.status, 'cancelled_at', target.cancelled_at, 'cancel_reason', target.cancel_reason);
  end if;
  if target.status not in ('new','confirmed') then
    return jsonb_build_object('status', target.status, 'not_cancellable', true);
  end if;
  update public.orders
  set status = 'cancelled', cancelled_at = clock_timestamp(),
      cancel_reason = coalesce(nullif(trim(p_reason), ''), 'Not provided')
  where id = target.id
  returning * into target;
  return jsonb_build_object('status', target.status, 'cancelled_at', target.cancelled_at, 'cancel_reason', target.cancel_reason);
end;
$$;
revoke all on function public.cancel_order(text, text, text) from public;
grant execute on function public.cancel_order(text, text, text) to anon, authenticated;

-- Admin writes now use this RPC; customer/guest table UPDATE remains revoked.
create or replace function public.admin_update_order_status(p_order_id uuid, p_status text)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'Not authorized'; end if;
  if p_status not in ('new','confirmed','shipped','delivered','cancelled') then raise exception 'Invalid order status'; end if;
  update public.orders
  set status = p_status,
      cancelled_at = case when p_status = 'cancelled' then coalesce(cancelled_at, clock_timestamp()) else cancelled_at end,
      cancel_reason = case when p_status = 'cancelled' then coalesce(nullif(cancel_reason, ''), 'Cancelled by staff') else cancel_reason end
  where id = p_order_id and status <> 'cancelled';
  return found;
end;
$$;
revoke all on function public.admin_update_order_status(uuid, text) from public;
grant execute on function public.admin_update_order_status(uuid, text) to authenticated;

revoke insert, update, delete on public.orders from public, anon, authenticated;
-- 06. END order_tracking.sql


-- 07. BEGIN offline_booking_payments.sql
-- Apply after schema.sql, customer_accounts.sql, and security_hardening.sql.
-- Existing bookings remain unchanged and are marked as not requiring the new online fee.

alter table public.bookings
  add column if not exists booking_fee_paise integer not null default 0,
  add column if not exists payment_status text not null default 'not_required',
  add column if not exists razorpay_order_id text,
  add column if not exists razorpay_payment_id text,
  add column if not exists payment_timestamp timestamptz;

do $$
begin
  if not exists (select 1 from pg_constraint where conname='bookings_booking_fee_paise_check') then
    alter table public.bookings add constraint bookings_booking_fee_paise_check
      check (booking_fee_paise >= 0);
  end if;
  if not exists (select 1 from pg_constraint where conname='bookings_payment_status_check') then
    alter table public.bookings add constraint bookings_payment_status_check
      check (payment_status in ('not_required','pending','paid','payment_conflict','refunded'));
  end if;
end $$;

create unique index if not exists bookings_razorpay_order_id_uidx
  on public.bookings(razorpay_order_id) where razorpay_order_id is not null;
create unique index if not exists bookings_razorpay_payment_id_uidx
  on public.bookings(razorpay_payment_id) where razorpay_payment_id is not null;

create table if not exists public.offline_booking_payments (
  id uuid primary key default gen_random_uuid(),
  request_key uuid not null unique,
  reference text not null unique,
  user_id uuid references auth.users(id) on delete set null,
  dept text not null,
  appt_date date not null,
  appt_time time not null,
  name text not null check (char_length(name) between 2 and 100),
  age integer not null check (age between 0 and 120),
  phone text not null check (phone ~ '^[+0-9][0-9 -]{7,14}$'),
  note text not null default '' check (char_length(note) <= 500),
  booking_fee_paise integer not null default 9900 check (booking_fee_paise = 9900),
  payment_status text not null default 'reserved'
    check (payment_status in ('reserved','order_created','paid','payment_conflict','expired')),
  razorpay_order_id text unique,
  razorpay_payment_id text unique,
  payment_timestamp timestamptz,
  expires_at timestamptz not null default now() + interval '15 minutes',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table if not exists public.offline_booking_payment_reconciliations (
  id uuid primary key default gen_random_uuid(),
  reservation_id uuid not null references public.offline_booking_payments(id),
  razorpay_order_id text not null,
  razorpay_payment_id text not null unique,
  amount_paise integer not null check (amount_paise = 9900),
  currency text not null check (currency = 'INR'),
  status text not null default 'refund_required' check (status in ('refund_required','refunded')),
  payment_timestamp timestamptz not null default clock_timestamp(),
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp()
);
create index if not exists offline_booking_payment_reconciliations_reservation_idx
  on public.offline_booking_payment_reconciliations(reservation_id, created_at desc);
create index if not exists offline_booking_payments_slot_hold_idx
  on public.offline_booking_payments(dept, appt_date, appt_time, expires_at)
  where payment_status in ('reserved','order_created');
create index if not exists offline_booking_payments_status_idx
  on public.offline_booking_payments(payment_status, created_at desc);

alter table public.offline_booking_payments enable row level security;
revoke all on public.offline_booking_payments from public, anon, authenticated;
grant select,insert,update on public.offline_booking_payments to service_role;
alter table public.offline_booking_payment_reconciliations enable row level security;
revoke all on public.offline_booking_payment_reconciliations from public, anon, authenticated;
grant select,insert,update on public.offline_booking_payment_reconciliations to service_role;
grant select,insert,update on public.bookings to service_role;

-- Disable the old direct-write path: every new online clinic reservation must be paid.
drop policy if exists "public creates bookings" on public.bookings;
drop policy if exists "customers create bookings" on public.bookings;
drop policy if exists "public creates anonymous bookings" on public.bookings;
drop policy if exists "customers create own bookings" on public.bookings;
revoke insert on public.bookings from public, anon, authenticated;

create or replace function public.taken_slots(d date, dp text)
returns table(appt_time text) language sql security definer set search_path = '' as $$
  select b.appt_time from public.bookings b
  where b.appt_date=d and b.dept=dp and b.status<>'cancelled'
  union
  select to_char(p.appt_time,'HH24:MI') from public.offline_booking_payments p
  where p.appt_date=d and p.dept=dp
    and p.payment_status in ('reserved','order_created') and p.expires_at>now()
$$;
grant execute on function public.taken_slots(date,text) to anon, authenticated;

create or replace function public.reserve_offline_booking(
  p_request_key uuid,
  p_dept text,
  p_date date,
  p_time time,
  p_name text,
  p_age integer,
  p_phone text,
  p_note text,
  p_user_id uuid default null
) returns table(
  id uuid, reference text, expires_at timestamptz, razorpay_order_id text, reservation_status text
)
language plpgsql security definer set search_path = '' as $$
declare
  existing public.offline_booking_payments%rowtype;
  local_now timestamp;
  slot_minutes integer;
begin
  if p_request_key is null or p_dept is null or p_date is null or p_time is null
    or p_name is null or p_age is null or p_phone is null
    or char_length(trim(coalesce(p_name,''))) not between 2 and 100
    or p_age not between 0 and 120
    or p_phone !~ '^[+0-9][0-9 -]{7,14}$'
    or length(regexp_replace(p_phone,'[^0-9]','','g'))<8
    or char_length(coalesce(p_note,'')) > 500 then
    raise exception 'Invalid booking details';
  end if;
  if p_dept not in ('General Physician','Orthopaedics & Sports Injury','Spine & Back Care','Skin & Beauty Care') then
    raise exception 'Invalid department';
  end if;
  slot_minutes := extract(hour from p_time)::integer*60 + extract(minute from p_time)::integer;
  if extract(minute from p_time)::integer not in (0,30) or extract(second from p_time)<>0 then raise exception 'Invalid appointment time'; end if;
  if p_dept='Orthopaedics & Sports Injury' and (extract(dow from p_date)::integer not in (1,4) or slot_minutes<600 or slot_minutes>=720) then raise exception 'Outside consultation schedule'; end if;
  if p_dept='Spine & Back Care' and (extract(dow from p_date)::integer<>0 or slot_minutes<900 or slot_minutes>=1020) then raise exception 'Outside consultation schedule'; end if;
  if p_dept in ('General Physician','Skin & Beauty Care') and (extract(dow from p_date)::integer not between 1 and 6 or slot_minutes not in (540,570,600,630,660,690,720,750,840,870,900,930,960,990)) then raise exception 'Outside consultation schedule'; end if;
  local_now := now() at time zone 'Asia/Kolkata';
  if p_date<local_now::date or p_date>local_now::date+60
    or (p_date=local_now::date and p_time<=local_now::time) then return; end if;

  perform pg_advisory_xact_lock(hashtextextended('offline-request:'||p_request_key::text,0));
  select hold.* into existing
  from public.offline_booking_payments as hold
  where hold.request_key=p_request_key
  for update of hold;
  if found then
    if existing.dept<>p_dept or existing.appt_date<>p_date or existing.appt_time<>p_time
      or existing.name<>trim(p_name) or existing.age<>p_age or existing.phone<>trim(p_phone)
      or existing.note<>coalesce(p_note,'') or existing.user_id is distinct from p_user_id then raise exception 'Request key does not match booking'; end if;
    if existing.payment_status in ('reserved','order_created') and existing.expires_at<=now() then
      update public.offline_booking_payments as hold
      set payment_status='expired',updated_at=now()
      where hold.id=existing.id
      returning hold.* into existing;
    end if;
    return query select existing.id,existing.reference,existing.expires_at,existing.razorpay_order_id,existing.payment_status;
    return;
  end if;

  update public.offline_booking_payments as hold
    set payment_status='expired',updated_at=now()
    where hold.dept=p_dept and hold.appt_date=p_date and hold.appt_time=p_time
      and hold.payment_status in ('reserved','order_created') and hold.expires_at<=now();
  perform pg_advisory_xact_lock(hashtextextended('offline-slot:'||p_dept||'|'||p_date::text||'|'||p_time::text,0));
  if exists(select 1 from public.bookings b where b.dept=p_dept and b.appt_date=p_date and b.appt_time=to_char(p_time,'HH24:MI') and b.status<>'cancelled')
    or exists(select 1 from public.offline_booking_payments as hold where hold.dept=p_dept and hold.appt_date=p_date and hold.appt_time=p_time
      and hold.payment_status in ('reserved','order_created') and hold.expires_at>now()) then return; end if;

  insert into public.offline_booking_payments as hold(request_key,reference,user_id,dept,appt_date,appt_time,name,age,phone,note,booking_fee_paise,expires_at)
  values(p_request_key,'NV-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,12)),p_user_id,p_dept,p_date,p_time,trim(p_name),p_age,trim(p_phone),coalesce(p_note,''),9900,now()+interval '15 minutes')
  returning hold.* into existing;
  return query select existing.id,existing.reference,existing.expires_at,existing.razorpay_order_id,existing.payment_status;
exception when unique_violation then
  return;
end;
$$;

create or replace function public.attach_offline_booking_order(p_reservation_id uuid,p_order_id text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  reservation public.offline_booking_payments%rowtype;
  checked_at timestamptz;
  updated_count integer;
begin
  select * into reservation
  from public.offline_booking_payments
  where id=p_reservation_id
  for update;
  if not found or reservation.payment_status not in ('reserved','order_created')
    or (reservation.razorpay_order_id is not null and reservation.razorpay_order_id<>p_order_id) then
    return false;
  end if;
  checked_at:=clock_timestamp();
  if reservation.expires_at<=checked_at then return false; end if;

  update public.offline_booking_payments
  set razorpay_order_id=p_order_id,
      payment_status=case when payment_status='reserved' then 'order_created' else payment_status end,
      updated_at=checked_at
  where id=p_reservation_id and payment_status in ('reserved','order_created') and expires_at>clock_timestamp()
    and (razorpay_order_id is null or razorpay_order_id=p_order_id);
  get diagnostics updated_count = row_count;
  return updated_count>0;
end;
$$;

create or replace function public.confirm_offline_booking_payment(
  p_order_id text,p_payment_id text,p_amount_paise integer,p_currency text
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  payment public.offline_booking_payments%rowtype;
  reconciliation public.offline_booking_payment_reconciliations%rowtype;
  already_booked boolean;
  booking_status text;
  result_status text;
  paid_at timestamptz;
begin
  select * into payment from public.offline_booking_payments where razorpay_order_id=p_order_id for update;
  if not found then return null; end if;
  if p_amount_paise is distinct from 9900 or p_amount_paise is distinct from payment.booking_fee_paise
    or p_currency is distinct from 'INR' or p_payment_id is null then raise exception 'Payment amount mismatch'; end if;

  if payment.razorpay_payment_id=p_payment_id
    and payment.payment_status in ('paid','payment_conflict') then
    select b.status into booking_status from public.bookings b where b.razorpay_order_id=p_order_id;
    if not found then raise exception 'Booking record for payment is missing'; end if;
    if payment.payment_status='payment_conflict' then
      return jsonb_build_object('status','payment_conflict','booking_status',booking_status,'reference',payment.reference);
    end if;
    return jsonb_build_object(
      'status',case when booking_status='new' then 'paid_pending_confirmation'
        when booking_status in ('confirmed','completed') then 'confirmed' else booking_status end,
      'booking_status',booking_status,
      'reference',payment.reference,'dept',payment.dept,'date',payment.appt_date,
      'time',payment.appt_time,'payment_timestamp',payment.payment_timestamp
    );
  end if;

  select * into reconciliation
  from public.offline_booking_payment_reconciliations
  where razorpay_payment_id=p_payment_id
  for update;
  if found then
    if reconciliation.reservation_id<>payment.id
      or reconciliation.razorpay_order_id<>p_order_id
      or reconciliation.amount_paise<>p_amount_paise
      or reconciliation.currency<>p_currency then
      raise exception 'Payment ID is already recorded against another order';
    end if;
    select b.status into booking_status from public.bookings b where b.razorpay_order_id=p_order_id;
    if not found then raise exception 'Booking record for payment is missing'; end if;
    return jsonb_build_object('status',reconciliation.status,'booking_status',booking_status,'reference',payment.reference);
  end if;

  if payment.payment_status in ('paid','payment_conflict') then
    insert into public.offline_booking_payment_reconciliations(
      reservation_id,razorpay_order_id,razorpay_payment_id,amount_paise,currency,status,payment_timestamp
    ) values(payment.id,p_order_id,p_payment_id,p_amount_paise,p_currency,'refund_required',clock_timestamp())
    on conflict (razorpay_payment_id) do nothing;
    select * into reconciliation
    from public.offline_booking_payment_reconciliations
    where razorpay_payment_id=p_payment_id
    for update;
    if reconciliation.reservation_id<>payment.id
      or reconciliation.razorpay_order_id<>p_order_id
      or reconciliation.amount_paise<>p_amount_paise
      or reconciliation.currency<>p_currency then
      raise exception 'Payment ID is already recorded against another order';
    end if;
    select b.status into booking_status from public.bookings b where b.razorpay_order_id=p_order_id;
    if not found then raise exception 'Booking record for payment is missing'; end if;
    return jsonb_build_object('status',reconciliation.status,'booking_status',booking_status,'reference',payment.reference);
  end if;

  if payment.payment_status not in ('reserved','order_created') then
    result_status:='payment_conflict';
  else
    perform pg_advisory_xact_lock(hashtextextended('offline-slot:'||payment.dept||'|'||payment.appt_date::text||'|'||payment.appt_time::text,0));
    select exists(select 1 from public.bookings b where b.dept=payment.dept and b.appt_date=payment.appt_date
      and b.appt_time=to_char(payment.appt_time,'HH24:MI') and b.status<>'cancelled') into already_booked;
    if payment.expires_at<=clock_timestamp() or already_booked then result_status:='payment_conflict'; end if;
  end if;
  if result_status='payment_conflict' then
    paid_at:=clock_timestamp();
    update public.offline_booking_payments
    set payment_status='payment_conflict',razorpay_payment_id=p_payment_id,payment_timestamp=paid_at,updated_at=paid_at
    where id=payment.id;
    insert into public.bookings(ref,dept,appt_date,appt_time,name,age,phone,note,status,user_id,booking_fee_paise,payment_status,razorpay_order_id,razorpay_payment_id,payment_timestamp)
    values(payment.reference,payment.dept,payment.appt_date,to_char(payment.appt_time,'HH24:MI'),payment.name,payment.age,payment.phone,payment.note,'cancelled',payment.user_id,9900,'payment_conflict',p_order_id,p_payment_id,paid_at)
    on conflict (razorpay_order_id) where razorpay_order_id is not null do nothing;
    return jsonb_build_object('status','payment_conflict','booking_status','cancelled','reference',payment.reference);
  end if;

  paid_at:=clock_timestamp();
  begin
    insert into public.bookings(ref,dept,appt_date,appt_time,name,age,phone,note,status,user_id,booking_fee_paise,payment_status,razorpay_order_id,razorpay_payment_id,payment_timestamp)
    values(payment.reference,payment.dept,payment.appt_date,to_char(payment.appt_time,'HH24:MI'),payment.name,payment.age,payment.phone,payment.note,'new',payment.user_id,9900,'paid',p_order_id,p_payment_id,paid_at);
  exception when unique_violation then
    update public.offline_booking_payments
    set payment_status='payment_conflict',razorpay_payment_id=p_payment_id,payment_timestamp=paid_at,updated_at=paid_at
    where id=payment.id;
    insert into public.bookings(ref,dept,appt_date,appt_time,name,age,phone,note,status,user_id,booking_fee_paise,payment_status,razorpay_order_id,razorpay_payment_id,payment_timestamp)
    values(payment.reference,payment.dept,payment.appt_date,to_char(payment.appt_time,'HH24:MI'),payment.name,payment.age,payment.phone,payment.note,'cancelled',payment.user_id,9900,'payment_conflict',p_order_id,p_payment_id,paid_at)
    on conflict (razorpay_order_id) where razorpay_order_id is not null do nothing;
    return jsonb_build_object('status','payment_conflict','booking_status','cancelled','reference',payment.reference);
  end;
  update public.offline_booking_payments
  set payment_status='paid',razorpay_payment_id=p_payment_id,payment_timestamp=paid_at,updated_at=paid_at
  where id=payment.id;
  return jsonb_build_object('status','paid_pending_confirmation','booking_status','new','reference',payment.reference,
    'dept',payment.dept,'date',payment.appt_date,'time',payment.appt_time,'payment_timestamp',paid_at);
end;
$$;

revoke all on function public.reserve_offline_booking(uuid,text,date,time,text,integer,text,text,uuid) from public,anon,authenticated;
revoke all on function public.attach_offline_booking_order(uuid,text) from public,anon,authenticated;
revoke all on function public.confirm_offline_booking_payment(text,text,integer,text) from public,anon,authenticated;
grant execute on function public.reserve_offline_booking(uuid,text,date,time,text,integer,text,text,uuid) to service_role;
grant execute on function public.attach_offline_booking_order(uuid,text) to service_role;
grant execute on function public.confirm_offline_booking_payment(text,text,integer,text) to service_role;
-- 07. END offline_booking_payments.sql


-- Enforce RLS explicitly even when project defaults already enabled it.
alter table public.products enable row level security;
alter table public.doctors enable row level security;
alter table public.bookings enable row level security;
alter table public.orders enable row level security;
alter table public.admins enable row level security;
alter table public.profiles enable row level security;
alter table public.doctor_online_slots enable row level security;
alter table public.online_consultation_settings enable row level security;
alter table public.online_consultations enable row level security;
alter table public.online_consultation_events enable row level security;
alter table public.online_consultation_payments enable row level security;
alter table public.online_consultation_email_jobs enable row level security;
alter table public.online_consultation_rate_limits enable row level security;
alter table public.order_events enable row level security;
alter table public.order_lookup_secret enable row level security;
alter table public.order_lookup_attempts enable row level security;
alter table public.offline_booking_payments enable row level security;
alter table public.offline_booking_payment_reconciliations enable row level security;

-- Explicit Data API privileges for projects with automatic grants disabled.
grant select on public.products, public.doctors to anon, authenticated;
grant insert, update, delete on public.products, public.doctors to authenticated;
-- Admin booking list/status updates and customers' own-account reads; no direct public booking inserts.
grant select, update on public.bookings to authenticated;
revoke insert on public.bookings from public, anon, authenticated;
grant select on public.orders to authenticated;
grant select, insert, update on public.profiles to authenticated;
grant select on public.online_consultations to authenticated;

-- Server routes use the service-role key; never expose it to browsers.
grant all privileges on public.products, public.doctors, public.bookings, public.orders,
  public.admins, public.profiles, public.doctor_online_slots,
  public.online_consultation_settings, public.online_consultations,
  public.online_consultation_events, public.online_consultation_payments,
  public.online_consultation_email_jobs, public.online_consultation_rate_limits,
  public.order_events, public.order_lookup_secret, public.order_lookup_attempts,
  public.offline_booking_payments, public.offline_booking_payment_reconciliations to service_role;
