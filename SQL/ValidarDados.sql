-- =====================================================================
-- Consultas de apoio às correções do Capítulo 4 (esquema sfa)
-- Rode no pgAdmin4 e me envie os resultados (print ou texto).
-- Nomes de colunas conforme a Figura 9; ajuste se algum diferir.
-- =====================================================================


-- ---------------------------------------------------------------------
-- 1) Cobertura do custo mensal por modalidade
--    (quantas unidades informaram, quantas ficaram com -1, e zeros)
-- ---------------------------------------------------------------------
SELECT ds_modalidade,
       COUNT(*)                                          AS total_unidades,
       COUNT(*) FILTER (WHERE vl_custo_mensal >= 0)      AS com_custo_informado,
       COUNT(*) FILTER (WHERE vl_custo_mensal = -1)      AS sem_custo_informado,
       COUNT(*) FILTER (WHERE vl_custo_mensal = 0)       AS custo_igual_a_zero,
       ROUND(100.0 * COUNT(*) FILTER (WHERE vl_custo_mensal = -1) / COUNT(*), 1) AS pct_sem_custo
FROM sfa.fato_unidades
GROUP BY ds_modalidade
ORDER BY ds_modalidade;


-- ---------------------------------------------------------------------
-- 2) Distribuição do custo mensal por modalidade (somente valores >= 0)
--    Preenche o "comparativo de custo médio por modalidade", que hoje
--    está no texto sem números. Compare média x mediana: se a média for
--    muito maior que a mediana, há valores extremos.
-- ---------------------------------------------------------------------
SELECT ds_modalidade,
       COUNT(*)                                                         AS n,
       MIN(vl_custo_mensal)                                             AS minimo,
       PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY vl_custo_mensal)    AS p25,
       PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY vl_custo_mensal)    AS mediana,
       PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY vl_custo_mensal)    AS p75,
       PERCENTILE_CONT(0.99) WITHIN GROUP (ORDER BY vl_custo_mensal)    AS p99,
       MAX(vl_custo_mensal)                                             AS maximo,
       ROUND(AVG(vl_custo_mensal), 2)                                   AS media,
       SUM(vl_custo_mensal)                                             AS soma
FROM sfa.fato_unidades
WHERE vl_custo_mensal >= 0
GROUP BY ds_modalidade
ORDER BY ds_modalidade;


-- ---------------------------------------------------------------------
-- 3) As 20 maiores declarações de custo (candidatas a outlier / erro de
--    preenchimento, por exemplo valor anual ou acumulado informado como mensal)
-- ---------------------------------------------------------------------
SELECT u.nm_unidade, u.ds_modalidade, g.nm_municipio, g.sg_uf,
       u.vl_custo_mensal, u.nu_capacidade, u.nu_acolhidos_atual
FROM sfa.fato_unidades u
JOIN sfa.dim_geografia g ON g.sk_geografia = u.sk_geografia
WHERE u.vl_custo_mensal >= 0
ORDER BY u.vl_custo_mensal DESC
LIMIT 20;


-- ---------------------------------------------------------------------
-- 4) Concentração: quanto do total vem das 10 maiores declarações
-- ---------------------------------------------------------------------
WITH v AS (
  SELECT vl_custo_mensal,
         ROW_NUMBER() OVER (ORDER BY vl_custo_mensal DESC) AS rn
  FROM sfa.fato_unidades
  WHERE vl_custo_mensal >= 0
)
SELECT SUM(vl_custo_mensal)                                  AS total_declarado,
       SUM(vl_custo_mensal) FILTER (WHERE rn <= 10)          AS soma_top10,
       ROUND(100.0 * SUM(vl_custo_mensal) FILTER (WHERE rn <= 10)
             / SUM(vl_custo_mensal), 2)                      AS pct_top10
FROM v;


-- ---------------------------------------------------------------------
-- 5) Custo declarado por acolhido, por modalidade
--    (apenas unidades com custo e número de acolhidos válidos)
-- ---------------------------------------------------------------------
SELECT ds_modalidade,
       COUNT(*)                                                AS unidades,
       SUM(vl_custo_mensal)                                    AS custo_declarado,
       SUM(nu_acolhidos_atual)                                 AS acolhidos,
       ROUND(SUM(vl_custo_mensal) / NULLIF(SUM(nu_acolhidos_atual), 0), 2) AS custo_por_acolhido
