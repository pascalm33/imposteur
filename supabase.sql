-- Jeu de l'imposteur : à coller dans Supabase > SQL Editor > Run
create table public.rooms (
  code text primary key,
  host uuid not null,
  status text not null default 'lobby',   -- lobby, clues, vote, guess, end
  category text, word text, impostor uuid, winner text, message text,
  round int not null default 0,
  created_at timestamptz not null default now()
);
create table public.players (
  room text references public.rooms(code) on delete cascade,
  uid uuid, name text not null,
  alive boolean not null default true,
  vote uuid,
  joined_at timestamptz not null default now(),
  primary key (room, uid)
);
create table public.words (id serial primary key, category text, word text);

-- Aucun accès direct : tout passe par les fonctions ci-dessous
alter table public.rooms enable row level security;
alter table public.players enable row level security;
alter table public.words enable row level security;
revoke all on public.rooms, public.players, public.words from anon, authenticated;

insert into public.words (category, word) values
('Animal','Pingouin'),('Animal','Girafe'),('Animal','Dauphin'),('Animal','Hérisson'),
('Animal','Requin'),('Animal','Chameau'),('Nourriture','Pizza'),('Nourriture','Huître'),
('Nourriture','Crêpe'),('Nourriture','Fromage'),('Nourriture','Croissant'),('Nourriture','Sushi'),
('Lieu','Plage'),('Lieu','Aéroport'),('Lieu','Bibliothèque'),('Lieu','Camping'),
('Lieu','Hôpital'),('Lieu','Cinéma'),('Objet','Parapluie'),('Objet','Brosse à dents'),
('Objet','Aspirateur'),('Objet','Réveil'),('Objet','Valise'),('Objet','Échelle'),
('Métier','Pompier'),('Métier','Boulanger'),('Métier','Dentiste'),('Métier','Pilote'),
('Métier','Jardinier'),('Sport','Surf'),('Sport','Pétanque'),('Sport','Escalade'),
('Sport','Tennis'),('Sport','Ski'),('Transport','Vélo'),('Transport','Sous-marin'),
('Transport','Montgolfière'),('Fête','Noël'),('Fête','Mariage'),('Fête','Anniversaire');

create function public.create_room(p_name text) returns text
language plpgsql security definer set search_path = '' as $$
declare c text; chars text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
begin
  if auth.uid() is null then raise exception 'Non connecté'; end if;
  if length(trim(p_name)) not between 1 and 20 then raise exception 'Pseudo : 1 à 20 caractères'; end if;
  delete from public.rooms where created_at < now() - interval '1 day';
  loop
    select string_agg(substr(chars, 1 + floor(random()*length(chars))::int, 1), '')
      into c from generate_series(1,5);
    exit when not exists (select 1 from public.rooms where code = c);
  end loop;
  insert into public.rooms (code, host) values (c, auth.uid());
  insert into public.players (room, uid, name) values (c, auth.uid(), trim(p_name));
  return c;
end $$;

create function public.join_room(p_code text, p_name text) returns void
language plpgsql security definer set search_path = '' as $$
declare r public.rooms;
begin
  if auth.uid() is null then raise exception 'Non connecté'; end if;
  if length(trim(p_name)) not between 1 and 20 then raise exception 'Pseudo : 1 à 20 caractères'; end if;
  select * into r from public.rooms where code = p_code for update;
  if not found then raise exception 'Partie introuvable'; end if;
  if exists (select 1 from public.players where room = p_code and uid = auth.uid()) then return; end if;
  if r.status not in ('lobby','end') then raise exception 'Partie en cours, attends la suivante'; end if;
  if (select count(*) from public.players where room = p_code) >= 20 then raise exception 'Partie complète'; end if;
  insert into public.players (room, uid, name) values (p_code, auth.uid(), trim(p_name));
end $$;

create function public.start_game(p_code text) returns void
language plpgsql security definer set search_path = '' as $$
declare r public.rooms; w public.words; imp uuid;
begin
  select * into r from public.rooms where code = p_code for update;
  if r.host is distinct from auth.uid() then raise exception 'Réservé à l''hôte'; end if;
  if r.status not in ('lobby','end') then return; end if;
  if (select count(*) from public.players where room = p_code) < 3 then raise exception 'Il faut au moins 3 joueurs'; end if;
  select * into w from public.words where word is distinct from r.word order by random() limit 1;
  select uid into imp from public.players where room = p_code order by random() limit 1;
  update public.players set alive = true, vote = null where room = p_code;
  update public.rooms set status='clues', category=w.category, word=w.word, impostor=imp,
    winner=null, message=null, round=1 where code = p_code;
