-- Run مرة واحدة في SQL Editor (بعد supabase.sql). البيانات القديمة بتفضل
alter table videos add column if not exists pdf text, add column if not exists quiz jsonb;
create table if not exists settings(key text primary key, value text);
create table if not exists results(phone text, video uuid references videos on delete cascade, score int, total int, at timestamptz default now(), primary key(phone, video));
alter table settings enable row level security;
alter table results enable row level security;
do $do$ begin
  if to_regprocedure('public.api_core(jsonb)') is null then
    execute replace(replace(pg_get_functiondef('public.api(jsonb)'::regprocedure), 'api.d', 'd'), 'FUNCTION public.api(', 'FUNCTION public.api_core(');
  end if;
end $do$;
revoke all on function api_core(jsonb) from public, anon, authenticated;

create or replace function api(d jsonb) returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  a text := d->>'action';
  new_pass constant text := '4uunbd79xsp5ah'; -- باسورد المستر
  r jsonb; vids jsonb; x jsonb; q jsonb; n int := 0; i int := 0; ph text := d->>'phone';
  cfg jsonb;
begin
  if a in ('prices','register') then
    r := api_core(d);
    return r || jsonb_build_object('settings', (select coalesce(jsonb_object_agg(key, value), '{}') from settings));
  end if;

  if a in ('login','buy','quiz') then
    r := api_core(case when a = 'quiz' then d || '{"action":"login"}' else d end);
    if not (r->>'ok')::boolean then return r; end if;
    if a = 'quiz' then
      -- لازم الحصة تكون مفتوحة للطالب
      if not exists(select 1 from jsonb_array_elements(r->'videos') e where e->>'id' = d->>'video' and e->>'url' is not null) then return '{"ok":false}'; end if;
      select quiz into q from videos where id = (d->>'video')::uuid;
      for x in select * from jsonb_array_elements(coalesce(q, '[]')) loop
        if d->'answers'->>i = x->>1 then n := n + 1; end if;
        i := i + 1;
      end loop;
      if i > 0 then insert into results values (ph, (d->>'video')::uuid, n, i) on conflict do nothing; end if;
    end if;
    select coalesce(jsonb_agg(case when e->>'url' is null then e else e || jsonb_build_object(
        'pdf', v.pdf,
        'score', (select score || ' من ' || total from results where phone = ph and video = v.id),
        'quiz', (select jsonb_agg(jsonb_build_object('q', z->>0, 'choices', (select jsonb_agg(c order by random()) from jsonb_array_elements_text(z - 0) c)) order by k)
                 from jsonb_array_elements(v.quiz) with ordinality t(z, k))) end order by o), '[]')
      into vids from jsonb_array_elements(r->'videos') with ordinality y(e, o) join videos v on v.id = (e->>'id')::uuid;
    return r || jsonb_build_object('videos', vids, 'until',
      (select to_char(max(approved) + interval '30 days', 'YYYY-MM-DD') from payments where phone = ph and plan = 'الشهر' and status = 'approved' and approved > now() - interval '30 days'));
  end if;

  if (select count(*) from fails where who = 'admin' and at > now() - interval '15 min') >= 8 then return '{"ok":false}'; end if;
  if coalesce(d->>'password','') <> new_pass then insert into fails(who) values ('admin'); return '{"ok":false}'; end if;
  if a = 'saveVideo' then
    if coalesce(d->>'id','') = '' then
      insert into videos(grade,term,title,url,pdf,quiz) values (d->>'grade', d->>'term', d->>'title', d->>'url', d->>'pdf', d->'quiz');
    else
      update videos set grade = d->>'grade', term = d->>'term', title = d->>'title', url = d->>'url', pdf = d->>'pdf', quiz = d->'quiz' where id = (d->>'id')::uuid;
    end if;
  end if;
  if a = 'setting' then insert into settings values (d->>'key', d->>'value') on conflict (key) do update set value = excluded.value; end if;
  r := api_core(d || jsonb_build_object('password', '805697', 'action', case when a in ('saveVideo','setting') then 'list' else a end));
  cfg := (select coalesce(jsonb_object_agg(key, value), '{}') from settings);
  return r || jsonb_build_object('settings', cfg, 'results',
    (select coalesce(jsonb_agg(jsonb_build_object('name', s.name, 'title', v.title, 'score', t.score || ' من ' || t.total) order by t.at desc), '[]')
     from results t join students s on s.phone = t.phone join videos v on v.id = t.video));
end $$;