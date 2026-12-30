-- পুরোটা একসাথে SQL Editor-এ Run করুন (কিছু বদলাতে হবে না)
create table if not exists public.sheets(id bigint generated always as identity primary key,
 class text not null, kind text not null, title text not null, path text,
 created_at timestamptz default now());
alter table public.sheets add column if not exists url text;
alter table public.sheets add column if not exists subject text;
alter table public.sheets add column if not exists chapter text;
alter table public.sheets alter column path drop not null;
create table if not exists public.profiles(id uuid primary key references auth.users on delete cascade,
 email text, is_admin boolean not null default false, approved boolean not null default false,
 created_at timestamptz default now());

create or replace function public.new_teacher() returns trigger
language plpgsql security definer set search_path=public as $$
declare first boolean;
begin
 perform pg_advisory_xact_lock(1);
 first := not exists(select 1 from profiles where is_admin);
 insert into profiles(id,email,is_admin,approved) values(new.id,new.email,first,first);
 return new;
end $$;
drop trigger if exists on_teacher on auth.users;
create trigger on_teacher after insert on auth.users for each row execute function public.new_teacher();
-- আগে থেকে ইউজার থাকলে সবচেয়ে পুরোনো জন অ্যাডমিন
insert into public.profiles(id,email,is_admin,approved)
 select id,email,true,true from auth.users
 where not exists(select 1 from public.profiles where is_admin)
 order by created_at limit 1 on conflict(id) do update set is_admin=true,approved=true;
insert into public.profiles(id,email) select id,email from auth.users on conflict(id) do nothing;

create or replace function public.is_teacher() returns boolean language sql security definer set search_path=public as
$$ select exists(select 1 from profiles where id=auth.uid() and approved) $$;
create or replace function public.is_admin() returns boolean language sql security definer set search_path=public as
$$ select exists(select 1 from profiles where id=auth.uid() and is_admin) $$;

alter table public.sheets enable row level security;
alter table public.profiles enable row level security;
drop policy if exists "read" on public.sheets;
drop policy if exists "teacher" on public.sheets;
create policy "read" on public.sheets for select using (true);
create policy "teacher" on public.sheets for all to authenticated using (public.is_teacher()) with check (public.is_teacher());
drop policy if exists "see" on public.profiles;
drop policy if exists "approve" on public.profiles;
create policy "see" on public.profiles for select to authenticated using (id=auth.uid() or public.is_admin());
create policy "approve" on public.profiles for update to authenticated
 using (public.is_admin() and not is_admin) with check (public.is_admin() and not is_admin);

insert into storage.buckets(id,name,public) values('sheets','sheets',true) on conflict(id) do nothing;
drop policy if exists "teacher files" on storage.objects;
create policy "teacher files" on storage.objects for all to authenticated
 using (bucket_id='sheets' and public.is_teacher()) with check (bucket_id='sheets' and public.is_teacher());

-- একাধিক অ্যাডমিন
drop policy if exists "see admins" on public.profiles;
create policy "see admins" on public.profiles for select to authenticated using (is_admin and public.is_teacher());

create or replace function public.make_admin(target uuid) returns void
language plpgsql security definer set search_path=public as $$
begin
 perform pg_advisory_xact_lock(1);
 if not public.is_admin() then raise exception 'শুধু অ্যাডমিন পারবেন'; end if;
 update profiles set is_admin=true where id=target and approved;
end $$;

create or replace function public.leave_admin() returns void
language plpgsql security definer set search_path=public as $$
begin
 perform pg_advisory_xact_lock(1);
 if not public.is_admin() then raise exception 'আপনি অ্যাডমিন নন'; end if;
 if (select count(*) from profiles where is_admin) < 2 then
  raise exception 'আগে আরেকজনকে অ্যাডমিন বানান';
 end if;
 update profiles set is_admin=false where id=auth.uid();
end $$;

-- শিক্ষার্থী গণনা (প্রতি ব্রাউজারে একটি এলোমেলো আইডি)
create table if not exists public.visitors(id uuid primary key, last_seen timestamptz not null default now());
alter table public.visitors enable row level security;
create or replace function public.touch_student(vid uuid) returns void language sql security definer set search_path=public as
$$ insert into visitors(id) values(vid) on conflict(id) do update set last_seen=now() $$;
create or replace function public.student_stats() returns json language sql security definer set search_path=public as
$$ select case when public.is_teacher() then
 (select json_build_object('total',count(*),'active',count(*) filter (where last_seen>now()-interval '5 minutes')) from visitors) end $$;

alter table public.sheets add column if not exists by_name text;
alter table public.sheets add column if not exists due date;
update storage.buckets set file_size_limit=20971520, allowed_mime_types=array['application/pdf'] where id='sheets';

-- টেবিল ব্যবহারের অনুমতি (না থাকলে "permission denied" আসে)
grant usage on schema public to anon, authenticated;
grant select on public.sheets to anon, authenticated;
grant insert, update, delete on public.sheets to authenticated;
grant select, update on public.profiles to authenticated;
