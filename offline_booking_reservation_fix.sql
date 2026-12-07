-- Apply once to an existing test database after the offline booking payment
-- reconciliation migration. Replaces only the reservation RPC implementation.
begin;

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

commit;