FROM sfa.fato_unidades
WHERE vl_custo_mensal >= 0
  AND nu_acolhidos_atual >= 0
GROUP BY ds_modalidade
ORDER BY ds_modalidade;


-- ---------------------------------------------------------------------
-- 6) Desempenho das materialized views (antes x depois)
--    Passo a passo:
--    a) pegue a definição de uma view temática (as de unpivot são as
--       candidatas a ter ganho real):
-- ---------------------------------------------------------------------
SELECT pg_get_viewdef('sfa.vw_fato_acolhimento_idade'::regclass, true);

--    b) meça a leitura da view materializada (rode 5 vezes e anote o
--       "Execution Time" de cada uma; use a mediana):
EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM sfa.vw_fato_acolhimento_idade;

--    c) meça a mesma consulta SEM a view: cole aqui a definição obtida em (a)
--       e rode 5 vezes:
explain (analyze, buffers)
select
    -- 0. Chaves Estruturais
    fa.pk_acolhimento,
    fa.sk_tempo,
    fa.sk_geografia,
    fa.sk_gestao,
    
    -- 1. Colunas Temáticas (Geradas pelo Unpivot duplo: Sexo e Idade)
    idade.sexo,
    idade.faixa_etaria,
    idade.quantidade,

    -- 2. Atributos da Dimensão Tempo
    t.dt_referencia,
    
    -- 3. Atributos da Dimensão Geografia
    g.cod_ibge,
    g.nm_uf,
    g.nm_municipio,
    g.sg_uf,
    g.nm_regiao,
	g.latitude,
	g.longitude,
    
    -- 4. Atributos da Dimensão Gestão
    ges.ds_tipo_gestao
from sfa.fato_acolhimento fa
inner join sfa.dim_tempo t on fa.sk_tempo = t.sk_tempo
inner join sfa.dim_geografia g on fa.sk_geografia = g.sk_geografia
inner join sfa.dim_gestao ges on fa.sk_gestao = ges.sk_gestao
-- O Motor do Unpivot: Multiplica as linhas e categoriza por sexo e faixa etária
cross join lateral (
    values 
        -- Bloco Masculino
        ('Masculino', '0 a 2 anos', fa.nu_masc_0a2),
        ('Masculino', '3 a 5 anos', fa.nu_masc_3a5),
        ('Masculino', '6 a 11 anos', fa.nu_masc_6a11),
        ('Masculino', '12 a 13 anos', fa.nu_masc_12a13),
        ('Masculino', '14 a 15 anos', fa.nu_masc_14a15),
        ('Masculino', '16 a 17 anos', fa.nu_masc_16a17),
        ('Masculino', '18 anos ou mais', fa.nu_masc_18mais),
        
        -- Bloco Feminino
        ('Feminino', '0 a 2 anos', fa.nu_fem_0a2),
        ('Feminino', '3 a 5 anos', fa.nu_fem_3a5),
        ('Feminino', '6 a 11 anos', fa.nu_fem_6a11),
        ('Feminino', '12 a 13 anos', fa.nu_fem_12a13),
        ('Feminino', '14 a 15 anos', fa.nu_fem_14a15),
        ('Feminino', '16 a 17 anos', fa.nu_fem_16a17),
        ('Feminino', '18 anos ou mais', fa.nu_fem_18mais)
) as idade(sexo, faixa_etaria, quantidade)
-- Filtro de otimização
where idade.quantidade > 0;

-- EXPLAIN (ANALYZE, BUFFERS)
-- <definição obtida em (a)>;

--    d) agregação típica de painel, base x view (ajuste os nomes de coluna
--       da view, que já traz a geografia pré-integrada):
EXPLAIN (ANALYZE, BUFFERS)
SELECT g.sg_uf, u.ds_modalidade,
       COUNT(*) AS unidades,
       SUM(NULLIF(u.vl_custo_mensal, -1)) AS custo
FROM sfa.fato_unidades u
JOIN sfa.dim_geografia g ON g.sk_geografia = u.sk_geografia
GROUP BY g.sg_uf, u.ds_modalidade;

EXPLAIN (ANALYZE, BUFFERS)
SELECT sg_uf, ds_modalidade,
       COUNT(*) AS unidades,
       SUM(NULLIF(vl_custo_mensal, -1)) AS custo
