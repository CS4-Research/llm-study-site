begin;
alter table public.reports alter column body drop not null,
 add column file_name text, add column file_path text unique,
 add constraint report_content check (
  (file_name is null and file_path is null and body is not null) or
  (length(trim(file_name))>0 and file_name is not null and file_path is not null
   and split_part(file_path,'/',1)=owner::text and file_path ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}$'));
grant update(file_name,file_path) on public.reports to authenticated;
insert into storage.buckets(id,name,public,file_size_limit) values('reports','reports',false,52428800);
create policy report_file_insert on storage.objects for insert to authenticated with check(
 bucket_id='reports' and public.study_identity() is not null and (storage.foldername(name))[1]=auth.uid()::text);
create policy report_file_read on storage.objects for select to authenticated using(
 bucket_id='reports' and public.study_identity() is not null and
 (exists(select 1 from public.reports r where r.file_path=name) or (storage.foldername(name))[1]=auth.uid()::text));
create policy unlinked_report_file_delete on storage.objects for delete to authenticated using(
 bucket_id='reports' and public.study_identity() is not null and (storage.foldername(name))[1]=auth.uid()::text
 and not exists(select 1 from public.reports r where r.file_path=name));
create function study_private.cleanup_report_file() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if old.file_path is not null and (tg_op='DELETE' or new.file_path is distinct from old.file_path) then
  insert into public.file_cleanup values('reports',old.file_path) on conflict do nothing;
 end if;
 return null;
end $$;
create trigger cleanup_report_file after update of file_path or delete on public.reports for each row execute function study_private.cleanup_report_file();
create function public.study_discussion_members() returns table(display_name text)
language sql stable security definer set search_path='' as $$
 select r.display_name from study_private.roster r where public.study_identity() is not null order by r.display_name
$$;
revoke all on function public.study_discussion_members() from public,anon;
grant execute on function public.study_discussion_members() to authenticated;
commit;
