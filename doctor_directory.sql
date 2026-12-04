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
