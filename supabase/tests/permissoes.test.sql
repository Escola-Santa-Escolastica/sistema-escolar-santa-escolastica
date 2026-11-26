-- =====================================================================
-- Testes do banco: fluxo de matrícula e matriz de permissões.
-- Roda num Postgres local com stub_auth.sql + migrations (ver run.sh).
-- Cada bloco entra como um perfil diferente e confere o que ele vê/faz.
-- =====================================================================
\set ON_ERROR_STOP on
\set QUIET on

-- ---------- Utilitários de teste ----------
create schema tst;
grant usage on schema tst to authenticated, anon;

create function tst.ok(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FALHOU: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;

-- Espera que o comando falhe (por permissão ou regra de negócio).
create function tst.falha(cmd text, msg text, trecho text default null) returns void language plpgsql as $$
begin
  begin
    execute cmd;
  exception when others then
    if trecho is not null and position(lower(trecho) in lower(sqlerrm)) = 0 then
      raise exception 'FALHOU: % (erro inesperado: %)', msg, sqlerrm;
    end if;
    raise notice 'ok - % [%]', msg, sqlerrm;
    return;
  end;
  raise exception 'FALHOU: % (o comando deveria ter falhado)', msg;
end $$;

-- Quantas linhas um UPDATE/DELETE afetou (a RLS filtra em silêncio).
create function tst.linhas(cmd text) returns int language plpgsql as $$
declare n int;
begin
  execute cmd;
  get diagnostics n = row_count;
  return n;
end $$;

create function tst.conta(cmd text) returns int language plpgsql as $$
declare n int;
begin
  execute 'select count(*) from (' || cmd || ') x' into n;
  return n;
end $$;

grant execute on all functions in schema tst to authenticated, anon;

-- ---------- Cenário (como superusuário) ----------
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'admin@escola.test'),
  ('00000000-0000-0000-0000-0000000000a2', 'direcao@escola.test'),
  ('00000000-0000-0000-0000-0000000000a3', 'coord@escola.test'),
  ('00000000-0000-0000-0000-0000000000a4', 'secretaria@escola.test'),
  ('00000000-0000-0000-0000-0000000000a5', 'prof.pre2@escola.test'),
  ('00000000-0000-0000-0000-0000000000a6', 'prof.pre1@escola.test'),
  ('00000000-0000-0000-0000-0000000000a7', 'aux.pre2@escola.test'),
  ('00000000-0000-0000-0000-0000000000a8', 'mae.maria@familia.test'),
  ('00000000-0000-0000-0000-0000000000a9', 'pai.pedro@familia.test'),
  ('00000000-0000-0000-0000-0000000000b0', 'sem.papel@escola.test');

insert into public.turmas (ano_letivo_id, etapa_id, nome, turno, capacidade)
select public.ano_letivo_ativo(), e.id, e.nome || ' · Manhã', 'manha', 2 from public.etapas e;

insert into public.atribuicoes (user_id, papel, turma_id) values
  ('00000000-0000-0000-0000-0000000000a1', 'admin', null),
  ('00000000-0000-0000-0000-0000000000a2', 'direcao', null),
  ('00000000-0000-0000-0000-0000000000a3', 'coordenacao', null),
  ('00000000-0000-0000-0000-0000000000a4', 'secretaria', null),
  ('00000000-0000-0000-0000-0000000000a5', 'professor_regente', (select id from public.turmas where nome = '2º Período · Manhã')),
  ('00000000-0000-0000-0000-0000000000a6', 'professor_regente', (select id from public.turmas where nome = '1º Período · Manhã')),
  ('00000000-0000-0000-0000-0000000000a7', 'auxiliar', (select id from public.turmas where nome = '2º Período · Manhã')),
  ('00000000-0000-0000-0000-0000000000a8', 'responsavel', null),
  ('00000000-0000-0000-0000-0000000000a9', 'responsavel', null);

select id as pre1 from public.etapas where nome = '1º Período' \gset
select id as pre2 from public.etapas where nome = '2º Período' \gset
select id as turma_pre2 from public.turmas where nome = '2º Período · Manhã' \gset
select id as turma_pre1 from public.turmas where nome = '1º Período · Manhã' \gset

-- =====================================================================
\echo '--- Anônimo'
set role anon;
select tst.falha('select * from public.alunos', 'anônimo não lê alunos', 'permission denied');
select tst.falha('select * from public.vw_matriculas', 'anônimo não lê a visão de matrículas', 'permission denied');
select tst.falha('select public.mudar_status_matricula(gen_random_uuid(), ''matriculado'')', 'anônimo não executa funções do sistema', 'permission denied');
select tst.falha('select public.criar_matricula(''{}''::jsonb)', 'anônimo não chama criar_matricula', 'permission denied');
reset role;

