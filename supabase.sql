-- يتنسخ كله في Supabase > SQL Editor ويتعمل Run مرة واحدة
create extension if not exists pgcrypto with schema extensions;
create table students(phone text primary key, name text, grade text, term text, parent text, pass text, created timestamptz default now());
create table videos(id uuid primary key default gen_random_uuid(), grade text, term text, title text, url text, created timestamptz default now());
create table prices(grade text primary key, price text);
create table payments(id uuid primary key default gen_random_uuid(), phone text references students, plan text, term text, video uuid references videos on delete set null, ref text, amount numeric, status text default 'pending', created timestamptz default now(), approved timestamptz);
create table fails(who text, at timestamptz default now());
alter table students enable row level security;
alter table videos enable row level security;
alter table prices enable row level security;
alter table payments enable row level security;
alter table fails enable row level security;
insert into prices values ('رابعة ابتدائي','60,300,500'),('خامسة ابتدائي','80,400,650'),('سادسة ابتدائي','100,350,700');

create function api(d jsonb) returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  a text := d->>'action';
  admin_pass constant text := '805697'; -- باسورد المستر
  s students; v uuid; amt numeric; who text;
  deny constant jsonb := '{"ok":false}';
  allprices jsonb;
begin
  select coalesce(jsonb_object_agg(grade, price), '{}') into allprices from prices;
  if a = 'prices' then return jsonb_build_object('ok', true, 'prices', allprices); end if;

  if a = 'register' then
    if coalesce(d->>'studentPhone','') !~ '^01[0125][0-9]{8}$' or coalesce(d->>'parentPhone','') !~ '^01[0125][0-9]{8}$'
       or length(coalesce(d->>'pass','')) < 6 or coalesce(d->>'name','') = '' then return deny; end if;
    insert into students(phone,name,grade,term,parent,pass)
      values (d->>'studentPhone', left(d->>'name',100), d->>'grade', d->>'term', d->>'parentPhone', crypt(d->>'pass', gen_salt('bf')))
      on conflict do nothing;
    if not found then return '{"ok":false,"error":"exists"}'; end if;
    if coalesce(d->>'payRef','') <> '' and d->>'plan' in ('الشهر','الترم') then
      select nullif(split_part(price, ',', case d->>'plan' when 'الشهر' then 2 else 3 end),'')::numeric into amt from prices where grade = d->>'grade';
      insert into payments(phone,plan,term,ref,amount) values (d->>'studentPhone', d->>'plan', d->>'term', left(d->>'payRef',60), amt);
    end if;
    return '{"ok":true}';
  end if;

  who := case when a in ('login','buy') then d->>'phone' else 'admin' end;
  if (select count(*) from fails f where f.who = api.d->>'phone' and a in ('login','buy') and at > now() - interval '15 min') >= 8
     or (a not in ('login','buy') and (select count(*) from fails f where f.who = 'admin' and at > now() - interval '15 min') >= 8) then return deny; end if;

  if a in ('login','buy') then
    select * into s from students where phone = d->>'phone';
    if s.phone is null or s.pass <> crypt(coalesce(d->>'pass',''), s.pass) then insert into fails(who) values (coalesce(who,'')); return deny; end if;
    if a = 'buy' then
      v := nullif(d->>'video','')::uuid;
      if d->>'plan' not in ('الحصة','الشهر','الترم') or coalesce(d->>'payRef','') = '' or (d->>'plan' = 'الحصة' and v is null) then return deny; end if;
      if (select count(*) from payments where phone = s.phone and status = 'pending') >= 5 then return deny; end if;
      select nullif(split_part(price, ',', array_position(array['الحصة','الشهر','الترم'], d->>'plan')),'')::numeric into amt from prices where grade = s.grade;
      insert into payments(phone,plan,term,video,ref,amount) values (s.phone, d->>'plan', coalesce((select term from videos where id = v), d->>'term'), v, left(d->>'payRef',60), amt);
    end if;
    return jsonb_build_object('ok', true, 'student', jsonb_build_object('name', s.name, 'grade', s.grade, 'term', s.term), 'price', allprices->>s.grade,
      'videos', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'title', x.title, 'term', x.term, 'url', case when exists(
          select 1 from payments p where p.phone = s.phone and p.status = 'approved' and (
            (p.plan = 'الحصة' and p.video = x.id) or (p.plan = 'الترم' and p.term = x.term) or
            (p.plan = 'الشهر' and p.term = x.term and p.approved > now() - interval '30 days'))) then x.url end) order by x.created), '[]')
        from videos x where x.grade = s.grade),
      'pending', (select count(*) from payments where phone = s.phone and status = 'pending'));
  end if;

  if coalesce(d->>'password','') <> admin_pass then insert into fails(who) values ('admin'); return deny; end if;
  if a = 'decide' then update payments set status = case when (d->>'yes')::boolean then 'approved' else 'rejected' end, approved = now() where id = (d->>'id')::uuid; end if;
  if a = 'reset' and length(d->>'pass') >= 6 then update students set pass = crypt(d->>'pass', gen_salt('bf')) where phone = d->>'phone'; end if;
  if a = 'price' then insert into prices values (d->>'grade', d->>'price') on conflict (grade) do update set price = excluded.price; allprices := allprices || jsonb_build_object(d->>'grade', d->>'price'); end if;
  if a = 'addVideo' then insert into videos(grade,term,title,url) values (d->>'grade', d->>'term', d->>'title', d->>'url'); end if;
  if a = 'delVideo' then delete from videos where id = (d->>'id')::uuid; end if;
  return jsonb_build_object('ok', true, 'prices', allprices,
    'students', (select coalesce(jsonb_agg(jsonb_build_object('name',name,'phone',phone,'grade',grade,'term',term,'parentPhone',parent) order by created desc), '[]') from students),
    'videos', (select coalesce(jsonb_agg(to_jsonb(x) order by x.created), '[]') from videos x),
    'payments', (select coalesce(jsonb_agg(to_jsonb(p) || jsonb_build_object('name', st.name, 'grade', st.grade, 'title', x.title) order by p.created desc), '[]') from payments p join students st on st.phone = p.phone left join videos x on x.id = p.video),
    'total', (select coalesce(sum(amount),0) from payments where status = 'approved'));
end $$;