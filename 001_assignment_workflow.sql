-- Apply once to the existing study database after setup.sql, discussions.sql and deletion.sql.
begin;

alter table study_private.roster add column can_publish boolean not null default false;

create function public.study_can_publish() returns boolean
language sql stable security definer set search_path='' as $$
  select exists (
    select 1 from study_private.roster r
    where r.github_id=public.study_identity() and (r.is_admin or r.can_publish)
  )
$$;

create or replace view public.members as
select auth.uid() as user_id, public.study_admin() as is_admin,
       public.study_can_publish() as can_publish
where public.study_identity() is not null;

create function public.study_assignment_roster()
returns table(github_id text, user_id uuid, display_name text, is_admin boolean, can_publish boolean)
language sql stable security definer set search_path='' as $$
  select r.github_id, i.user_id, r.display_name, r.is_admin, r.is_admin or r.can_publish
  from study_private.roster r
  left join auth.identities i on i.provider='github' and i.provider_id=r.github_id
  where public.study_admin()
  order by r.display_name, r.github_id
$$;

create function public.study_set_publisher(p_github_id text, p_enabled boolean)
returns void language plpgsql security definer set search_path='' as $$
begin
  if not public.study_admin() then raise exception '只有小组管理员可以设置发布权限'; end if;
  update study_private.roster r set can_publish=p_enabled
  where r.github_id=p_github_id and not r.is_admin;
  if not found then raise exception '找不到可修改的成员'; end if;
end
$$;

drop policy assignments_write on public.assignments;
create policy assignments_write on public.assignments for insert to authenticated
with check(public.study_can_publish());

alter table public.assignments add column review_at timestamptz;
alter table public.assignments add column archived_at timestamptz;
update public.assignments set review_at=due_at;
alter table public.assignments alter column review_at set not null;

create function study_private.assignment_defaults() returns trigger
language plpgsql set search_path='' as $$
begin
  new.review_at := new.due_at;
  new.archived_at := null;
  return new;
end
$$;
create trigger assignment_defaults before insert on public.assignments
for each row execute function study_private.assignment_defaults();

create function public.study_edit_assignment(p_id uuid, p_title text, p_body text, p_due timestamptz)
returns void language plpgsql security definer set search_path='' as $$
declare task public.assignments;
begin
  select * into task from public.assignments a where a.id=p_id for update;
  if not found then raise exception '找不到该作业'; end if;
  if not (public.study_admin() or (public.study_can_publish() and task.owner=auth.uid())) then
    raise exception '你没有编辑该作业的权限';
  end if;
  if task.archived_at is not null then raise exception '请先恢复归档作业'; end if;
  update public.assignments
    set title=btrim(p_title), body=btrim(p_body), due_at=p_due,
        review_at=case when task.review_at<=clock_timestamp() then task.review_at else p_due end
    where id=p_id;
end
$$;

create function public.study_archive_assignment(p_id uuid, p_archived boolean)
returns void language plpgsql security definer set search_path='' as $$
begin
  update public.assignments a
    set archived_at=case when p_archived then coalesce(a.archived_at,clock_timestamp()) else null end
    where a.id=p_id and (
      public.study_admin() or (public.study_can_publish() and a.owner=auth.uid())
    );
  if not found then raise exception '找不到该作业，或你没有归档权限'; end if;
end
$$;

drop policy submissions_read on public.submissions;
create policy submissions_read on public.submissions for select to authenticated using(
  public.study_identity() is not null and (
    owner=auth.uid() or public.study_admin() or exists (
      select 1 from public.assignments a where a.id=assignment_id and a.review_at<=now()
    )
  )
);

create function study_private.submission_status() returns trigger
language plpgsql security definer set search_path='' as $$
declare task public.assignments;
begin
  -- Serialize receipt against a concurrent deadline change or archive.
  select * into strict task from public.assignments a where a.id=new.assignment_id for share;
  if task.archived_at is not null then raise exception '作业已归档，无法提交新版本'; end if;
  new.late := new.created_at>task.due_at;
  return new;
end
$$;
create trigger zz_submission_status before insert on public.submissions
for each row execute function study_private.submission_status();

alter table public.progress drop constraint progress_id_check;
alter table public.progress add constraint progress_id_check check(id>0);

create function public.study_team_progress(p_active_ids integer[])
returns table(display_name text, completed bigint)
language sql stable security definer set search_path='' as $$
  select r.display_name,
    (select count(*) from public.progress p where p.owner=i.user_id and p.id=any(p_active_ids))
  from study_private.roster r
  left join auth.identities i on i.provider='github' and i.provider_id=r.github_id
  where public.study_identity() is not null order by r.display_name,r.github_id
$$;

create table study_private.pending_uploads (
  bucket text not null check(bucket in ('materials','submissions')),
  item uuid not null,
  owner uuid not null,
  started_at timestamptz not null default clock_timestamp(),
  primary key(bucket,item)
);