-- =====================================================================
\echo '--- Secretaria: cria matrículas'
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a4', false);

select public.criar_matricula(jsonb_build_object(
  'aluno', jsonb_build_object('nome', 'Maria Clara Souza', 'data_nascimento', '2022-03-14', 'sexo', 'feminino',
                              'cpf', '11122233344', 'naturalidade', 'Itapecerica/MG', 'cor_raca', 'parda',
                              'tipo_sanguineo', 'O', 'fator_rh', '+'),
  'responsaveis', jsonb_build_array(
    jsonb_build_object('nome', 'Juliana Souza', 'cpf', '55566677788', 'parentesco', 'Mãe', 'filiacao', 'mae',
                       'responsavel_legal', true, 'responsavel_financeiro', true, 'pode_buscar', true,
                       'telefone', '37999990001', 'email', 'mae.maria@familia.test'),
    jsonb_build_object('nome', 'Helena Souza', 'parentesco', 'Avó', 'pode_buscar', true, 'contato_emergencia', true)),
  'endereco', jsonb_build_object('logradouro', 'Rua das Flores', 'numero', '10', 'bairro', 'Centro',
                                 'cidade', 'Itapecerica', 'uf', 'MG', 'cep', '35550000'),
  'saude', jsonb_build_object('alergias', 'Amendoim', 'emergencia_nome', 'Juliana Souza'),
  'atendimento', jsonb_build_object('possui_laudo', true, 'laudo_descricao', 'TEA'),
  'matricula', jsonb_build_object('etapa_id', :'pre2', 'turno_pretendido', 'manha')
)) as mat_maria \gset

select public.criar_matricula(jsonb_build_object(
  'aluno', jsonb_build_object('nome', 'Pedro Henrique Lima', 'data_nascimento', '2023-01-20', 'sexo', 'masculino'),
  'responsaveis', jsonb_build_array(
    jsonb_build_object('nome', 'Carlos Lima', 'cpf', '99988877766', 'parentesco', 'Pai', 'filiacao', 'pai',
                       'responsavel_legal', true)),
  'matricula', jsonb_build_object('etapa_id', :'pre1', 'turno_pretendido', 'manha')
)) as mat_pedro \gset

select public.criar_matricula(jsonb_build_object(
  'aluno', jsonb_build_object('nome', 'Lucas Andrade Melo', 'data_nascimento', '2022-06-02'),
  'responsaveis', jsonb_build_array(
    jsonb_build_object('nome', 'Juliana Souza', 'cpf', '55566677788', 'parentesco', 'Mãe', 'filiacao', 'mae',
                       'responsavel_legal', true)),
  'matricula', jsonb_build_object('etapa_id', :'pre2', 'turno_pretendido', 'manha')
)) as mat_lucas \gset

select tst.ok(tst.conta('select * from public.alunos') = 3, 'secretaria vê os 3 alunos');
select tst.ok((select numero from public.matriculas where id = :'mat_maria') = '2027-0001', 'número de matrícula sequencial (2027-0001)');
select tst.ok((select status from public.matriculas where id = :'mat_maria') = 'em_analise', 'matrícula da secretaria nasce em análise');
select tst.ok(tst.conta(format('select * from public.documentos_entregues where matricula_id = %L', :'mat_maria')) = 8, 'checklist com 8 documentos criado');
select tst.ok(tst.conta('select * from public.pessoas where cpf = ''55566677788''') = 1, 'mãe com dois filhos é uma pessoa só (CPF reaproveitado)');
select tst.falha($q$select public.criar_matricula(jsonb_build_object(
  'aluno', jsonb_build_object('nome', 'Outra Criança', 'data_nascimento', '2022-05-05', 'cpf', '11122233344'),
  'responsaveis', '[]'::jsonb, 'matricula', jsonb_build_object('etapa_id', (select id from public.etapas limit 1), 'turno_pretendido', 'manha')))$q$,
  'não recadastra criança com CPF já cadastrado', 'Já existe uma criança cadastrada com este CPF');
select tst.falha($q$select public.criar_matricula(jsonb_build_object(
  'aluno', jsonb_build_object('nome', 'Outra Criança', 'data_nascimento', '2022-05-05', 'cpf', '55566677788'),
  'responsaveis', '[]'::jsonb, 'matricula', jsonb_build_object('etapa_id', (select id from public.etapas limit 1), 'turno_pretendido', 'manha')))$q$,
  'não usa o CPF de um responsável para a criança', 'já está cadastrado para Juliana Souza');