end $$;

create function public.open_vote(p_code text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  update public.rooms set status='vote', message=null
  where code = p_code and host = auth.uid() and status = 'clues';
end $$;

-- Dépouillement (appel interne uniquement)
create function public.resolve_vote(p_code text) returns void
language plpgsql security definer set search_path = '' as $$
declare r public.rooms; top uuid; n int; ties int; nom text;
begin
  select * into r from public.rooms where code = p_code;
  select vote, count(*) into top, n from public.players
    where room = p_code and alive and vote is not null group by vote order by count(*) desc limit 1;
  if top is null then return; end if;
  select count(*) into ties from (select vote from public.players
    where room = p_code and alive and vote is not null group by vote having count(*) = n) t;
  update public.players set vote = null where room = p_code;
  if ties > 1 then
    update public.rooms set message = 'Égalité : revotez !' where code = p_code;
    return;
  end if;
  update public.players set alive = false where room = p_code and uid = top returning name into nom;
  if top = r.impostor then
    update public.rooms set status='guess', message = nom || ' était l''imposteur !' where code = p_code;
  elsif (select count(*) from public.players where room = p_code and alive) <= 2 then
    update public.rooms set status='end', winner='impostor', message = nom || ' était innocent.' where code = p_code;
  else
    update public.rooms set status='clues', round = round + 1,
      message = nom || ' était innocent. On continue !' where code = p_code;
  end if;
end $$;

create function public.cast_vote(p_code text, p_target uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare r public.rooms;
begin
  select * into r from public.rooms where code = p_code for update;
  if r.status is distinct from 'vote' then return; end if;
  if p_target = auth.uid() or not exists (select 1 from public.players
     where room = p_code and uid = p_target and alive) then raise exception 'Vote invalide'; end if;
  update public.players set vote = p_target where room = p_code and uid = auth.uid() and alive;
  if not found then raise exception 'Tu es éliminé'; end if;
  if not exists (select 1 from public.players where room = p_code and alive and vote is null) then
    perform public.resolve_vote(p_code);
  end if;
end $$;

create function public.close_vote(p_code text) returns void
language plpgsql security definer set search_path = '' as $$
declare r public.rooms;
begin
  select * into r from public.rooms where code = p_code for update;
  if r.host is distinct from auth.uid() or r.status <> 'vote' then return; end if;
  perform public.resolve_vote(p_code);
end $$;

create function public.guess_word(p_code text, p_guess text) returns void
language plpgsql security definer set search_path = '' as $$
declare r public.rooms; ok boolean;
  a text := 'àâäéèêëîïôöùûüç'; b text := 'aaaeeeeiioouuuc';
begin
  select * into r from public.rooms where code = p_code for update;
  if r.status is distinct from 'guess' or r.impostor is distinct from auth.uid() then return; end if;
  ok := translate(lower(trim(p_guess)), a, b) = translate(lower(r.word), a, b);
  update public.rooms set status='end', winner = case when ok then 'impostor' else 'civils' end,
    message = case when ok then 'L''imposteur a trouvé le mot !' else 'L''imposteur n''a pas trouvé le mot.' end
  where code = p_code;
end $$;

-- Chaque joueur ne reçoit que ce qu'il a le droit de voir
create function public.get_state(p_code text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare r public.rooms; me public.players; playing boolean;
begin
  select * into r from public.rooms where code = p_code;
  if not found then return null; end if;
  select * into me from public.players where room = p_code and uid = auth.uid();
  if not found then return null; end if;
  playing := r.status <> 'lobby';
  return jsonb_build_object(
    'status', r.status, 'round', r.round, 'message', r.message, 'winner', r.winner,
    'me', me.uid, 'alive', me.alive, 'my_vote', me.vote,
    'is_host', r.host = me.uid,
    'is_impostor', playing and r.impostor = me.uid,
    'category', r.category,
    'word', case when r.status = 'end' or (playing and r.impostor <> me.uid) then r.word end,
    'impostor_name', case when r.status = 'end' then
        (select name from public.players where room = p_code and uid = r.impostor) end,
    'players', (select jsonb_agg(jsonb_build_object('id', uid, 'name', name,
        'alive', alive, 'voted', vote is not null) order by joined_at)
        from public.players where room = p_code));
end $$;

revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function
  public.create_room(text), public.join_room(text,text), public.start_game(text),
  public.open_vote(text), public.cast_vote(text,uuid), public.close_vote(text),
  public.guess_word(text,text), public.get_state(text)
to authenticated;
