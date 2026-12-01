begin;
create table public.file_cleanup(bucket text not null, path text not null, primary key(bucket,path));
alter table public.file_cleanup enable row level security;
revoke all on public.file_cleanup from public, anon, authenticated;
grant select on public.file_cleanup to authenticated;
create policy cleanup_members on public.file_cleanup for select to authenticated using(public.study_identity() is not null);
create policy cleanup_storage_read on storage.objects for select to authenticated using(exists(select 1 from public.file_cleanup q where q.bucket=bucket_id and q.path=name));
create policy cleanup_storage_delete on storage.objects for delete to authenticated using(exists(select 1 from public.file_cleanup q where q.bucket=bucket_id and q.path=name));
create function public.finish_file_cleanup(b text,p text) returns void language sql security definer set search_path='' as $$
 delete from public.file_cleanup q where q.bucket=b and q.path=p and public.study_identity() is not null
 and not exists(select 1 from storage.objects o where o.bucket_id=b and o.name=p)
$$;
create function public.delete_study_item(kind text,item uuid,expected_children integer) returns void
language plpgsql security definer set search_path='' as $$
declare author_id uuid; n integer:=0;
begin
 if public.study_identity() is null or kind not in ('meetings','reports','report_comments','materials','assignments','submissions','comments') then raise exception '没有删除权限'; end if;
 lock table public.meetings,public.reports,public.report_comments,public.materials,public.assignments,public.submissions,public.comments in share row exclusive mode;
 execute format('select owner from public.%I where id=$1',kind) into author_id using item;
 if author_id is null then return; end if;
 if author_id<>auth.uid() and not public.study_admin() then raise exception '没有删除权限'; end if;
 if kind='meetings' then
  select count(*) into n from public.reports where meeting_id=item;
  n:=n+(select count(*) from public.report_comments c join public.reports r on c.report_id=r.id where r.meeting_id=item);
 elsif kind='reports' then select count(*) into n from public.report_comments where report_id=item;
 elsif kind='assignments' then
  select count(*) into n from public.submissions where assignment_id=item;
  n:=n+(select count(*) from public.comments c join public.submissions s on c.submission_id=s.id where s.assignment_id=item);
 elsif kind='submissions' then select count(*) into n from public.comments where submission_id=item;
 end if;
 if expected_children is distinct from n then raise exception '内容已更新，请刷新后重新确认'; end if;
 if kind in ('meetings','assignments') and n>0 and not public.study_admin() then raise exception '已有成员内容，请联系负责人删除'; end if;
 if kind='materials' then insert into public.file_cleanup select 'materials',file_path from public.materials where id=item and file_path is not null on conflict do nothing;
 elsif kind in ('assignments','submissions') then
  insert into public.file_cleanup select 'submissions',file_path from public.submissions where file_path is not null and ((kind='assignments' and assignment_id=item) or (kind='submissions' and id=item)) on conflict do nothing;
 end if;
 if kind='meetings' then
  delete from public.report_comments where report_id in(select id from public.reports where meeting_id=item);
  delete from public.reports where meeting_id=item;
 elsif kind='reports' then delete from public.report_comments where report_id=item;
 elsif kind='assignments' then
  delete from public.comments where submission_id in(select id from public.submissions where assignment_id=item);
  delete from public.submissions where assignment_id=item;
 elsif kind='submissions' then delete from public.comments where submission_id=item;
 end if;
 execute format('delete from public.%I where id=$1',kind) using item;
end $$;
revoke all on function public.delete_study_item(text,uuid,integer),public.finish_file_cleanup(text,text) from public, anon;
grant execute on function public.delete_study_item(text,uuid,integer),public.finish_file_cleanup(text,text) to authenticated;
commit;
