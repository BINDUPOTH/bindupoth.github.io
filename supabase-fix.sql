-- বিদ্যমান Bindupoth প্রজেক্টের ফিক্স: নোট লোড না হলে
-- ("permission denied for table sheets") এই ফাইলটি Supabase
-- Dashboard > SQL Editor-এ পুরোটা পেস্ট করে Run করুন।
-- GitHub-এ ফাইল আপলোড করলেই ডাটাবেসের অনুমতি ঠিক হবে না —
-- এই SQL একবার Run করতেই হবে। Idempotent: বারবার Run নিরাপদ।

-- ============================================================
-- Bindupoth Supabase setup / fix (idempotent: বারবার Run করা নিরাপদ)
-- পুরোটা একসাথে Supabase Dashboard > SQL Editor-এ Run করুন।
-- এটি "permission denied for table sheets" ঠিক করে: টেবিলের GRANT
-- এবং Row Level Security পলিসি দুটোই ঠিকভাবে বসায়।
-- নোট সবার জন্য প্রকাশ্য (ড্রাফট/গোপন কলাম নেই), তাই পড়া সবার জন্য খোলা;
-- লেখা/সম্পাদনা/মোছা শুধু অনুমোদিত শিক্ষকের, নিজের আপলোডে সীমাবদ্ধ
-- (অ্যাডমিন সব পারবেন)।
-- ============================================================

create table if not exists public.sheets (
  id bigint generated always as identity primary key,
  class text not null,
  kind text not null,
  title text not null,
  path text,
  created_at timestamptz default now()
);
alter table public.sheets add column if not exists url text;
alter table public.sheets add column if not exists subject text;
alter table public.sheets add column if not exists chapter text;
alter table public.sheets add column if not exists by_name text;
alter table public.sheets add column if not exists due date;
alter table public.sheets add column if not exists owner_id uuid
  references auth.users on delete set null default auth.uid();
alter table public.sheets alter column owner_id set default auth.uid();
alter table public.sheets alter column path drop not null;

create table if not exists public.profiles (
  id uuid primary key references auth.users on delete cascade,
  email text,
  is_admin boolean not null default false,
  approved boolean not null default false,
  created_at timestamptz default now()
);

create table if not exists public.visitors (
  id uuid primary key,
  last_seen timestamptz not null default now()
);

-- ---------- ফাংশন ----------
create or replace function public.new_teacher() returns trigger
language plpgsql security definer set search_path = public as $$
declare first boolean;
begin
  perform pg_advisory_xact_lock(1);
  first := not exists (select 1 from public.profiles where is_admin);
  insert into public.profiles (id, email, is_admin, approved)
  values (new.id, new.email, first, first)
  on conflict (id) do nothing;
  return new;
end $$;
drop trigger if exists on_teacher on auth.users;
create trigger on_teacher after insert on auth.users
  for each row execute function public.new_teacher();

-- আগে থেকে ইউজার থাকলে সবচেয়ে পুরোনো জন অ্যাডমিন (কোনো অ্যাডমিন না থাকলে)
insert into public.profiles (id, email, is_admin, approved)
  select id, email, true, true from auth.users
  where not exists (select 1 from public.profiles where is_admin)
  order by created_at limit 1
  on conflict (id) do update set is_admin = true, approved = true;
insert into public.profiles (id, email)
  select id, email from auth.users on conflict (id) do nothing;

create or replace function public.is_teacher() returns boolean
language sql security definer set search_path = public as
$$ select exists (select 1 from public.profiles where id = auth.uid() and approved) $$;
create or replace function public.is_admin() returns boolean
language sql security definer set search_path = public as
$$ select exists (select 1 from public.profiles where id = auth.uid() and is_admin) $$;