select tst.falha($q$select public.criar_matricula(jsonb_build_object(
  'aluno', jsonb_build_object('nome', '  pedro henrique lima ', 'data_nascimento', '2023-01-20'),
  'responsaveis', '[]'::jsonb, 'matricula', jsonb_build_object('etapa_id', (select id from public.etapas limit 1), 'turno_pretendido', 'manha')))$q$,
  'não recadastra criança com mesmo nome e nascimento', 'mesmo nome e data de nascimento');
select tst.ok(tst.conta('select * from public.alunos') = 3, 'tentativas duplicadas não criaram alunos');
-- Responsável sem CPF escolhido na busca (avó de Maria Clara) para outra criança
select id as avo_helena from public.pessoas where nome = 'Helena Souza' \gset
select public.criar_matricula(jsonb_build_object(
  'aluno', jsonb_build_object('nome', 'Prima Teste Souza', 'data_nascimento', '2022-10-10'),
  'responsaveis', jsonb_build_array(
    jsonb_build_object('pessoa_id', :'avo_helena', 'nome', 'Helena Souza', 'parentesco', 'Avó', 'responsavel_legal', true,
                       'telefone', '37988887777')),
  'matricula', jsonb_build_object('etapa_id', :'pre2', 'turno_pretendido', 'tarde')
)) as mat_prima \gset
select tst.ok(tst.conta('select * from public.pessoas where nome = ''Helena Souza''') = 1, 'responsável escolhido na busca não é duplicado');
select tst.ok(tst.conta(format('select * from public.vinculos where pessoa_id = %L', :'avo_helena')) = 2, 'a mesma pessoa fica ligada às duas crianças');
select tst.ok((select telefone from public.pessoas where id = :'avo_helena') = '37988887777', 'dado em branco do responsável é completado');
select tst.falha(format($q$select public.criar_matricula(jsonb_build_object(
  'aluno', jsonb_build_object('nome', 'Outra Prima Teste', 'data_nascimento', '2022-11-11'),
  'responsaveis', jsonb_build_array(jsonb_build_object('pessoa_id', %L, 'nome', 'x', 'parentesco', 'Mãe', 'responsavel_legal', true)),
  'matricula', jsonb_build_object('etapa_id', (select id from public.etapas limit 1), 'turno_pretendido', 'manha')))$q$,
  (select pessoa_id from public.alunos limit 1)),
  'criança não pode ser escolhida como responsável', 'não foi encontrado');
select public.mudar_status_matricula(:'mat_prima', 'cancelado', 'teste de responsável compartilhado');

select tst.falha(format('update public.matriculas set status = ''matriculado'' where id = %L', :'mat_maria'),
  'situação não muda por UPDATE direto', 'só muda pelo fluxo');
select tst.falha(format('select public.mudar_status_matricula(%L, ''aguardando_aprovacao'')', :'mat_maria'),
  'não envia para a direção com documento obrigatório pendente', 'pendente');

update public.documentos_entregues d set status = 'entregue', conferido_por = auth.uid(), conferido_em = now()
from public.tipos_documento t
where t.id = d.tipo_id and t.obrigatorio and d.matricula_id in (:'mat_maria', :'mat_lucas');

select tst.ok((public.mudar_status_matricula(:'mat_maria', 'aguardando_aprovacao')).status = 'aguardando_aprovacao',
  'documentos ok → aguardando aprovação');
select public.mudar_status_matricula(:'mat_lucas', 'aguardando_aprovacao');
select tst.falha(format('select public.mudar_status_matricula(%L, ''matriculado'')', :'mat_maria'),
  'secretaria não aprova matrícula', 'não permitida');
select tst.falha(format('update public.matriculas set data_matricula = current_date where id = %L', :'mat_maria'),
  'data da matrícula não é editável à mão', 'preenchidos pelo sistema');
select tst.ok(tst.conta('select * from public.auditoria') = 0, 'secretaria não lê a auditoria');
select tst.falha('insert into public.atribuicoes (user_id, papel) values (''00000000-0000-0000-0000-0000000000b0'', ''direcao'')',
  'secretaria não cria perfil de direção', 'row-level security');
select tst.ok(tst.linhas('insert into public.atribuicoes (user_id, papel) values (''00000000-0000-0000-0000-0000000000b0'', ''responsavel'')') = 1,
  'secretaria cria conta de família (responsável)');
reset role;
update public.atribuicoes set ativo = false where user_id = '00000000-0000-0000-0000-0000000000b0';

-- liga a conta de login da mãe à pessoa cadastrada (feito pela tela de contas)
update public.pessoas set user_id = '00000000-0000-0000-0000-0000000000a8' where cpf = '55566677788';
update public.pessoas set user_id = '00000000-0000-0000-0000-0000000000a9' where cpf = '99988877766';

