
-- Daily Dinosaur Fossil Quiz: Supabase schema
-- Run this entire file in Supabase SQL Editor.

create extension if not exists pgcrypto;

create table if not exists public.admin_users (
  user_id uuid primary key references auth.users(id) on delete cascade
);

create table if not exists public.challenges (
  id uuid primary key default gen_random_uuid(),
  challenge_date date not null unique,
  created_at timestamptz not null default now()
);

create table if not exists public.challenge_questions (
  id uuid primary key default gen_random_uuid(),
  challenge_id uuid not null references public.challenges(id) on delete cascade,
  sort_order int not null check (sort_order between 1 and 7),
  dinosaur text not null,
  clue text not null default '',
  formation text not null,
  region text not null,
  target_lat double precision not null check (target_lat between -90 and 90),
  target_lng double precision not null check (target_lng between -180 and 180),
  unique (challenge_id, sort_order)
);

create table if not exists public.attempts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  challenge_date date not null,
  player_name text not null,
  score int not null,
  details jsonb not null,
  submitted_at timestamptz not null default now(),
  unique (user_id, challenge_date)
);

alter table public.admin_users enable row level security;
alter table public.challenges enable row level security;
alter table public.challenge_questions enable row level security;
alter table public.attempts enable row level security;

-- No direct table access is granted to players. All reads/writes go through RPCs.
revoke all on public.admin_users, public.challenges, public.challenge_questions, public.attempts from anon, authenticated;
grant usage on schema public to anon, authenticated;

create or replace function public.is_quiz_admin()
returns boolean
language sql stable security definer
set search_path = public
as $$
  select exists (select 1 from public.admin_users where user_id = auth.uid());
$$;

create or replace function public.get_daily_quiz()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  today_utc date := (now() at time zone 'UTC')::date;
  v_challenge_id uuid;
  already_played boolean;
  previous_score int;
  question_list jsonb;
begin
  if auth.uid() is null then raise exception 'Please sign in first.'; end if;

  select c.id into v_challenge_id
  from public.challenges c
  where c.challenge_date = today_utc;

  if v_challenge_id is null then
    return jsonb_build_object('challenge_date', today_utc, 'available', false,
      'message', 'Today''s dinosaur challenge has not been published yet.');
  end if;

  select exists (
    select 1 from public.attempts a
    where a.user_id = auth.uid() and a.challenge_date = today_utc
  ), (select a.score from public.attempts a
      where a.user_id = auth.uid() and a.challenge_date = today_utc)
  into already_played, previous_score;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', q.id, 'sort_order', q.sort_order, 'dinosaur', q.dinosaur, 'clue', q.clue
  ) order by q.sort_order), '[]'::jsonb)
  into question_list
  from public.challenge_questions q
  where q.challenge_id = v_challenge_id;

  return jsonb_build_object(
    'challenge_date', today_utc,
    'available', true,
    'already_played', already_played,
    'previous_score', previous_score,
    'questions', question_list
  );
end;
$$;