create function study_private.lock_upload(p_bucket text,p_item uuid) returns void
language sql set search_path='' as $$
  select pg_advisory_xact_lock(hashtextextended(p_bucket||'/'||p_item::text,0))
$$;

create function public.study_begin_upload(p_bucket text,p_item uuid)
returns boolean language plpgsql security definer set search_path='' as $$
declare linked boolean;
begin
  if public.study_identity() is null or p_bucket is null or p_bucket not in ('materials','submissions') then
    raise exception '没有上传权限';
  end if;
  perform study_private.lock_upload(p_bucket,p_item);
  execute format('select exists(select 1 from public.%I where id=$1 and owner=$2)',p_bucket)
    into linked using p_item,auth.uid();
  if linked then return true; end if;
  if exists (select 1 from public.file_cleanup f
             where f.bucket=p_bucket and f.path=auth.uid()::text||'/'||p_item::text) then
    raise exception '此上传已取消，请重新选择文件';
  end if;
  insert into study_private.pending_uploads(bucket,item,owner)
    values (p_bucket,p_item,auth.uid())
  on conflict(bucket,item) do update set started_at=clock_timestamp()
    where study_private.pending_uploads.owner=auth.uid();
  if not found then raise exception '没有使用该上传记录的权限'; end if;
  return exists (select 1 from storage.objects o
                 where o.bucket_id=p_bucket and o.name=auth.uid()::text||'/'||p_item::text);
end
$$;

create function study_private.queue_abandoned_upload(p_bucket text,p_item uuid,p_owner uuid)
returns void language plpgsql set search_path='' as $$
begin
  insert into public.file_cleanup(bucket,path)
    values(p_bucket,p_owner::text||'/'||p_item::text)
    on conflict do nothing;
  delete from study_private.pending_uploads
    where bucket=p_bucket and item=p_item and owner=p_owner;
end
$$;

create function public.study_cancel_upload(p_bucket text,p_item uuid)
returns void language plpgsql security definer set search_path='' as $$
begin
  if public.study_identity() is null then raise exception '没有上传权限'; end if;
  perform study_private.lock_upload(p_bucket,p_item);
  if exists (select 1 from study_private.pending_uploads p
             where p.bucket=p_bucket and p.item=p_item and p.owner=auth.uid()) then
    perform study_private.queue_abandoned_upload(p_bucket,p_item,auth.uid());
  end if;
end
$$;

create function public.study_reap_uploads()
returns void language plpgsql security definer set search_path='' as $$
declare pending study_private.pending_uploads;
begin
  if public.study_identity() is null then return; end if;
  for pending in
    select p.* from study_private.pending_uploads p
    where p.started_at<clock_timestamp()-interval '1 day'
    order by p.bucket,p.item limit 30
  loop
    perform study_private.lock_upload(pending.bucket,pending.item);
    if exists (select 1 from study_private.pending_uploads p
               where p.bucket=pending.bucket and p.item=pending.item
                 and p.started_at<clock_timestamp()-interval '1 day') then
      perform study_private.queue_abandoned_upload(pending.bucket,pending.item,pending.owner);
    end if;
  end loop;
end
$$;

create function study_private.link_study_upload() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if new.file_path is null then return new; end if;
  perform study_private.lock_upload(tg_table_name,new.id);
  if not exists (select 1 from storage.objects o where o.bucket_id=tg_table_name and o.name=new.file_path)
     or exists (select 1 from public.file_cleanup f where f.bucket=tg_table_name and f.path=new.file_path) then
    raise exception '附件尚未上传或已取消';
  end if;
  delete from study_private.pending_uploads
    where bucket=tg_table_name and item=new.id and owner=new.owner;
  return new;
end
$$;
create trigger link_material_upload after insert on public.materials
for each row execute function study_private.link_study_upload();
create trigger link_submission_upload after insert on public.submissions
for each row execute function study_private.link_study_upload();

revoke all on function public.study_can_publish(), public.study_assignment_roster(),
  public.study_set_publisher(text,boolean), public.study_edit_assignment(uuid,text,text,timestamptz),
  public.study_archive_assignment(uuid,boolean), public.study_team_progress(integer[]),
  public.study_begin_upload(text,uuid), public.study_cancel_upload(text,uuid),
  public.study_reap_uploads() from public,anon;
grant execute on function public.study_can_publish(), public.study_assignment_roster(),
  public.study_set_publisher(text,boolean), public.study_edit_assignment(uuid,text,text,timestamptz),
  public.study_archive_assignment(uuid,boolean), public.study_team_progress(integer[]),
  public.study_begin_upload(text,uuid), public.study_cancel_upload(text,uuid),
  public.study_reap_uploads() to authenticated;

commit;