-- =====================================================================
\echo '--- Direção: aprova'
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a2', false);
select tst.ok((public.mudar_status_matricula(:'mat_maria', 'matriculado')).status = 'matriculado', 'direção aprova a matrícula');
select public.mudar_status_matricula(:'mat_lucas', 'matriculado');
select tst.ok((select data_matricula from public.matriculas where id = :'mat_maria') = current_date, 'data da matrícula preenchida na aprovação');
select tst.ok(tst.conta(format('select * from public.matricula_eventos where matricula_id = %L', :'mat_maria')) = 3,
  'linha do tempo com 3 eventos (criada, aguardando, matriculado)');
select tst.ok(tst.linhas('update public.pessoas set nome = ''X'' where cpf = ''11122233344''') = 0, 'direção não edita cadastro');
select tst.ok(tst.conta('select * from public.auditoria') > 0, 'direção lê a auditoria');
reset role;

-- =====================================================================
\echo '--- Secretaria: enturmação'
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a4', false);
select tst.falha(format('update public.matriculas set turma_id = %L where id = %L', :'turma_pre2', :'mat_pedro'),
  'não enturma quem não está matriculado', 'matriculado');
select tst.ok(tst.linhas(format('update public.matriculas set turma_id = %L where id = %L', :'turma_pre2', :'mat_maria')) = 1,
  'enturma Maria no 2º Período · Manhã');
select tst.falha(format('update public.matriculas set turma_id = %L where id = %L', :'turma_pre1', :'mat_lucas'),
  'não enturma em turma de outra etapa', 'mesma etapa');
update public.turmas set capacidade = 1 where id = :'turma_pre2';
select tst.falha(format('update public.matriculas set turma_id = %L where id = %L', :'turma_pre2', :'mat_lucas'),
  'não enturma em turma cheia', 'cheia');
update public.turmas set capacidade = 20 where id = :'turma_pre2';
update public.matriculas set turma_id = :'turma_pre2' where id = :'mat_lucas';
select tst.falha(format('select public.mudar_status_matricula(%L, ''transferido'')', :'mat_lucas'),
  'transferência exige motivo', 'motivo');
reset role;

-- =====================================================================
\echo '--- Professora do 2º Período'
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a5', false);
select tst.ok(tst.conta('select * from public.alunos') = 2, 'vê só os alunos da sua turma (Maria e Lucas)');
select tst.ok(tst.conta('select * from public.saude_alunos where alergias is not null') = 1, 'vê a alergia da Maria');
select tst.ok(tst.conta('select * from public.atendimentos_especializados where possui_laudo') = 1, 'vê o laudo da Maria');
select tst.ok(tst.conta('select * from public.vinculos') = 3, 'vê responsáveis e autorizados a buscar dos seus alunos');
select tst.ok(tst.conta('select * from public.pessoas where nome = ''Pedro Henrique Lima''') = 0, 'não vê aluno de outra turma');
select tst.ok(tst.conta('select * from public.documentos_entregues') = 0, 'não vê documentos da matrícula');
select tst.ok(tst.linhas('update public.saude_alunos set alergias = null') = 0, 'não edita dados de saúde');
reset role;

-- =====================================================================
\echo '--- Professor do 1º Período (Pedro não está enturmado)'
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a6', false);
select tst.ok(tst.conta('select * from public.alunos') = 0, 'não vê alunos sem enturmação nem de outras turmas');
reset role;

-- =====================================================================
\echo '--- Auxiliar do 2º Período'
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a7', false);
select tst.ok(tst.conta('select * from public.alunos') = 2, 'vê os alunos da turma');
select tst.ok(tst.conta('select * from public.saude_alunos where alergias is not null') = 1, 'vê o alerta de alergia');
select tst.ok(tst.conta('select * from public.vinculos where pode_buscar') = 2, 'vê quem pode buscar (mãe e avó da Maria)');
select tst.ok(tst.conta('select * from public.enderecos') = 0, 'não vê endereço');
select tst.ok(tst.conta('select * from public.atendimentos_especializados') = 0, 'não vê laudo');
reset role;

-- =====================================================================
\echo '--- Mãe da Maria e do Lucas'
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a8', false);
select tst.ok(tst.conta('select * from public.alunos') = 2, 'vê os dois filhos');
select tst.ok(tst.conta('select * from public.vw_matriculas') = 2, 'vê as matrículas dos filhos');
select tst.ok(tst.conta('select * from public.documentos_entregues') = 16, 'vê o checklist de documentos dos filhos');
select tst.ok(tst.conta('select * from public.pessoas where nome = ''Pedro Henrique Lima''') = 0, 'não vê outras crianças');
select tst.ok(tst.linhas('update public.saude_alunos set alergias = null') = 0, 'não edita saúde diretamente');
select tst.ok(tst.conta('select * from public.auditoria') = 0, 'não lê auditoria');
reset role;

