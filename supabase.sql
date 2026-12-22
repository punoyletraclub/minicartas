-- Mini cartas de Puño y Letra: base de datos para Supabase.
-- Cómo usarlo: en tu proyecto de Supabase, abre "SQL Editor", pega todo este archivo y pulsa "Run".
-- Se puede ejecutar varias veces: no borra datos.
--
-- Diseño de seguridad:
--   * Las tablas tienen RLS activado y NINGUNA política: nadie puede leerlas ni escribirlas directamente
--     con la clave pública (anon).
--   * Todo pasa por funciones (RPC) que comprueban las reglas en el servidor:
--       - el texto de las cartas solo sale con el código de acceso correcto Y a partir de la fecha;
--       - el código de acceso se guarda cifrado (bcrypt), nunca en claro;
--       - quien escribe una carta recibe un token para poder descolgarla, también guardado cifrado.

create extension if not exists pgcrypto with schema extensions;

create table if not exists public.boxes (
  id            text primary key,
  name          text not null check (char_length(name) between 1 and 40),
  open_date     date not null,
  tz            text not null default 'Europe/Madrid',
  occ           text not null default 'any' check (occ in ('nye','epi','xmas','any')),
  ev            text not null default '' check (char_length(ev) <= 40),
  lang          text not null default 'es' check (lang in ('es','en','fr','de','it','ru')),
  code_hash     text not null,
  fails         int  not null default 0,
  fail_window   timestamptz,
  created_at    timestamptz not null default now()
);

-- Ocasiones permitidas (se actualiza también en bases ya creadas).
alter table public.boxes drop constraint if exists boxes_occ_check;
alter table public.boxes add constraint boxes_occ_check check (occ in ('nye','epi','xmas','any'));

-- Cordeles de Nochevieja creados con la fecha antigua (31 dic): pasan al 1 de enero.
update public.boxes set open_date = open_date + 1
  where occ = 'nye' and extract(month from open_date) = 12 and extract(day from open_date) = 31;

create table if not exists public.letters (
  id          uuid primary key default gen_random_uuid(),
  box_id      text not null references public.boxes(id) on delete cascade,
  from_name   text not null check (char_length(from_name) between 1 and 40),
  body        text not null check (char_length(body) between 3 and 400),
  paper       text not null check (paper in ('crema','kraft','rayado','cuadros','rosa','noche')),
  ink         text not null check (ink in ('#1d3fd8','#1c1a16','#7a4a22','#1f6b47','#9e1f3a','#f3ecdf')),
  seal        text not null check (seal in ('#a3242a','#b9893a','#244a9a','#2f5d3a','#5a2e5c','#2a2622')),
  token_hash  text not null,
  created_at  timestamptz not null default now()
);
create index if not exists letters_box_idx on public.letters(box_id, created_at);

alter table public.boxes   enable row level security;
alter table public.letters enable row level security;
revoke all on public.boxes, public.letters from anon, authenticated;

-- Utilidad: texto aleatorio con un alfabeto sin caracteres confusos
create or replace function public._rand(n int, abc text) returns text
language sql volatile set search_path = '' as $$
  select string_agg(substr(abc, 1 + (get_byte(b, i) % char_length(abc)), 1), '')
  from (select extensions.gen_random_bytes(n) b) r, generate_series(0, n - 1) i
$$;

-- ¿Ha llegado ya el día en la zona horaria de quien creó el cordel?
create or replace function public._is_open(b public.boxes) returns boolean
language sql stable set search_path = '' as $$
  select (now() at time zone b.tz)::date >= b.open_date
$$;

