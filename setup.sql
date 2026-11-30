-- Run once in a new Supabase project. Manage the roster in the SQL editor.
begin;
create schema if not exists study_private;
revoke all on schema study_private from public;
create table study_private.roster (
  github_id text primary key, display_name text not null, is_admin boolean not null default false
);
create function public.study_identity() returns text language sql stable security definer
set search_path = '' as $$
  select r.github_id from auth.identities i join study_private.roster r
  on r.github_id = i.provider_id where i.user_id = auth.uid() and i.provider = 'github' limit 1
$$;
create function public.study_admin() returns boolean language sql stable security definer set search_path = '' as $$
  select exists(select 1 from study_private.roster where github_id=public.study_identity() and is_admin)
$$;
create view public.members as select auth.uid() as user_id, public.study_admin() as is_admin
where public.study_identity() is not null;
revoke all on public.members from public, anon, authenticated;
grant select on public.members to authenticated;
create table public.progress(
  owner uuid not null default auth.uid(), id integer not null check(id between 1 and 40),
  primary key(owner,id)
);
create table public.materials(
  id uuid primary key, owner uuid not null, author text not null, created_at timestamptz not null,
  title text not null check(length(trim(title)) between 1 and 160),
  url text, file_name text, file_path text,
  check ((nullif(url,'') is not null and url ~* '^https?://' and file_path is null)
      or (nullif(url,'') is null and file_name is not null and file_path=owner::text||'/'||id::text and file_path is not null))
);
create table public.assignments(
  id uuid primary key, owner uuid not null, author text not null, created_at timestamptz not null,
  title text not null check(length(trim(title)) between 1 and 160), body text not null check(length(trim(body))>0), due_at timestamptz not null
);
create table public.submissions(
  id uuid primary key, owner uuid not null, author text not null, created_at timestamptz not null,
  assignment_id uuid not null references public.assignments, body text, late boolean not null,
  url text, file_name text, file_path text,
  check ((nullif(url,'') is not null and url ~* '^https?://' and file_path is null)
      or (nullif(url,'') is null and file_name is not null and file_path=owner::text||'/'||id::text and file_path is not null))
);
create table public.comments(
  id uuid primary key, owner uuid not null, author text not null, created_at timestamptz not null,
  submission_id uuid not null references public.submissions, body text not null check(length(trim(body))>0)
);
create function study_private.stamp() returns trigger language plpgsql security definer set search_path='' as $$
begin
  new.owner := auth.uid();
  select display_name into strict new.author from study_private.roster where github_id=public.study_identity();
  new.created_at := clock_timestamp();
  if tg_table_name='submissions' then
    select new.created_at > due_at into strict new.late from public.assignments where id=new.assignment_id;
  end if;
  return new;
end $$;
do $$
declare t text;
begin
  foreach t in array array['progress','materials','assignments','submissions','comments'] loop
    execute format('alter table public.%I enable row level security',t);
    execute format('revoke all on public.%I from public, anon, authenticated',t);
    execute format('grant select,insert on public.%I to authenticated',t);
    if t <> 'progress' then
      execute format('create trigger stamp before insert on public.%I for each row execute function study_private.stamp()',t);
    end if;
  end loop;
end $$;
grant select on public.materials,public.progress,public.assignments,public.submissions,public.comments to anon;
grant update,delete on public.progress to authenticated;
create policy progress_read on public.progress for select to authenticated using(owner=auth.uid() and public.study_identity() is not null);
create policy progress_insert on public.progress for insert to authenticated with check(owner=auth.uid() and public.study_identity() is not null);
create policy progress_update on public.progress for update to authenticated using(owner=auth.uid() and public.study_identity() is not null) with check(owner=auth.uid() and public.study_identity() is not null);
create policy progress_delete on public.progress for delete to authenticated using(owner=auth.uid() and public.study_identity() is not null);
create function public.study_team_progress() returns table(display_name text, completed bigint)
language sql stable security definer set search_path='' as $$
  select r.display_name,(select count(*) from public.progress p where p.owner=i.user_id)
  from study_private.roster r left join auth.identities i on i.provider='github' and i.provider_id=r.github_id
  where public.study_identity() is not null order by r.display_name,r.github_id
$$;
revoke all on function public.study_team_progress() from public,anon;
grant execute on function public.study_team_progress() to authenticated;
create policy materials_read on public.materials for select using(true);
create policy materials_write on public.materials for insert to authenticated with check(public.study_identity() is not null);
create policy assignments_read on public.assignments for select to authenticated using(public.study_identity() is not null);
create policy assignments_write on public.assignments for insert to authenticated with check(public.study_admin());
create policy submissions_read on public.submissions for select to authenticated using(
  public.study_identity() is not null and (owner=auth.uid() or public.study_admin() or
  exists(select 1 from public.assignments a where a.id=assignment_id and a.due_at<=now()))
);
create policy submissions_write on public.submissions for insert to authenticated with check(public.study_identity() is not null);
create policy comments_read on public.comments for select to authenticated using(exists(select 1 from public.submissions s where s.id=submission_id));
create policy comments_write on public.comments for insert to authenticated with check(exists(select 1 from public.submissions s where s.id=submission_id));
insert into storage.buckets(id,name,public,file_size_limit) values
('materials','materials',false,10485760),('submissions','submissions',false,10485760);
create policy study_upload on storage.objects for insert to authenticated with check(
  bucket_id in ('materials','submissions') and public.study_identity() is not null
  and (storage.foldername(name))[1]=auth.uid()::text
);
create policy study_download on storage.objects for select using(
  (bucket_id='materials' and exists(select 1 from public.materials m where m.file_path=name))
  or (bucket_id='submissions' and exists(select 1 from public.submissions s where s.file_path=name))
);
commit;