FROM sfa.vw_fato_unidades
GROUP BY sg_uf, ds_modalidade;

--    ATENÇÃO: com ~3.500 linhas, o PostgreSQL costuma responder em
--    milissegundos mesmo sem view, e a diferença pode ser pequena. Se for
--    esse o caso, o texto deve dizer que a view serviu principalmente para
--    isolar regras de negócio (unpivot, descarte do -1) e simplificar o
--    consumo pelo Superset, e não prometer ganho de desempenho. As views
--    de unpivot (~100 colunas) são onde o ganho tende a aparecer.


-- ---------------------------------------------------------------------
-- 7) Diferença 670 -> 643 em fato_acolhimento (27 unidades)
--    Como todas as 670 unidades de Família Acolhedora estão em
--    fato_unidades (2046 + 752 + 670 + 34 = 3502), a perda NÃO ocorreu
--    na validação geográfica. Ela ocorreu no fluxo da fato_acolhimento.
--    Como investigar (não dá para fazer só com SQL no DW, porque a
--    fato_acolhimento não guarda a chave da unidade):
--    1. No PDI, abra a transformação da fato_acolhimento (Figura 7) e veja
--       quais campos o passo "FL - Filtra Entrada de Linhas Nulas" testa.
--    2. No CSV "Dados Gerais", conte as linhas em que esses campos estão
--       vazios. O esperado é 27.
--    3. Com o motivo em mãos, me diga e eu redijo o parágrafo.
--    Para conferir o total carregado:
-- ---------------------------------------------------------------------
SELECT COUNT(*) AS linhas_fato_acolhimento FROM sfa.fato_acolhimento;


-- =====================================================================
-- CONSULTAS ADICIONAIS (passo 1b): conferir o dicionário do Apêndice A
-- contra o banco real
-- =====================================================================

-- ---------------------------------------------------------------------
-- 8) Colunas reais de cada tabela. Exporte o resultado (CSV ou print)
--    e me envie: eu comparo com o Apêndice A e aponto o que falta, o que
--    sobra e o que tem nome diferente (ex.: data_implantacao x
--    ano_implantacao, ds_modalidade ausente do dicionário).
-- ---------------------------------------------------------------------
SELECT table_name, ordinal_position, column_name, data_type
FROM information_schema.columns
WHERE table_schema = 'sfa'
  AND table_name IN ('dim_geografia','dim_gestao','dim_tempo',
                     'fato_unidades','fato_acolhimento','fato_equipe','fato_familias')
ORDER BY table_name, ordinal_position;


-- ---------------------------------------------------------------------
-- 9) O que há de fato em nm_uf e sg_uf?
--    O Apêndice descreve nm_uf como "código numérico", mas o prefixo
--    nm_ sugere "nome". Veja quais valores existem.
-- ---------------------------------------------------------------------
SELECT DISTINCT nm_uf, sg_uf
FROM sfa.dim_geografia
ORDER BY sg_uf
LIMIT 40;


-- ---------------------------------------------------------------------
-- 10) POSSÍVEL ERRO NO ETL: acolhidos masculinos 18+ (q20_1_7) x
--     femininos 18+ (q20_2_7). O Quadro 11 do Apêndice lista q20_2_7
--     nas DUAS linhas. Se for só erro de digitação no apêndice, os dois
--     somatórios serão diferentes. Se o ETL realmente leu q20_2_7 para
--     o masculino, os valores serão idênticos linha a linha.
-- ---------------------------------------------------------------------
SELECT SUM(NULLIF(nu_masc_18mais, -1)) AS masc_18mais,
       SUM(NULLIF(nu_fem_18mais,  -1)) AS fem_18mais,
       COUNT(*) FILTER (WHERE nu_masc_18mais = nu_fem_18mais
                          AND nu_masc_18mais > 0)  AS linhas_masc_igual_fem
FROM sfa.fato_acolhimento;


