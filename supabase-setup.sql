-- TEACHER@EMAIL.COM বদলে শিক্ষকের ইমেইল দিন (৩ জায়গায়)
create table sheets(id bigint generated always as identity primary key,
 class text not null, kind text not null, title text not null, path text not null,
 created_at timestamptz default now());
alter table sheets enable row level security;
create policy "read" on sheets for select using (true);
create policy "teacher" on sheets for all to authenticated
 using (auth.jwt()->>'email'='TEACHER@EMAIL.COM')
 with check (auth.jwt()->>'email'='TEACHER@EMAIL.COM');
insert into storage.buckets(id,name,public) values('sheets','sheets',true);
create policy "teacher files" on storage.objects for all to authenticated
 using (bucket_id='sheets' and auth.jwt()->>'email'='TEACHER@EMAIL.COM')
 with check (bucket_id='sheets' and auth.jwt()->>'email'='TEACHER@EMAIL.COM');