create or replace function public.make_admin(target uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform pg_advisory_xact_lock(1);
  if not public.is_admin() then raise exception 'শুধু অ্যাডমিন পারবেন'; end if;
  update public.profiles set is_admin = true where id = target and approved;
  if not found then raise exception 'অনুমোদিত শিক্ষক পাওয়া যায়নি'; end if;
end $$;

create or replace function public.leave_admin() returns void
language plpgsql security definer set search_path = public as $$
begin
  perform pg_advisory_xact_lock(1);
  if not public.is_admin() then raise exception 'আপনি অ্যাডমিন নন'; end if;
  if (select count(*) from public.profiles where is_admin) < 2 then
    raise exception 'আগে আরেকজনকে অ্যাডমিন বানান';
  end if;
  update public.profiles set is_admin = false where id = auth.uid();
end $$;

-- শিক্ষার্থী গণনা (প্রতি ব্রাউজারে একটি এলোমেলো আইডি)
create or replace function public.touch_student(vid uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if vid is null then return; end if;
  insert into public.visitors (id) values (vid)
  on conflict (id) do update set last_seen = now();
end $$;
create or replace function public.student_stats() returns json
language sql security definer set search_path = public as
$$ select case when public.is_teacher() then
     (select json_build_object(
        'total', count(*),
        'active', count(*) filter (where last_seen > now() - interval '5 minutes'))
      from public.visitors)
   end $$;

-- ---------- যাচাই (নতুন সারির জন্য; পুরোনো ডেটা আটকাবে না) ----------
do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'sheets_class_check') then
    alter table public.sheets add constraint sheets_class_check
      check (class in ('class-6','class-7','class-8','class-9','class-10',
                       'ssc','inter-1','inter-2','hsc','notice')) not valid;
  end if;
  if not exists (select 1 from pg_constraint where conname = 'sheets_kind_check') then
    alter table public.sheets add constraint sheets_kind_check
      check (kind in ('notes','supplement','homework')) not valid;
  end if;
  if not exists (select 1 from pg_constraint where conname = 'sheets_title_check') then
    alter table public.sheets add constraint sheets_title_check
      check (length(btrim(title)) between 1 and 300) not valid;
  end if;
  if not exists (select 1 from pg_constraint where conname = 'sheets_url_check') then
    alter table public.sheets add constraint sheets_url_check
      check (url is null or url like 'https://%') not valid;
  end if;
  if not exists (select 1 from pg_constraint where conname = 'sheets_file_or_link_check') then
    alter table public.sheets add constraint sheets_file_or_link_check
      check (path is not null or url is not null) not valid;
  end if;
end $$;

create index if not exists sheets_class_kind_created_idx
  on public.sheets (class, kind, created_at desc);
create index if not exists sheets_created_idx
  on public.sheets (created_at desc);

-- ---------- Row Level Security ----------
alter table public.sheets enable row level security;
alter table public.profiles enable row level security;
alter table public.visitors enable row level security;

drop policy if exists "read" on public.sheets;
drop policy if exists "teacher" on public.sheets;
drop policy if exists "sheets_public_read" on public.sheets;
drop policy if exists "sheets_teacher_insert" on public.sheets;
drop policy if exists "sheets_teacher_update" on public.sheets;
drop policy if exists "sheets_teacher_delete" on public.sheets;
-- প্রকাশিত নোট সবাই পড়তে পারবে (গোপন/ড্রাফট কলাম নেই)
create policy "sheets_public_read" on public.sheets
  for select to anon, authenticated using (true);
-- অনুমোদিত শিক্ষক নিজের নামে যোগ করতে পারবেন
create policy "sheets_teacher_insert" on public.sheets
  for insert to authenticated
  with check (public.is_teacher() and owner_id = auth.uid());
-- সম্পাদনা/মোছা: নিজের আপলোড অথবা অ্যাডমিন
-- (পুরোনো সারিতে owner_id খালি থাকলে শুধু অ্যাডমিন পারবেন)
create policy "sheets_teacher_update" on public.sheets
  for update to authenticated
  using (public.is_teacher() and (owner_id = auth.uid() or public.is_admin()))
  with check (public.is_teacher() and (owner_id = auth.uid() or public.is_admin()));
create policy "sheets_teacher_delete" on public.sheets
  for delete to authenticated
  using (public.is_teacher() and (owner_id = auth.uid() or public.is_admin()));

drop policy if exists "see" on public.profiles;
drop policy if exists "approve" on public.profiles;
drop policy if exists "see admins" on public.profiles;
drop policy if exists "profiles_see_own_or_admin" on public.profiles;
drop policy if exists "profiles_see_admins" on public.profiles;
drop policy if exists "profiles_admin_approve" on public.profiles;
create policy "profiles_see_own_or_admin" on public.profiles
  for select to authenticated using (id = auth.uid() or public.is_admin());
create policy "profiles_see_admins" on public.profiles
  for select to authenticated using (is_admin and public.is_teacher());
create policy "profiles_admin_approve" on public.profiles
  for update to authenticated
  using (public.is_admin() and not is_admin)
  with check (public.is_admin() and not is_admin);

-- visitors টেবিলে সরাসরি কারো অধিকার নেই; শুধু উপরের ফাংশন দিয়ে কাজ হবে

-- ---------- Storage (PDF) ----------
insert into storage.buckets (id, name, public)
values ('sheets', 'sheets', true)
on conflict (id) do update set public = true;
update storage.buckets
set file_size_limit = 20971520,
    allowed_mime_types = array['application/pdf']
where id = 'sheets';

drop policy if exists "teacher files" on storage.objects;
drop policy if exists "sheets_files_read" on storage.objects;
drop policy if exists "sheets_files_insert" on storage.objects;
drop policy if exists "sheets_files_update" on storage.objects;
drop policy if exists "sheets_files_delete" on storage.objects;
create policy "sheets_files_read" on storage.objects
  for select to anon, authenticated using (bucket_id = 'sheets');
create policy "sheets_files_insert" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'sheets' and public.is_teacher());
-- ফাইল বদলানো/মোছা: আপলোডকারী নিজে অথবা অ্যাডমিন
-- (Supabase সংস্করণভেদে মালিক কলামের নাম owner_id বা owner)
do $$
declare owner_expr text;
begin
  if exists (select 1 from information_schema.columns
             where table_schema = 'storage' and table_name = 'objects'
               and column_name = 'owner_id') then
    owner_expr := 'owner_id = auth.uid()::text';
  elsif exists (select 1 from information_schema.columns
                where table_schema = 'storage' and table_name = 'objects'
                  and column_name = 'owner') then
    owner_expr := 'owner = auth.uid()';
  else
    owner_expr := 'false';
  end if;
  execute format(
    'create policy "sheets_files_update" on storage.objects
       for update to authenticated
       using (bucket_id = ''sheets'' and public.is_teacher()
              and (%s or public.is_admin()))
       with check (bucket_id = ''sheets'' and public.is_teacher()
              and (%s or public.is_admin()))', owner_expr, owner_expr);
  execute format(
    'create policy "sheets_files_delete" on storage.objects
       for delete to authenticated
       using (bucket_id = ''sheets'' and public.is_teacher()
              and (%s or public.is_admin()))', owner_expr);
end $$;

-- ---------- টেবিল/ফাংশনের অনুমতি (GRANT) ----------
-- এই অংশটাই না থাকলে "permission denied for table sheets" আসে,
-- RLS পলিসি থাকলেও।
grant usage on schema public to anon, authenticated;

revoke all on public.sheets from anon, authenticated;
grant select on public.sheets to anon, authenticated;
grant insert, update, delete on public.sheets to authenticated;

revoke all on public.profiles from anon, authenticated;
grant select on public.profiles to authenticated;
-- অ্যাডমিন শুধু approved কলাম বদলাতে পারবেন (ইমেইল/is_admin নয়)
grant update (approved) on public.profiles to authenticated;

revoke all on public.visitors from anon, authenticated;

revoke all on function public.new_teacher() from public, anon, authenticated;
revoke all on function public.is_teacher() from public;
revoke all on function public.is_admin() from public;
grant execute on function public.is_teacher() to anon, authenticated;
grant execute on function public.is_admin() to anon, authenticated;
revoke all on function public.make_admin(uuid) from public, anon;
revoke all on function public.leave_admin() from public, anon;
grant execute on function public.make_admin(uuid) to authenticated;
grant execute on function public.leave_admin() to authenticated;
revoke all on function public.touch_student(uuid) from public;
grant execute on function public.touch_student(uuid) to anon, authenticated;
revoke all on function public.student_stats() from public, anon;
grant execute on function public.student_stats() to authenticated;
