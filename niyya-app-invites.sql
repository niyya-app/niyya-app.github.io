-- =====================================================================
-- NIYYA — utilisateurs SANS compte (mode invité, appli iPhone)
-- Compteur ANONYME : un identifiant tiré au hasard sur l'appareil, la ville
-- choisie dans le questionnaire, la plateforme. Aucune donnée de pratique.
-- L'appli envoie au plus 1 signal par jour et par appareil.
-- =====================================================================
create table if not exists public.niyya_invites (
  id uuid primary key,
  premier timestamptz not null default now(),
  dernier timestamptz not null default now(),
  dernier_jour date,
  jours int not null default 1,          -- nombre de jours différents d'utilisation
  ville text, pays text, plateforme text,
  converti boolean not null default false -- a ensuite créé un compte
);
alter table public.niyya_invites enable row level security;
revoke all on public.niyya_invites from anon, authenticated;

create or replace function public.niyya_invite_ping(p_id uuid, p_ville text, p_pays text, p_plateforme text)
returns void language plpgsql volatile security definer set search_path = public as $$
declare j date := (now() at time zone 'Europe/Paris')::date;
begin
  if p_id is null then return; end if;
  insert into public.niyya_invites (id, premier, dernier, dernier_jour, jours, ville, pays, plateforme)
  values (p_id, now(), now(), j, 1, left(nullif(trim(p_ville),''),80), left(nullif(trim(p_pays),''),50), left(p_plateforme,20))
  on conflict (id) do update set
    dernier = now(),
    jours = public.niyya_invites.jours + case when public.niyya_invites.dernier_jour is distinct from j then 1 else 0 end,
    dernier_jour = j,
    ville = coalesce(excluded.ville, public.niyya_invites.ville),
    pays = coalesce(excluded.pays, public.niyya_invites.pays),
    plateforme = coalesce(excluded.plateforme, public.niyya_invites.plateforme);
end $$;
grant execute on function public.niyya_invite_ping(uuid, text, text, text) to anon, authenticated;

create or replace function public.niyya_invite_converti(p_id uuid)
returns void language sql volatile security definer set search_path = public as $$
  update public.niyya_invites set converti = true where id = p_id;
$$;
grant execute on function public.niyya_invite_converti(uuid) to anon, authenticated;

-- Lecture pour le back-office : lien secret (p_cle) ou compte administrateur
create or replace function public.niyya_admin_invites(p_cle text default null)
returns jsonb language plpgsql stable security definer set search_path = public, auth as $$
begin
  if p_cle is not null then
    if length(p_cle) < 32 or not exists (select 1 from public.niyya_admin_acces a where a.empreinte = encode(sha256(convert_to(p_cle,'UTF8')),'hex')) then
      raise exception 'Lien d''accès invalide' using errcode = '42501';
    end if;
  elsif coalesce(auth.jwt()->>'email','') <> 'hestia14000@gmail.com' then
    raise exception 'Réservé à l''administrateur' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'total',      (select count(*) from public.niyya_invites),
    'sans_compte',(select count(*) from public.niyya_invites where not converti),
    'convertis',  (select count(*) from public.niyya_invites where converti),
    'actifs_jour',(select count(*) from public.niyya_invites where dernier > now() - interval '1 day'),
    'actifs_7j',  (select count(*) from public.niyya_invites where dernier > now() - interval '7 days'),
    'nouveaux_7j',(select count(*) from public.niyya_invites where premier > now() - interval '7 days'),
    'revenus',    (select count(*) from public.niyya_invites where jours >= 2),
    'iphone',     (select count(*) from public.niyya_invites where plateforme = 'iphone'),
    'villes', coalesce((select jsonb_agg(jsonb_build_object('ville', v.ville, 'pays', v.pays, 'nb', v.nb) order by v.nb desc, v.ville)
              from (select coalesce(ville,'Non renseignée') ville, coalesce(pays,'') pays, count(*) nb from public.niyya_invites group by 1,2) v), '[]'::jsonb),
    'pays', coalesce((select jsonb_agg(jsonb_build_object('pays', v.pays, 'nb', v.nb) order by v.nb desc)
              from (select coalesce(pays,'Non renseigné') pays, count(*) nb from public.niyya_invites group by 1) v), '[]'::jsonb),
    'par_jour', coalesce((select jsonb_agg(jsonb_build_object('j', to_char(d.j,'DD/MM'), 'n', d.n) order by d.j)
              from (select (premier at time zone 'Europe/Paris')::date j, count(*) n from public.niyya_invites
                    where premier > now() - interval '30 days' group by 1) d), '[]'::jsonb)
  );
end $$;
grant execute on function public.niyya_admin_invites(text) to anon, authenticated;