-- ---------------------------------------------------------------------
-- 11) Os totais por sexo batem com a soma das faixas etárias, e o total
--     de acolhidos bate com masculino + feminino? Divergências são
--     inconsistências de preenchimento na fonte (ou erro de mapeamento)
--     e podem entrar como achado de qualidade de dados no Capítulo 4.
-- ---------------------------------------------------------------------
WITH t AS (
  SELECT nu_acolhidos_atual, nu_masc_total, nu_fem_total,
         COALESCE(NULLIF(nu_masc_0a2,-1),0)   + COALESCE(NULLIF(nu_masc_3a5,-1),0)
       + COALESCE(NULLIF(nu_masc_6a11,-1),0)  + COALESCE(NULLIF(nu_masc_12a13,-1),0)
       + COALESCE(NULLIF(nu_masc_14a15,-1),0) + COALESCE(NULLIF(nu_masc_16a17,-1),0)
       + COALESCE(NULLIF(nu_masc_18mais,-1),0) AS soma_masc,
         COALESCE(NULLIF(nu_fem_0a2,-1),0)    + COALESCE(NULLIF(nu_fem_3a5,-1),0)
       + COALESCE(NULLIF(nu_fem_6a11,-1),0)   + COALESCE(NULLIF(nu_fem_12a13,-1),0)
       + COALESCE(NULLIF(nu_fem_14a15,-1),0)  + COALESCE(NULLIF(nu_fem_16a17,-1),0)
       + COALESCE(NULLIF(nu_fem_18mais,-1),0)  AS soma_fem
  FROM sfa.fato_acolhimento
)
SELECT COUNT(*) AS linhas,
       COUNT(*) FILTER (WHERE nu_masc_total >= 0 AND nu_masc_total <> soma_masc) AS masc_total_diverge,
       COUNT(*) FILTER (WHERE nu_fem_total  >= 0 AND nu_fem_total  <> soma_fem)  AS fem_total_diverge,
       COUNT(*) FILTER (WHERE nu_acolhidos_atual >= 0
                          AND nu_masc_total >= 0 AND nu_fem_total >= 0
                          AND nu_acolhidos_atual <> nu_masc_total + nu_fem_total) AS total_geral_diverge
FROM t;


-- =====================================================================
-- CONSULTAS ADICIONAIS (passo 1c): investigar o custo mensal
-- =====================================================================

-- ---------------------------------------------------------------------
-- 12) Valores de custo que se repetem (candidatos a "valor de preenchimento",
--     como 999999). Mostra os 20 valores mais repetidos entre os informados.
-- ---------------------------------------------------------------------
SELECT vl_custo_mensal, COUNT(*) AS ocorrencias
FROM sfa.fato_unidades
WHERE vl_custo_mensal >= 0
GROUP BY vl_custo_mensal
HAVING COUNT(*) >= 3
ORDER BY ocorrencias DESC, vl_custo_mensal DESC
LIMIT 20;


-- ---------------------------------------------------------------------
-- 13) Unidades INSTITUCIONAIS com custo acima de R$ 500 mil/mês
--     (o máximo de abrigos e casas-lar ficou em ~R$ 999.980 e R$ 999.999)
-- ---------------------------------------------------------------------
SELECT u.nm_unidade, TRIM(u.ds_modalidade) AS modalidade, g.nm_municipio, g.sg_uf,
       u.vl_custo_mensal, u.nu_capacidade, u.nu_acolhidos_atual
FROM sfa.fato_unidades u
JOIN sfa.dim_geografia g ON g.sk_geografia = u.sk_geografia
WHERE u.vl_custo_mensal >= 500000
  AND TRIM(u.ds_modalidade) NOT ILIKE 'fam%'
ORDER BY u.vl_custo_mensal DESC
LIMIT 30;


-- ---------------------------------------------------------------------
-- 14) O subsídio mensal das famílias acolhedoras sofre do mesmo problema?
--     (se o custo de FA estiver errado por causa de conversão numérica, os
--      outros campos decimais da mesma base podem estar também)
--     Esperado: mínimo e mediana perto de 1 salário mínimo de 2024 (R$ 1.412).
-- ---------------------------------------------------------------------
SELECT COUNT(*)                                              AS n,
       MIN(vl_subsidio_mensal)                               AS minimo,
       PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY vl_subsidio_mensal) AS mediana,
       MAX(vl_subsidio_mensal)                               AS maximo
FROM sfa.fato_unidades
WHERE vl_subsidio_mensal >= 0;