-- =====================================================================
\echo '--- Pai do Pedro'
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a9', false);
select tst.ok(tst.conta('select * from public.alunos') = 1, 'vê só o próprio filho');
select tst.ok(tst.conta('select * from public.saude_alunos') = 1, 'vê a saúde do próprio filho');
reset role;

-- =====================================================================
\echo '--- Administrador (TI)'
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
select tst.ok(tst.conta('select * from public.alunos') = 0, 'admin não vê dados de alunos');
select tst.ok(tst.conta('select * from public.saude_alunos') = 0, 'admin não vê saúde');
select tst.ok(tst.conta('select * from public.atribuicoes') >= 9, 'admin vê todos os perfis');
select tst.ok(tst.linhas('insert into public.atribuicoes (user_id, papel) values (''00000000-0000-0000-0000-0000000000b0'', ''coordenacao'')') = 1,
  'admin atribui perfis');
select tst.falha('select public.promover_primeiro_admin(''x@y.z'')', 'promover_primeiro_admin fechado para usuários', 'permission denied');
reset role;

-- =====================================================================
\echo '--- Usuário sem perfil'
update public.atribuicoes set ativo = false where user_id = '00000000-0000-0000-0000-0000000000b0';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b0', false);
select tst.ok(tst.conta('select * from public.alunos') = 0, 'sem perfil ativo não vê alunos');
select tst.ok(tst.conta('select * from public.pessoas') = 0, 'sem perfil ativo não vê pessoas');
select tst.ok(tst.conta('select * from public.matriculas') = 0, 'sem perfil ativo não vê matrículas');
select tst.falha(format('select public.mudar_status_matricula(%L, ''cancelado'', ''teste'')', :'mat_pedro'),
  'sem perfil não cancela matrícula', 'não permitida');
reset role;

-- =====================================================================
\echo '--- Frequência'
-- Simula quarta-feira, 17/03/2027 às 9h (aulas de 01/02 a 10/12/2027)
set app.hoje_simulado = '2027-03-17';
set app.agora_simulada = '09:00';
update public.anos_letivos set inicio = '2027-02-01', fim = '2027-12-10' where ativo;
select tst.ok(public.e_dia_letivo('2027-03-17'), '17/03/2027 é dia letivo');
select tst.ok(not public.e_dia_letivo('2027-03-26'), 'Sexta-feira Santa (feriado já cadastrado) não é dia letivo');
select tst.ok(not public.e_dia_letivo('2027-03-20'), 'sábado não é dia letivo');
select tst.ok(not public.e_dia_letivo('2027-01-15'), 'antes do início das aulas não é dia letivo');
select a.id as aluno_maria from public.alunos a join public.pessoas p on p.id = a.pessoa_id where p.nome = 'Maria Clara Souza' \gset
select a.id as aluno_lucas from public.alunos a join public.pessoas p on p.id = a.pessoa_id where p.nome = 'Lucas Andrade Melo' \gset
select a.id as aluno_pedro from public.alunos a join public.pessoas p on p.id = a.pessoa_id where p.nome = 'Pedro Henrique Lima' \gset

\echo '--- Frequência: professora do 2º Período'
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a5', false);
select public.salvar_chamada(:'turma_pre2', '2027-03-17', array[:'aluno_lucas']::uuid[]) as chamada_hoje \gset
select tst.ok(tst.conta('select * from public.frequencias') = 2, 'chamada grava um registro por aluno da turma');
select tst.ok(tst.conta('select * from public.frequencias where situacao = ''falta''') = 1, 'Lucas com falta');
select public.salvar_chamada(:'turma_pre2', '2027-03-17', '{}');
select tst.ok(tst.conta('select * from public.frequencias where situacao = ''falta''') = 0, 'professora corrige a chamada no mesmo dia');
select tst.falha(format('select public.salvar_chamada(%L, ''2027-03-16'', ''{}'')', :'turma_pre2'),
  'professora não grava dia anterior', 'coordenação');
select tst.falha(format('select public.salvar_chamada(%L, ''2027-03-17'', ''{}'')', :'turma_pre1'),
  'professora não faz chamada de outra turma', 'não pode');
select tst.falha(format('select public.salvar_chamada(%L, ''2027-03-17'', array[%L]::uuid[])', :'turma_pre2', :'aluno_pedro'),
  'não marca falta de aluno de outra turma', 'não é desta turma');
select tst.falha(format('select public.salvar_chamada(%L, ''2027-03-18'', ''{}'')', :'turma_pre2'),
  'não faz chamada de dia futuro', 'ainda não chegou');
select tst.falha('insert into public.frequencias (chamada_id, aluno_id, situacao) select id, aluno_id, ''falta'' from public.frequencias limit 1',
  'não grava frequência direto na tabela');
