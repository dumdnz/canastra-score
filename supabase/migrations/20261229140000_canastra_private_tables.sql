create extension if not exists pgcrypto with schema extensions;
create schema if not exists canastra_private;
revoke all on schema canastra_private from public, anon, authenticated;

create table if not exists canastra_private.games (
  id uuid primary key default gen_random_uuid(),
  invite_code_hash text not null unique,
  player_one_name text not null,
  player_two_name text,
  player_one_token_hash text not null,
  player_two_token_hash text,
  target_score integer not null default 3000 check (target_score = 3000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists canastra_private.rounds (
  id uuid primary key default gen_random_uuid(),
  game_id uuid not null references canastra_private.games(id) on delete cascade,
  round_number integer not null,
  player_one_score integer not null,
  player_two_score integer not null,
  note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (game_id, round_number)
);

alter table canastra_private.games enable row level security;
alter table canastra_private.rounds enable row level security;
revoke all on all tables in schema canastra_private from public, anon, authenticated;
