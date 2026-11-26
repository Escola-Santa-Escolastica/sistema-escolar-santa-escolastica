import 'server-only';
import { cache } from 'react';
import { redirect } from 'next/navigation';
import { criarClienteSupabase } from '@/lib/supabase/server';
import { type Papel, temAlgum } from '@/lib/perfis';

export type Atribuicao = { papel: Papel; turma_id: string | null; componente_id: string | null };

export type Sessao = {
  userId: string;
  email: string;
  nome: string;
  /** Perfis que valem para as permissões (inclui 'secretaria' quando a coordenação faz a secretaria). */
  papeis: Papel[];
  /** Perfis atribuídos de fato, para mostrar na tela. */
  papeisReais: Papel[];
  /** A coordenação desta conta está fazendo também o trabalho da secretaria. */
  coordenacaoFazSecretaria: boolean;
  atribuicoes: Atribuicao[];
};

/** Usuário logado + perfis. Memorizado por requisição. */
export const obterSessao = cache(async (): Promise<Sessao | null> => {
  const supabase = await criarClienteSupabase();
  const { data: claimsData } = await supabase.auth.getClaims();
  const claims = claimsData?.claims;
  if (!claims?.sub) return null;

  const [{ data: atribuicoes }, { data: pessoa }, { data: escola }] = await Promise.all([
    supabase.rpc('meus_papeis'),
    supabase.from('pessoas').select('nome').eq('user_id', claims.sub).maybeSingle(),
    supabase.from('escola').select('coordenacao_faz_secretaria').maybeSingle(),
  ]);

  const lista = (atribuicoes ?? []) as Atribuicao[];
  const email = typeof claims.email === 'string' ? claims.email : '';
  const papeisReais = [...new Set(lista.map((a) => a.papel))];
  // Mesma regra do banco (tem_papel): com a chave ligada, coordenação conta como secretaria.
  const fazSecretaria = Boolean(escola?.coordenacao_faz_secretaria)
    && papeisReais.includes('coordenacao') && !papeisReais.includes('secretaria');
  return {
    userId: claims.sub,
    email,
    nome: pessoa?.nome ?? email,
    papeis: fazSecretaria ? [...papeisReais, 'secretaria'] : papeisReais,
    papeisReais,
    coordenacaoFazSecretaria: fazSecretaria,
    atribuicoes: lista,
  };
});

/** Exige login e, opcionalmente, um dos perfis. */
export async function exigirSessao(permitidos?: Papel[]): Promise<Sessao> {
  const sessao = await obterSessao();
  if (!sessao) redirect('/entrar');
  if (permitidos && !temAlgum(sessao.papeis, permitidos)) redirect('/sem-acesso');
  return sessao;
}