reset role;
set app.agora_simulada = '18:30';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a5', false);
select tst.falha(format('select public.salvar_chamada(%L, ''2027-03-17'', ''{}'')', :'turma_pre2'),
  'depois das 18h a professora não corrige', 'Depois das 18h00');
reset role;
set app.agora_simulada = '09:00';

\echo '--- Frequência: auxiliar e outros professores'
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a7', false);
select tst.ok(tst.conta('select * from public.frequencias') = 2, 'auxiliar vê a frequência da turma');
select tst.falha(format('select public.salvar_chamada(%L, ''2027-03-17'', ''{}'')', :'turma_pre2'),
  'auxiliar não grava a chamada', 'não pode');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a6', false);
select tst.ok(tst.conta('select * from public.frequencias') = 0, 'professor de outra turma não vê a frequência');
select tst.ok(tst.conta('select * from public.chamadas') = 0, 'professor de outra turma não vê as chamadas');
reset role;

\echo '--- Frequência: coordenação corrige dias anteriores'
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a3', false);
select public.salvar_chamada(:'turma_pre2', '2027-03-15', array[:'aluno_maria']::uuid[]);
select public.salvar_chamada(:'turma_pre2', '2027-03-16', array[:'aluno_maria']::uuid[]);
select public.salvar_chamada(:'turma_pre2', '2027-03-17', array[:'aluno_maria']::uuid[]);
select tst.ok((select faltas_seguidas_sem_aviso from public.vw_frequencia_aluno where aluno_id = :'aluno_maria') = 3,
  '3 faltas seguidas sem aviso');
select tst.ok((select percentual from public.vw_frequencia_aluno where aluno_id = :'aluno_lucas') = 100, 'Lucas com 100%');
select public.marcar_frequencia(:'turma_pre2', '2027-03-15', :'aluno_lucas', 'falta');
select tst.ok((select faltas from public.vw_frequencia_aluno where aluno_id = :'aluno_lucas') = 1, 'coordenação corrige um aluno num dia');
select tst.falha(format('select public.marcar_frequencia(%L, ''2027-03-12'', %L, ''falta'')', :'turma_pre2', :'aluno_lucas'),
  'não corrige dia sem chamada', 'Ainda não há chamada');
reset role;
select tst.ok(tst.conta('select * from public.auditoria where tabela = ''frequencias'' and acao = ''UPDATE''') >= 1, 'correções ficam na auditoria');

\echo '--- Frequência: família'
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a8', false);
select tst.ok(tst.conta('select * from public.frequencias') = 6, 'mãe vê a frequência dos dois filhos');
select tst.ok(tst.conta('select * from public.chamadas') = 3, 'mãe vê as datas das chamadas dos filhos');
select public.registrar_justificativa(:'aluno_maria', '2027-03-16', 'doenca', 'Febre') as just_maria \gset
select tst.ok((select status from public.justificativas_falta where id = :'just_maria') = 'pendente', 'justificativa depois da falta fica em análise');
select tst.ok((select faltas_seguidas_sem_aviso from public.vw_frequencia_aluno where aluno_id = :'aluno_maria') = 1,
  'falta com justificativa em análise não conta como "sem aviso"');
select tst.falha(format('select public.registrar_justificativa(%L, ''2027-03-16'', ''doenca'')', :'aluno_maria'),
  'não reenvia justificativa em análise', 'em análise');
select tst.falha(format('select public.registrar_justificativa(%L, ''2027-03-17'', ''doenca'')', :'aluno_lucas'),
  'não justifica dia em que esteve presente', 'Não há falta');
select public.registrar_justificativa(:'aluno_lucas', '2027-03-18', 'familia', 'Viagem curta') as aviso_lucas \gset
select tst.ok((select status = 'aceita' and aviso_previo from public.justificativas_falta where id = :'aviso_lucas'), 'aviso prévio vale na hora');
select tst.falha(format('select public.registrar_justificativa(%L, ''2027-03-20'', ''doenca'')', :'aluno_lucas'),
  'não avisa falta em dia sem aula', 'não é dia letivo');
select tst.falha(format('select public.registrar_justificativa(%L, ''2027-03-18'', ''doenca'')', :'aluno_pedro'),
  'não justifica falta de outra criança', 'não pode');
select tst.falha(format('select public.analisar_justificativa(%L, true)', :'just_maria'), 'família não aceita a própria justificativa', 'Só a coordenação');
select tst.falha(format('select public.salvar_chamada(%L, ''2027-03-17'', ''{}'')', :'turma_pre2'), 'família não faz chamada', 'não pode');
reset role;