-- Crear un cordel. Devuelve el id público y el código de acceso (solo esta vez).
create or replace function public.create_box(p_name text, p_open date, p_occ text, p_ev text, p_tz text, p_lang text)
returns json language plpgsql volatile security definer set search_path = '' as $$
declare v_id text; v_code text; v_today date; v_tz text := coalesce(nullif(p_tz,''),'Europe/Madrid');
begin
  begin
    v_today := (now() at time zone v_tz)::date;
  exception when others then
    v_tz := 'Europe/Madrid'; v_today := (now() at time zone v_tz)::date;
  end;
  -- Nochevieja se abre tras las campanadas: a las 00:00 del 1 de enero.
  if p_occ = 'nye' and extract(month from p_open) = 12 and extract(day from p_open) = 31 then
    p_open := p_open + 1;
  end if;
  if p_open is null or p_open <= v_today or p_open > v_today + 731 then
    raise exception 'bad_date' using errcode = 'P0001';
  end if;
  loop
    v_id := public._rand(6, 'abcdefghjkmnpqrstuvwxyz23456789');
    exit when not exists (select 1 from public.boxes where id = v_id);
  end loop;
  -- Limpieza: los cordeles (y sus cartas) se borran 90 días después de su fecha de apertura.
  delete from public.boxes where open_date < current_date - 90;
  v_code := public._rand(8, 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789');
  insert into public.boxes(id, name, open_date, tz, occ, ev, lang, code_hash)
  values (v_id, btrim(p_name), p_open, v_tz, coalesce(p_occ,'any'), btrim(coalesce(p_ev,'')), coalesce(p_lang,'es'),
          extensions.crypt(v_code, extensions.gen_salt('bf', 8)));
  return json_build_object('id', v_id, 'code', substr(v_code,1,4) || '-' || substr(v_code,5,4));
end $$;

-- Datos públicos de un cordel: nombre, fecha y las cartas cerradas (sin texto ni firma).
create or replace function public.get_box(p_id text)
returns json language sql stable security definer set search_path = '' as $$
  select json_build_object(
    'name', b.name, 'open', b.open_date, 'occ', b.occ, 'ev', b.ev, 'tz', b.tz,
    'is_open', public._is_open(b),
    'cards', coalesce((select json_agg(json_build_object('id', l.id, 'paper', l.paper, 'seal', l.seal) order by l.created_at)
                       from public.letters l where l.box_id = b.id), '[]'::json))
  from public.boxes b where b.id = p_id
$$;

-- Colgar una carta. Devuelve su id y un token para poder descolgarla.
create or replace function public.leave_letter(p_box text, p_from text, p_body text, p_paper text, p_ink text, p_seal text)
returns json language plpgsql volatile security definer set search_path = '' as $$
declare v_id uuid; v_token text;
begin
  if not exists (select 1 from public.boxes where id = p_box) then
    raise exception 'no_box' using errcode = 'P0001';
  end if;
  if (select count(*) from public.letters where box_id = p_box) >= 300 then
    raise exception 'full' using errcode = 'P0001';
  end if;
  if (select count(*) from public.letters where box_id = p_box and created_at > now() - interval '1 minute') >= 10 then
    raise exception 'slow_down' using errcode = 'P0001';
  end if;
  v_token := public._rand(24, 'abcdefghijkmnpqrstuvwxyz0123456789');
  insert into public.letters(box_id, from_name, body, paper, ink, seal, token_hash)
  values (p_box, btrim(p_from), btrim(p_body), p_paper, p_ink, p_seal, encode(extensions.digest(v_token, 'sha256'), 'hex'))
  returning id into v_id;
  return json_build_object('id', v_id, 'token', v_token);
end $$;

-- Descolgar una carta propia (con el token que se recibió al colgarla).
create or replace function public.delete_letter(p_id uuid, p_token text)
returns boolean language sql volatile security definer set search_path = '' as $$
  with d as (
    delete from public.letters
    where id = p_id and token_hash = encode(extensions.digest(coalesce(p_token,''), 'sha256'), 'hex')
    returning 1)
  select exists (select 1 from d)
$$;

-- Abrir el cordel: código correcto y fecha alcanzada. Limita a 10 intentos fallidos por hora.
create or replace function public.open_box(p_id text, p_code text)
returns json language plpgsql volatile security definer set search_path = '' as $$
declare b public.boxes; v_code text := upper(regexp_replace(coalesce(p_code,''), '[^A-Za-z0-9]', '', 'g'));
begin
  select * into b from public.boxes where id = p_id for update;
  if not found then raise exception 'no_box' using errcode = 'P0001'; end if;
  if b.fail_window is not null and b.fail_window > now() - interval '1 hour' and b.fails >= 10 then
    raise exception 'locked' using errcode = 'P0001';
  end if;
  if b.code_hash <> extensions.crypt(v_code, b.code_hash) then
    update public.boxes set
      fails = case when fail_window is null or fail_window <= now() - interval '1 hour' then 1 else fails + 1 end,
      fail_window = case when fail_window is null or fail_window <= now() - interval '1 hour' then now() else fail_window end
    where id = p_id;
    return json_build_object('error', 'bad_code');
  end if;
  update public.boxes set fails = 0, fail_window = null where id = p_id;
  if not public._is_open(b) then
    return json_build_object('error', 'not_yet');
  end if;
  return json_build_object('letters', coalesce((
    select json_agg(json_build_object('from', l.from_name, 'text', l.body, 'paper', l.paper, 'ink', l.ink, 'seal', l.seal) order by l.created_at)
    from public.letters l where l.box_id = p_id), '[]'::json));
end $$;

-- Solo estas funciones son accesibles desde la web.
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function public.create_box(text, date, text, text, text, text) to anon, authenticated;
grant execute on function public.get_box(text)                                   to anon, authenticated;
grant execute on function public.leave_letter(text, text, text, text, text, text) to anon, authenticated;
grant execute on function public.delete_letter(uuid, text)                       to anon, authenticated;
grant execute on function public.open_box(text, text)                            to anon, authenticated;