create or replace function public.submit_daily_attempt(p_guesses jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  today_utc date := (now() at time zone 'UTC')::date;
  v_challenge_id uuid;
  q record;
  guess jsonb;
  guess_count int;
  distance_km double precision;
  points int;
  award text;
  total_score int := 0;
  result_rows jsonb := '[]'::jsonb;
  display_name text;
begin
  if auth.uid() is null then raise exception 'Please sign in first.'; end if;
  if jsonb_typeof(p_guesses) <> 'array' or jsonb_array_length(p_guesses) <> 7 then
    raise exception 'A complete set of seven guesses is required.';
  end if;

  select id into v_challenge_id from public.challenges where challenge_date = today_utc;
  if v_challenge_id is null then raise exception 'Today''s challenge is not available.'; end if;

  select coalesce(nullif(trim(raw_user_meta_data->>'display_name'), ''),
                  split_part(email, '@', 1), 'Player')
  into display_name from auth.users where id = auth.uid();

  for q in
    select * from public.challenge_questions
    where challenge_questions.challenge_id = v_challenge_id
    order by sort_order
  loop
    select g.value into guess
    from jsonb_array_elements(p_guesses) as g(value)
    where g.value->>'question_id' = q.id::text
    limit 1;

    if guess is null then raise exception 'One or more guesses are missing.'; end if;
    if not (guess ? 'lat' and guess ? 'lng') then raise exception 'A map guess is incomplete.'; end if;
    if (guess->>'lat')::double precision not between -90 and 90
       or (guess->>'lng')::double precision not between -180 and 180 then
      raise exception 'A map guess is outside valid map coordinates.';
    end if;

    -- Haversine distance, calculated on the server.
    distance_km := 6371.0088 * 2 * asin(sqrt(
      power(sin(radians(((guess->>'lat')::double precision - q.target_lat) / 2)), 2)
      + cos(radians(q.target_lat)) * cos(radians((guess->>'lat')::double precision))
      * power(sin(radians(((guess->>'lng')::double precision - q.target_lng) / 2)), 2)
    ));

    if distance_km <= 10 then points := 500; award := 'DINOTASTIC';
    elsif distance_km <= 150 then points := 450; award := 'MESOZOIC MAYHEM';
    elsif distance_km <= 750 then points := 375; award := 'CRETACEOUSCOOL';
    elsif distance_km <= 1500 then points := 250; award := 'TRIASSIC TIMID';
    elsif distance_km <= 2000 then points := 100; award := 'UNDINO';
    else points := 0; award := '???';
    end if;

    total_score := total_score + points;
    result_rows := result_rows || jsonb_build_array(jsonb_build_object(
      'question_id', q.id, 'dinosaur', q.dinosaur, 'formation', q.formation,
      'region', q.region, 'target_lat', q.target_lat, 'target_lng', q.target_lng,
      'distance_km', round(distance_km::numeric, 1), 'points', points, 'award', award
    ));
  end loop;

  insert into public.attempts(user_id, challenge_date, player_name, score, details)
  values (auth.uid(), today_utc, display_name, total_score, result_rows);

  return jsonb_build_object('score', total_score, 'max_score', 3500, 'results', result_rows);
exception
  when unique_violation then
    raise exception 'You have already played today. A new challenge starts at 00:00 UTC.';
end;
$$;

create or replace function public.get_daily_leaderboard()
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(jsonb_agg(row_data order by score desc, submitted_at asc), '[]'::jsonb)
  from (
    select jsonb_build_object(
      'rank', row_number() over (order by a.score desc, a.submitted_at asc),
      'player_name', a.player_name, 'score', a.score, 'submitted_at', a.submitted_at
    ) as row_data, a.score, a.submitted_at
    from public.attempts a
    where a.challenge_date = (now() at time zone 'UTC')::date
    order by a.score desc, a.submitted_at asc
    limit 50
  ) ranked;
$$;

create or replace function public.save_daily_challenge(p_date date, p_questions jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_challenge_id uuid;
  item jsonb;
  idx int := 0;
begin
  if auth.uid() is null or not public.is_quiz_admin() then
    raise exception 'Operator access required.';
  end if;
  if p_date < (now() at time zone 'UTC')::date then
    raise exception 'You cannot create or edit a challenge for a past UTC date.';
  end if;
  if jsonb_typeof(p_questions) <> 'array' or jsonb_array_length(p_questions) <> 7 then
    raise exception 'Exactly seven dinosaur questions are required.';
  end if;

  if exists (select 1 from public.attempts where challenge_date = p_date) then
    raise exception 'This challenge already has submitted attempts and can no longer be edited.';
  end if;

  insert into public.challenges(challenge_date) values (p_date)
  on conflict (challenge_date) do update set challenge_date = excluded.challenge_date
  returning id into v_challenge_id;

  delete from public.challenge_questions where challenge_questions.challenge_id = v_challenge_id;

  for item in select value from jsonb_array_elements(p_questions)
  loop
    idx := idx + 1;
    if coalesce(trim(item->>'dinosaur'), '') = ''
       or coalesce(trim(item->>'formation'), '') = ''
       or coalesce(trim(item->>'region'), '') = ''
       or item->>'lat' is null or item->>'lng' is null then
      raise exception 'Every question needs a dinosaur, formation, region and coordinates.';
    end if;

    insert into public.challenge_questions(
      challenge_id, sort_order, dinosaur, clue, formation, region, target_lat, target_lng
    ) values (
      v_challenge_id, idx, trim(item->>'dinosaur'), coalesce(item->>'clue', ''),
      trim(item->>'formation'), trim(item->>'region'),
      (item->>'lat')::double precision, (item->>'lng')::double precision
    );
  end loop;

  return jsonb_build_object('saved', true, 'challenge_date', p_date);
end;
$$;

create or replace function public.get_admin_challenges()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null or not public.is_quiz_admin() then
    raise exception 'Operator access required.';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'challenge_date', c.challenge_date,
      'questions', (
        select coalesce(jsonb_agg(jsonb_build_object(
          'dinosaur', q.dinosaur, 'clue', q.clue, 'formation', q.formation,
          'region', q.region, 'lat', q.target_lat, 'lng', q.target_lng
        ) order by q.sort_order), '[]'::jsonb)
        from public.challenge_questions q where q.challenge_id = c.id
      )
    ) order by c.challenge_date desc)
    from public.challenges c
    where c.challenge_date >= (now() at time zone 'UTC')::date
  ), '[]'::jsonb);
end;
$$;

-- Lock down RPC execution explicitly. The leaderboard is intentionally readable
-- without login; all other functions require an authenticated player/operator.
revoke all on function public.get_daily_quiz() from public, anon;
revoke all on function public.submit_daily_attempt(jsonb) from public, anon;
revoke all on function public.get_daily_leaderboard() from public;
revoke all on function public.save_daily_challenge(date, jsonb) from public, anon;
revoke all on function public.get_admin_challenges() from public, anon;
grant execute on function public.get_daily_quiz() to authenticated;
grant execute on function public.submit_daily_attempt(jsonb) to authenticated;
grant execute on function public.get_daily_leaderboard() to anon, authenticated;
grant execute on function public.save_daily_challenge(date, jsonb) to authenticated;
grant execute on function public.get_admin_challenges() to authenticated;