\echo '--- Frequência: gestão analisa'
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a4', false);
select public.analisar_justificativa(:'just_maria', true);
select tst.ok((select justificadas from public.vw_frequencia_aluno where aluno_id = :'aluno_maria') = 1, 'secretaria aceita a justificativa');
select tst.ok((select percentual from public.vw_frequencia_aluno where aluno_id = :'aluno_maria') = 0,
  'falta justificada continua contando como ausência');
select tst.falha(format('select public.analisar_justificativa(%L, false)', :'just_maria'), 'não analisa duas vezes', 'já foi analisada');
select public.registrar_justificativa(:'aluno_maria', '2027-03-15', 'doenca', 'Atestado entregue na secretaria') as just_sec \gset
select tst.ok((select status from public.justificativas_falta where id = :'just_sec') = 'aceita', 'justificativa da secretaria já entra aceita');
select tst.ok(tst.linhas('insert into public.calendario_dias (ano_letivo_id, data, tipo, descricao) select id, ''2027-03-19'', ''sem_aula'', ''Formação de professores'' from public.anos_letivos where ativo') = 1,
  'secretaria marca dia sem aula');
select tst.ok(not public.e_dia_letivo('2027-03-19'), 'dia sem aula deixa de ser letivo');
reset role;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a5', false);
select tst.ok(tst.linhas('delete from public.calendario_dias') = 0, 'professora não mexe no calendário');
reset role;
update public.anos_letivos set inicio = null, fim = null where ativo;
reset app.hoje_simulado;
reset app.agora_simulada;

-- =====================================================================
\echo '--- Site e notícias'
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a4', false);
select tst.ok(tst.linhas('insert into public.publicacoes (tipo, titulo, slug, resumo) values (''noticia'', ''Rascunho da secretaria'', ''rascunho-secretaria'', ''Resumo do rascunho'')') = 1,
  'secretaria salva rascunho');
select tst.falha('insert into public.publicacoes (tipo, titulo, slug, resumo, status) values (''noticia'', ''Publicada pela secretaria'', ''pub-secretaria'', ''Resumo'', ''publicada'')',
  'secretaria não publica', 'row-level security');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a3', false);
insert into public.publicacoes (tipo, titulo, slug, resumo, status) values ('noticia', 'Notícia pública', 'noticia-publica', 'Para todos', 'publicada');
insert into public.publicacoes (tipo, titulo, slug, resumo, status, visibilidade) values ('comunicado', 'Aviso às famílias', 'aviso-familias', 'Só famílias', 'publicada', 'familias');
insert into public.publicacoes (tipo, titulo, slug, resumo, status, visibilidade, turma_id) values ('comunicado', 'Aviso do 2º Período', 'aviso-pre2', 'Só a turma', 'publicada', 'turma', :'turma_pre2');
insert into public.publicacoes (tipo, titulo, slug, resumo, status, publicar_em) values ('noticia', 'Agendada', 'agendada', 'Amanhã', 'publicada', now() + interval '1 day');
select tst.falha('insert into public.publicacoes (tipo, titulo, slug, resumo, status) values (''evento'', ''Evento sem data'', ''evento-sem-data'', ''x x x'', ''publicada'')',
  'evento precisa de data', 'check');
select tst.ok((select publicar_em is not null from public.publicacoes where slug = 'noticia-publica'), 'publicar sem data vale agora');
select tst.ok(tst.conta('select * from public.publicacoes') = 5, 'coordenação vê tudo, inclusive rascunho e agendada');
reset role;

set role anon;
select tst.ok(tst.conta('select * from public.publicacoes') = 1, 'visitante sem login vê só a notícia pública já publicada');
select tst.falha('select * from public.pedidos_visita', 'visitante não lê pedidos de visita', 'permission denied');
select public.registrar_interesse('Maria Visitante', '(37) 99999-0000', '4 anos', true);
select tst.falha('select public.registrar_interesse(''Maria Visitante'', ''37999990000'', null, false)', 'pede consentimento', 'autorização');
select tst.falha('select public.registrar_interesse(''Ana'', ''123'', null, true)', 'pede telefone com DDD', 'DDD');
select tst.falha('insert into public.publicacoes (tipo, titulo, slug, resumo) values (''noticia'', ''Invasor'', ''invasor'', ''x x x'')',
  'visitante não publica');
reset role;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a8', false);
select tst.ok(tst.conta('select * from public.publicacoes') = 3, 'mãe vê a pública, a das famílias e a da turma do filho');
select tst.ok(tst.linhas('update public.publicacoes set titulo = ''Mudado''') = 0, 'família não altera publicações');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a9', false);
select tst.ok(tst.conta('select * from public.publicacoes') = 2, 'pai de aluno sem turma não vê o aviso do 2º Período');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a6', false);
select tst.ok(tst.conta('select * from public.publicacoes') = 2, 'professor do 1º Período não vê o aviso do 2º Período');
select tst.ok(tst.conta('select * from public.pedidos_visita') = 0, 'professor não lê pedidos de visita');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a4', false);
select tst.ok(tst.conta('select * from public.pedidos_visita') = 1, 'secretaria lê o pedido de visita');
select tst.ok(tst.linhas('delete from public.publicacoes') = 0, 'secretaria não apaga publicações');
reset role;

