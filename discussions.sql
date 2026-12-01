begin;
create table public.meetings(
 id uuid primary key, day date not null unique, title text not null default '',
 owner uuid not null, author text not null, created_at timestamptz not null
);
create table public.reports(
 id uuid primary key, meeting_id uuid not null references public.meetings,
 owner uuid not null, author text not null, created_at timestamptz not null,
 body text not null check(length(trim(body)) between 1 and 30000), unique(meeting_id,owner)
);
create table public.report_comments(
 id uuid primary key, report_id uuid not null references public.reports,
 owner uuid not null, author text not null, created_at timestamptz not null,
 body text not null check(length(trim(body)) between 1 and 30000)
);
alter table public.meetings enable row level security;
alter table public.reports enable row level security;
alter table public.report_comments enable row level security;
do $$
declare t text;
begin
 foreach t in array array['meetings','reports','report_comments'] loop
  execute format('revoke all on public.%I from public, anon, authenticated',t);
  execute format('grant select on public.%I to anon, authenticated',t);
  execute format('grant insert on public.%I to authenticated',t);
  execute format('create policy members_read on public.%I for select to authenticated using(public.study_identity() is not null)',t);
  execute format('create policy members_write on public.%I for insert to authenticated with check(public.study_identity() is not null and owner=auth.uid())',t);
  execute format('create trigger stamp before insert on public.%I for each row execute function study_private.stamp()',t);
 end loop;
end $$;
grant update(body) on public.reports to authenticated;
create policy own_report on public.reports for update to authenticated using(owner=auth.uid() and public.study_identity() is not null) with check(owner=auth.uid() and public.study_identity() is not null);
update storage.buckets set file_size_limit=52428800 where id in ('materials','submissions');
commit;