-- ---------------------------------------------------------------------
-- 15) Espaços sobrando em ds_modalidade? Nos prints, "Abrigo institucional"
--     e "Outro" aparecem recuados em relação a "Casa-lar" e "Família
--     Acolhedora", o que sugere um espaço no início.
-- ---------------------------------------------------------------------
SELECT '[' || ds_modalidade || ']' AS valor_entre_colchetes,
       LENGTH(ds_modalidade)       AS tamanho,
       COUNT(*)                    AS linhas
FROM sfa.fato_unidades
GROUP BY ds_modalidade
ORDER BY 1;


-- =====================================================================
-- CONSULTAS ADICIONAIS (passo 1d): o custo da Família Acolhedora
-- Resultados já enviados mostram FA com mediana de R$ 3,1 milhões/mês e
-- R$ 453 mil por acolhido. Hipótese: erro de leitura do decimal no PDI
-- (valor "337167,00" lido como 33716700). Estas consultas testam isso.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 16) Centavos: valores de custo com e sem parte decimal, por modalidade.
--     Se a FA tiver ~100% de valores inteiros e as outras modalidades
--     tiverem boa parte com centavos, a vírgula foi removida na leitura.
-- ---------------------------------------------------------------------
SELECT TRIM(ds_modalidade) AS modalidade,
       COUNT(*)                                                      AS n,
       COUNT(*) FILTER (WHERE vl_custo_mensal <> TRUNC(vl_custo_mensal)) AS com_centavos,
       COUNT(*) FILTER (WHERE vl_custo_mensal =  TRUNC(vl_custo_mensal)) AS sem_centavos,
       COUNT(*) FILTER (WHERE vl_custo_mensal =  TRUNC(vl_custo_mensal)
                          AND MOD(vl_custo_mensal, 100) <> 0)           AS inteiro_nao_multiplo_de_100
FROM sfa.fato_unidades
WHERE vl_custo_mensal >= 0
GROUP BY TRIM(ds_modalidade)
ORDER BY 1;

-- ---------------------------------------------------------------------
-- 17) O subsídio mensal (também só da FA, também decimal) mostra o mesmo
--     sintoma? Esperado se estiver correto: valores perto de R$ 1.412
--     (salário mínimo de 2024). Se vier ~141.200, é o mesmo erro de leitura.
--     (Esta é a consulta 14 com a contagem de centavos.)
-- ---------------------------------------------------------------------
SELECT COUNT(*)                                              AS n,
       MIN(vl_subsidio_mensal)                               AS minimo,
       PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY vl_subsidio_mensal) AS mediana,
       MAX(vl_subsidio_mensal)                               AS maximo,
       COUNT(*) FILTER (WHERE vl_subsidio_mensal <> TRUNC(vl_subsidio_mensal)) AS com_centavos
FROM sfa.fato_unidades
WHERE vl_subsidio_mensal >= 0;

-- ---------------------------------------------------------------------
-- 18) Desempenho: o "ANTES" da view materializada.
--     Você já tem o "depois" (Seq Scan na view: 0,123 ms, 1251 linhas).
--     a) Gere o comando e copie o valor da célula:
-- ---------------------------------------------------------------------
SELECT 'CREATE TEMP VIEW tmp_idade AS ' || definition
FROM pg_matviews
WHERE schemaname = 'sfa' AND matviewname = 'vw_fato_acolhimento_idade';

--     b) Cole e execute o comando copiado (cria uma view comum, só desta sessão).
--     c) Meça 5 vezes cada uma e anote a mediana do "Execution Time"
--        (a 1ª execução costuma ser mais lenta por cache frio):
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM tmp_idade;
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM sfa.vw_fato_acolhimento_idade;

--     d) Uma agregação típica de painel, nas duas versões:
EXPLAIN (ANALYZE, BUFFERS)
SELECT sexo, faixa_etaria, SUM(quantidade) FROM tmp_idade GROUP BY 1, 2;
EXPLAIN (ANALYZE, BUFFERS)
SELECT sexo, faixa_etaria, SUM(quantidade) FROM sfa.vw_fato_acolhimento_idade GROUP BY 1, 2;

