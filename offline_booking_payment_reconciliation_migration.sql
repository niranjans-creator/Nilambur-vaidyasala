-- Apply once to an existing test database after the original offline booking
-- payment migration. Does not alter appointment confirmation or the ₹99 fee.
begin;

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
alter table public.offline_booking_payment_reconciliations enable row level security;
revoke all on public.offline_booking_payment_reconciliations from public, anon, authenticated;
grant select,insert,update on public.offline_booking_payment_reconciliations to service_role;

-- Preserve legacy duplicate IDs before removing the single-value conflict field.
insert into public.offline_booking_payment_reconciliations(
  reservation_id,razorpay_order_id,razorpay_payment_id,amount_paise,currency,status,payment_timestamp,created_at,updated_at
)
select p.id,p.razorpay_order_id,p.conflict_payment_id,9900,'INR','refund_required',
  coalesce(p.updated_at,clock_timestamp()),coalesce(p.updated_at,clock_timestamp()),coalesce(p.updated_at,clock_timestamp())
from public.offline_booking_payments p
where p.conflict_payment_id is not null
  and p.conflict_payment_id is distinct from p.razorpay_payment_id
on conflict (razorpay_payment_id) do nothing;

do $$
begin
  if exists (
    select 1
    from public.offline_booking_payments p
    join public.offline_booking_payment_reconciliations r
      on r.razorpay_payment_id=p.conflict_payment_id
    where p.conflict_payment_id is not null
      and p.conflict_payment_id is distinct from p.razorpay_payment_id
      and (r.reservation_id<>p.id or r.razorpay_order_id is distinct from p.razorpay_order_id)
  ) then
    raise exception 'A legacy duplicate payment ID is associated with another reservation';
  end if;
end $$;

-- The old handler changed these canonical rows to refund_required. Restore their
-- original paid state only when the canonical booking was not a slot conflict.
update public.offline_booking_payments p
set payment_status=case
  when exists (
    select 1 from public.bookings b
    where b.razorpay_order_id=p.razorpay_order_id
      and b.razorpay_payment_id=p.razorpay_payment_id
      and b.status in ('new','confirmed','completed')
  ) then 'paid'
  else 'payment_conflict'
end,
updated_at=clock_timestamp()
where p.payment_status='refund_required';

update public.bookings b
set payment_status='paid'
from public.offline_booking_payments p
where p.razorpay_order_id=b.razorpay_order_id
  and p.razorpay_payment_id=b.razorpay_payment_id
  and p.payment_status='paid'
  and b.payment_status='payment_conflict';

alter table public.offline_booking_payments
  drop constraint if exists offline_booking_payments_payment_status_check;
alter table public.offline_booking_payments
  add constraint offline_booking_payments_payment_status_check
  check (payment_status in ('reserved','order_created','paid','payment_conflict','expired'));
alter table public.offline_booking_payments drop column if exists conflict_payment_id;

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

commit;