\echo '--- Turmas e documentos de 2027'
select tst.ok((select string_agg(nome, ',' order by ordem) from public.etapas) = 'Maternal II,Maternal III,1º Período,2º Período', 'quatro etapas, na ordem');
select tst.ok((select string_agg(idade_referencia::text, ',' order by ordem) from public.etapas) = '2,3,4,5', 'idades de 2 a 5 anos');
select tst.ok((select count(*) from public.tipos_documento where obrigatorio) = 5, 'cinco documentos obrigatórios, como na lista da escola');
select tst.ok(not exists (select 1 from public.tipos_documento where nome in ('Foto 3x4', 'Declaração de transferência (se veio de outra escola)')), 'foto 3x4 e declaração de transferência saíram');
select tst.ok(exists (select 1 from public.tipos_documento where nome = 'Carteirinha do convênio ou Cartão SUS' and obrigatorio), 'convênio ou Cartão SUS é obrigatório');
select tst.ok(exists (select 1 from public.tipos_documento where nome = 'CPF do aluno (se houver)' and not obrigatorio), 'CPF do aluno só se houver');

\echo '--- Calendário no site'
set role anon;
select tst.ok((public.calendario_publico() ->> 'ano')::int = 2027, 'visitante vê o ano do calendário');
select tst.ok(jsonb_typeof(public.calendario_publico() -> 'dias') = 'array', 'visitante vê as datas do calendário');
select tst.falha('select * from public.calendario_dias', 'visitante não lê a tabela do calendário direto', 'permission denied');
select tst.falha('select * from public.frequencias', 'visitante não lê frequência', 'permission denied');
reset role;

\echo '--- Coordenação com as funções da secretaria (chave ligada por padrão)'
select tst.ok((select coordenacao_faz_secretaria from public.escola), 'chave vem ligada');
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a3', false);
select public.criar_matricula(jsonb_build_object(
  'aluno', jsonb_build_object('nome', 'Teo Coordenacao', 'data_nascimento', '2024-02-10'),
  'responsaveis', jsonb_build_array(jsonb_build_object('nome', 'Rita Coordenacao', 'cpf', '12312312399',
    'parentesco', 'Mãe', 'filiacao', 'mae', 'responsavel_legal', true, 'responsavel_financeiro', true)),
  'matricula', jsonb_build_object('etapa_id', (select id from public.etapas where nome = 'Maternal II'), 'turno_pretendido', 'manha')
)) as mat_coord \gset
select tst.ok((select status from public.matriculas where id = :'mat_coord') = 'em_analise', 'coordenação faz matrícula');
select tst.ok(tst.linhas(format($q$update public.documentos_entregues set status = 'entregue', conferido_por = auth.uid(), conferido_em = now()
  where matricula_id = %L$q$, :'mat_coord')) = 8, 'coordenação marca os documentos');
select tst.ok((public.mudar_status_matricula(:'mat_coord', 'aguardando_aprovacao')).status = 'aguardando_aprovacao', 'coordenação envia para a direção');
select tst.falha(format('select public.mudar_status_matricula(%L, ''matriculado'')', :'mat_coord'),
  'coordenação continua sem aprovar matrícula', 'não permitida');
select tst.ok(tst.linhas('update public.escola set coordenacao_faz_secretaria = false') = 0, 'coordenação não desliga a chave');

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a2', false);
select tst.ok(tst.linhas('update public.escola set coordenacao_faz_secretaria = false') = 1, 'direção desliga a chave');

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a3', false);
select tst.falha($q$select public.criar_matricula(jsonb_build_object(
  'aluno', jsonb_build_object('nome', 'Outra Coordenacao', 'data_nascimento', '2024-03-10'),
  'responsaveis', '[]'::jsonb, 'matricula', jsonb_build_object('etapa_id', (select id from public.etapas limit 1), 'turno_pretendido', 'manha')))$q$,
  'chave desligada: coordenação não faz matrícula', 'secretaria');
select tst.ok(tst.conta('select * from public.alunos') > 0, 'chave desligada: coordenação continua vendo os alunos');

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a4', false);
select tst.ok(public.tem_papel('secretaria'), 'secretaria segue com o próprio perfil');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a5', false);
select tst.ok(not public.tem_papel('secretaria'), 'professora não ganha funções da secretaria');
reset role;
update public.escola set coordenacao_faz_secretaria = true;

\echo '=== TODOS OS TESTES PASSARAM ==='