-- ---------------------------------------------------------------------
-- 19) Espaços no início de ds_modalidade (os prints mostram "Abrigo
--     institucional" e "Outro" recuados). Veja a consulta 15 acima; se
--     confirmar, a correção é:
-- ---------------------------------------------------------------------
UPDATE sfa.fato_unidades SET ds_modalidade = TRIM(ds_modalidade)
WHERE ds_modalidade <> TRIM(ds_modalidade);
-- -- depois: REFRESH MATERIALIZED VIEW em cada uma das 12 views
-- -- e, no PDI, acrescentar o Trim no passo de padronização de textos,
-- -- senão a próxima carga recria o problema.
-- =====================================================================
-- CONSULTAS ADICIONAIS (passo 2)
-- =====================================================================

-- ---------------------------------------------------------------------
-- 20) Valores extremos nas modalidades institucionais, pelo custo POR
--     ACOLHIDO (mais justo que o valor bruto, porque unidades maiores
--     custam mais). Critério de Tukey: acima de Q3 + 1,5 x (Q3 - Q1).
--     Mostra quantas unidades passam do limite e quanto a soma muda sem
--     elas. Serve para uma análise de sensibilidade; os dados NÃO são
--     alterados no banco.
-- ---------------------------------------------------------------------
WITH base AS (
  SELECT TRIM(ds_modalidade) AS modalidade, nm_unidade, vl_custo_mensal,
         vl_custo_mensal / NULLIF(nu_acolhidos_atual, 0) AS custo_por_acolhido
  FROM sfa.fato_unidades
  WHERE vl_custo_mensal > 0
    AND nu_acolhidos_atual > 0
    AND TRIM(ds_modalidade) NOT ILIKE 'fam%'
), lim AS (
  SELECT modalidade,
         PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY custo_por_acolhido) AS q1,
         PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY custo_por_acolhido) AS mediana,
         PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY custo_por_acolhido) AS q3
  FROM base GROUP BY modalidade
)
SELECT l.modalidade,
       COUNT(*)                                        AS unidades,
       ROUND(l.mediana::numeric, 0)                    AS mediana_custo_por_acolhido,
       ROUND((l.q3 + 1.5 * (l.q3 - l.q1))::numeric, 0) AS limite_superior,
       COUNT(*) FILTER (WHERE b.custo_por_acolhido > l.q3 + 1.5 * (l.q3 - l.q1)) AS acima_do_limite,
       SUM(b.vl_custo_mensal)                          AS soma_total,
       SUM(b.vl_custo_mensal) FILTER (WHERE b.custo_por_acolhido <= l.q3 + 1.5 * (l.q3 - l.q1)) AS soma_sem_extremos
FROM base b JOIN lim l USING (modalidade)
GROUP BY l.modalidade, l.mediana, l.q1, l.q3
ORDER BY l.modalidade;

-- ---------------------------------------------------------------------
-- 21) As 27 unidades que sumiram entre fato_unidades (670 FA) e
--     fato_acolhimento (643). Hipótese: são unidades com número de
--     acolhidos ausente ou igual a zero, barradas pelo filtro de linhas
--     nulas do PDI. Se um dos números abaixo for 27, achou.
-- ---------------------------------------------------------------------
SELECT COUNT(*)                                            AS fa_total,
       COUNT(*) FILTER (WHERE nu_acolhidos_atual IS NULL)  AS acolhidos_null,
       COUNT(*) FILTER (WHERE nu_acolhidos_atual = -1)     AS acolhidos_menos1,
       COUNT(*) FILTER (WHERE nu_acolhidos_atual = 0)      AS acolhidos_zero
FROM sfa.fato_unidades
WHERE TRIM(ds_modalidade) ILIKE 'fam%';
-- Se nenhum bater, abra o passo "FL - Filtra Entrada de Linhas Nulas" da
-- Figura 8 no PDI, veja QUAIS campos ele testa e conte no CSV "Dados Gerais"
-- as linhas em que esses campos estão vazios.

-- ---------------------------------------------------------------------
-- 22) As 27 unidades perdidas (continuação da 21). A consulta 21 mostrou
--     261 unidades FA com ZERO acolhidos, então "zero" sozinho não explica
--     a perda de 27. Estas duas contas mostram se a perda tirou algum
--     acolhido do banco:
--     - Se as duas somas forem iguais, as 27 unidades perdidas tinham
--       zero acolhidos e nenhum dado de acolhido foi perdido.
--     - Se a soma da fato_acolhimento for menor, a diferença é o número
--       de acolhidos que ficaram de fora.
-- ---------------------------------------------------------------------
SELECT (SELECT SUM(nu_acolhidos_atual) FROM sfa.fato_unidades
         WHERE TRIM(ds_modalidade) ILIKE 'fam%')               AS acolhidos_em_fato_unidades,
       (SELECT SUM(nu_acolhidos_atual) FROM sfa.fato_acolhimento) AS acolhidos_em_fato_acolhimento,
       (SELECT COUNT(*) FROM sfa.fato_acolhimento
         WHERE nu_acolhidos_atual = 0)                          
		 AS linhas_com_zero_em_fato_acolhimento;

