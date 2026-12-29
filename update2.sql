-- يتشغل بعد update.sql : المحاضرات بالترتيب
create table if not exists watched(phone text, video uuid references videos on delete cascade, primary key(phone, video));
alter table watched enable row level security;
do $do$ declare src text := pg_get_functiondef('public.api(jsonb)'::regprocedure); begin
  if position('api_v2(' in src) = 0 then execute replace(src, 'FUNCTION public.api(', 'FUNCTION public.api_v2('); end if;
end $do$;

create or replace function gate(r jsonb, ph text) returns jsonb language plpgsql security definer set search_path = public as $$
declare e jsonb; res jsonb := '[]'; stopped text[] := '{}'; q jsonb; sc int; tot int; seen boolean; has_quiz boolean; passed boolean;
begin
  for e in select value from jsonb_array_elements(r->'videos') with ordinality order by ordinality loop
    if e->>'url' is not null then
      if e->>'term' = any(stopped) then
        e := e - 'pdf' - 'quiz' - 'score' || '{"url":null,"wait":true}';
      else
        select quiz into q from videos where id = (e->>'id')::uuid;
        sc := null; tot := null;
        select score, total into sc, tot from results where phone = ph and video = (e->>'id')::uuid;
        has_quiz := coalesce(jsonb_array_length(q), 0) > 0;
        seen := sc is not null or exists(select 1 from watched where phone = ph and video = (e->>'id')::uuid);
        passed := seen and (not has_quiz or coalesce(sc * 2 >= tot, false)); -- النجاح من النص
        e := e || jsonb_build_object('watched', seen);
        if not seen then e := e - 'quiz';
        elsif has_quiz and not passed then e := e - 'score' || jsonb_build_object('failed', sc || ' من ' || tot);
        end if;
        if not passed then stopped := stopped || (e->>'term'); end if;
      end if;
    end if;
    res := res || jsonb_build_array(e);
  end loop;
  return r || jsonb_build_object('videos', res);
end $$;

create or replace function api(d jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare a text := d->>'action'; r jsonb; v jsonb; ph text := d->>'phone';
begin
  if a not in ('login','buy','quiz','watched') then return api_v2(d); end if;
  if a in ('login','buy') then
    r := api_v2(d);
  else
    r := api_v2(d || '{"action":"login"}');
  end if;
  if not (r->>'ok')::boolean then return r; end if;
  if a in ('quiz','watched') then
    select x into v from jsonb_array_elements(gate(r, ph)->'videos') x where x->>'id' = d->>'video';
    if v->>'url' is null then return '{"ok":false}'; end if;
    if a = 'watched' then
      insert into watched values (ph, (d->>'video')::uuid) on conflict do nothing;
    else
      if not (v->>'watched')::boolean then return '{"ok":false}'; end if;
      delete from results where phone = ph and video = (d->>'video')::uuid and score * 2 < total; -- إعادة لو ساقط
      r := api_v2(d);
    end if;
  end if;
  return gate(r, ph);
end $$;
revoke all on function api_v2(jsonb), gate(jsonb, text) from public, anon, authenticated;
