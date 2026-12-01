begin;
alter table public.materials add column if not exists starred boolean not null default false;
grant update(starred) on public.materials to authenticated;
drop policy if exists materials_star on public.materials;
create policy materials_star on public.materials for update to authenticated
using (public.study_identity() is not null) with check (public.study_identity() is not null);
commit;
