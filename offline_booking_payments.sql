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