-- =====================================================================
-- CONSULTAS ADICIONAIS (passo 3)
-- =====================================================================

-- ---------------------------------------------------------------------
-- 23) ONDE as 27 unidades se perderam (a consulta 22 mostrou que elas
--     levam ~339 acolhidos junto). Compara, por município e gestão, o
--     número de unidades FA em fato_unidades com o de linhas em
--     fato_acolhimento. As linhas que aparecem são as que divergem.
-- ---------------------------------------------------------------------
WITH u AS (
  SELECT sk_geografia, sk_gestao, COUNT(*) AS n_unid, SUM(nu_acolhidos_atual) AS acolhidos
  FROM sfa.fato_unidades
  WHERE TRIM(ds_modalidade) ILIKE 'fam%'
  GROUP BY 1, 2
), a AS (
  SELECT sk_geografia, sk_gestao, COUNT(*) AS n_acol, SUM(nu_acolhidos_atual) AS acolhidos
  FROM sfa.fato_acolhimento
  GROUP BY 1, 2
)
SELECT g.nm_municipio, g.sg_uf, u.sk_geografia, u.sk_gestao,
       u.n_unid, COALESCE(a.n_acol, 0) AS n_acolhimento,
       u.acolhidos AS acolhidos_unidades, COALESCE(a.acolhidos, 0) AS acolhidos_acolhimento
FROM u
LEFT JOIN a USING (sk_geografia, sk_gestao)
LEFT JOIN sfa.dim_geografia g ON g.sk_geografia = u.sk_geografia
WHERE u.n_unid <> COALESCE(a.n_acol, 0)
ORDER BY u.n_unid - COALESCE(a.n_acol, 0) DESC, u.acolhidos DESC;

-- ---------------------------------------------------------------------
-- 23b) Alguma unidade FA está no "membro desconhecido" (SK = 0)?
-- ---------------------------------------------------------------------
SELECT COUNT(*) AS unidades_fa,
       COUNT(*) FILTER (WHERE sk_geografia = 0) AS geografia_desconhecida,
       COUNT(*) FILTER (WHERE sk_gestao    = 0) AS gestao_desconhecida,
       COUNT(*) FILTER (WHERE sk_tempo     = 0) AS tempo_desconhecido
FROM sfa.fato_unidades
WHERE TRIM(ds_modalidade) ILIKE 'fam%';

-- ---------------------------------------------------------------------
-- 24) Teste das duas hipóteses sobre o custo da FA (valor em reais x em
--     centavos). Um serviço de Família Acolhedora gasta com subsídio
--     (valor x acolhidos) e mais a equipe e a estrutura. Logo, o custo
--     mensal deveria ser de 1 a ~5 vezes o total de subsídios.
--     Se o RAZAO_DIRETA ficar em centenas e o RAZAO_SE_CENTAVOS em
--     1 a 5, os valores estão em centavos. Se RAZAO_DIRETA já ficar em
--     1 a 5, os valores estão em reais (e então são só implausíveis).
-- ---------------------------------------------------------------------
SELECT COUNT(*) AS n,
       ROUND(PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY razao)::numeric, 1)         AS p25_razao_direta,
       ROUND(PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY razao)::numeric, 1)         AS mediana_razao_direta,
       ROUND(PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY razao)::numeric, 1)         AS p75_razao_direta,
       ROUND(PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY razao / 100)::numeric, 2)   AS mediana_razao_se_centavos
FROM (
  SELECT vl_custo_mensal / (vl_subsidio_mensal * nu_acolhidos_atual) AS razao
  FROM sfa.fato_unidades
  WHERE TRIM(ds_modalidade) ILIKE 'fam%'
    AND vl_custo_mensal > 0
    AND vl_subsidio_mensal > 0
    AND nu_acolhidos_atual > 0
) t;
