-- =====================================================================
-- 013 · Coordenação com as funções da secretaria
-- Enquanto a escola não tem secretária, a coordenação faz matrículas,
-- documentos, fichas e acessos das famílias. É uma chave da escola:
-- ligada, quem é da coordenação conta também como secretaria em todas as
-- regras do banco (as da própria coordenação continuam valendo). Desligada,
-- volta a separação original. A aprovação da matrícula continua só da
-- direção. Quem liga e desliga: direção e administrador (tela Usuários).
-- =====================================================================

alter table public.escola
  add column if not exists coordenacao_faz_secretaria boolean not null default true;

comment on column public.escola.coordenacao_faz_secretaria is
  'Ligado: a coordenação também tem as permissões da secretaria.';

-- Todas as políticas e funções usam estas duas; mudando aqui, vale para tudo.
create or replace function public.tem_papel(p public.papel)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.atribuicoes a
    where a.user_id = auth.uid() and a.ativo
      and (
        a.papel = p
        or (p = 'secretaria' and a.papel = 'coordenacao'
            and coalesce((select e.coordenacao_faz_secretaria from public.escola e), false))
      )
  );
$$;

create or replace function public.tem_algum_papel(ps public.papel[])
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.atribuicoes a
    where a.user_id = auth.uid() and a.ativo
      and (
        a.papel = any (ps)
        or ('secretaria' = any (ps) and a.papel = 'coordenacao'
            and coalesce((select e.coordenacao_faz_secretaria from public.escola e), false))
      )
  );
$$;
