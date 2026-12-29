-- امتحانات المستر
create table if not exists tests(id uuid primary key default gen_random_uuid(), grade text, title text, minutes int, questions jsonb, created timestamptz default now());
create table if not exists attempts(phone text, test uuid references tests on delete cascade, started timestamptz default now(), answers jsonb default '{}', done boolean default false, marks jsonb default '{}', primary key(phone, test));
alter table tests enable row level security;
alter table attempts enable row level security;

create or replace function test_result(qs jsonb, ans jsonb, marks jsonb) returns jsonb language sql as $$
  select jsonb_build_object(
    'score', coalesce(sum(case when q->>'type' = 'mcq' then case when ans->>(i-1)::text = q->'choices'->>0 then (q->>'points')::numeric else 0 end else (marks->>(i-1)::text)::numeric end), 0),
    'total', coalesce(sum((q->>'points')::numeric), 0),
    'pending', count(*) filter (where q->>'type' = 'essay' and marks->>(i-1)::text is null))
  from jsonb_array_elements(qs) with ordinality x(q, i)
$$;

create or replace function test(d jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare a text := d->>'action'; r jsonb; ph text := d->>'phone'; t tests; at attempts; left_s int;
begin
  if a like 'admin%' then
    if not (api(jsonb_build_object('action','list','password', d->>'password'))->>'ok')::boolean then return '{"ok":false}'; end if;
    if a = 'admin_add' then insert into tests(grade,title,minutes,questions) values (d->>'grade', d->>'title', greatest((d->>'minutes')::int, 1), d->'questions'); end if;
    if a = 'admin_del' then delete from tests where id = (d->>'id')::uuid; end if;
    if a = 'admin_mark' then update attempts set marks = d->'marks' where phone = ph and test = (d->>'id')::uuid; end if;
    return jsonb_build_object('ok', true,
      'tests', (select coalesce(jsonb_agg(to_jsonb(x) order by x.created desc), '[]') from tests x),
      'attempts', (select coalesce(jsonb_agg(jsonb_build_object('phone', p.phone, 'name', s.name, 'id', p.test, 'title', x.title, 'questions', x.questions, 'answers', p.answers, 'marks', p.marks, 'result', test_result(x.questions, p.answers, p.marks)) order by p.started desc), '[]')
        from attempts p join students s on s.phone = p.phone join tests x on x.id = p.test where p.done or now() > p.started + make_interval(mins => x.minutes)));
  end if;
  r := api(jsonb_build_object('action','login','phone', ph, 'pass', d->>'pass'));
  if not (r->>'ok')::boolean then return r; end if;
  if a <> 'list' then
    select * into t from tests where id = (d->>'id')::uuid and grade = r->'student'->>'grade';
    if t.id is null then return '{"ok":false}'; end if;
    if a = 'start' then insert into attempts(phone, test) values (ph, t.id) on conflict do nothing; end if;
    select * into at from attempts where phone = ph and test = t.id;
    if at.phone is null then return '{"ok":false}'; end if;
    left_s := t.minutes * 60 - extract(epoch from now() - at.started)::int;
    -- الإجابات بتتقبل في الوقت بس (مع 30 ثانية سماح)
    if a in ('save','submit') and not at.done and left_s > -30 and length((d->'answers')::text) < 30000 then
      update attempts set answers = d->'answers', done = (a = 'submit') where phone = ph and test = t.id;
    end if;
    if a = 'start' and not at.done and left_s > 0 then
      return jsonb_build_object('ok', true, 'left', left_s, 'title', t.title, 'answers', at.answers, 'questions',
        (select jsonb_agg(jsonb_build_object('type', q->>'type', 'q', q->>'q', 'points', q->'points', 'choices',
           (select jsonb_agg(c order by random()) from jsonb_array_elements_text(q->'choices') c)) order by i)
         from jsonb_array_elements(t.questions) with ordinality x(q, i)));
    end if;
  end if;
  return jsonb_build_object('ok', true, 'tests', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'title', x.title, 'minutes', x.minutes,
      'over', coalesce(p.done or now() > p.started + make_interval(mins => x.minutes), false),
      'result', case when p.done or now() > p.started + make_interval(mins => x.minutes) then test_result(x.questions, p.answers, p.marks) end) order by x.created desc), '[]')
    from tests x left join attempts p on p.test = x.id and p.phone = ph where x.grade = r->'student'->>'grade'));
end $$;