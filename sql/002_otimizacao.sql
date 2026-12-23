-- Otimização do banco com base na lógica atual do sistema.
--
-- Como aplicar: Supabase → SQL Editor → colar este arquivo inteiro → Run.
-- Aplique DEPOIS do 001_salvar_com_itens.sql. Roda numa única transação:
-- se algo falhar (por exemplo, um dado fora das regras abaixo), nada muda.
-- Pode ser executado mais de uma vez. Também deve ser reaplicado depois de
-- restaurar um backup antigo, que traz a estrutura anterior a este arquivo.

BEGIN;

-- ── 1. Datas dos pedidos como "date" (antes eram texto) ──
-- O Balanço e os Relatórios filtram por data_recebimento; com o tipo date o
-- banco valida a data e compara por data, não por texto. A API continua
-- devolvendo "AAAA-MM-DD", então as telas não mudam.
ALTER TABLE public.pedidos
  ALTER COLUMN data_pedido      TYPE date USING NULLIF(trim(data_pedido::text), '')::date,
  ALTER COLUMN data_recebimento TYPE date USING NULLIF(trim(data_recebimento::text), '')::date;

-- ── 2. Índices nas chaves estrangeiras (junções e exclusões em cascata) ──
CREATE INDEX IF NOT EXISTS produtos_id_insumo_idx              ON public.produtos (id_insumo);
CREATE INDEX IF NOT EXISTS insumo_fornecedor_id_insumo_idx     ON public.insumo_fornecedor (id_insumo);
CREATE INDEX IF NOT EXISTS insumo_fornecedor_id_fornecedor_idx ON public.insumo_fornecedor (id_fornecedor);
CREATE INDEX IF NOT EXISTS pedidos_id_cliente_idx              ON public.pedidos (id_cliente);
CREATE INDEX IF NOT EXISTS produto_pedido_id_pedido_idx        ON public.produto_pedido (id_pedido);
CREATE INDEX IF NOT EXISTS produto_pedido_id_produto_idx       ON public.produto_pedido (id_produto);
CREATE INDEX IF NOT EXISTS compras_id_fornecedor_idx           ON public.compras (id_fornecedor);
CREATE INDEX IF NOT EXISTS compra_insumo_id_compra_idx         ON public.compra_insumo (id_compra);
CREATE INDEX IF NOT EXISTS compra_insumo_id_insumo_idx         ON public.compra_insumo (id_insumo);
CREATE INDEX IF NOT EXISTS kanban_cards_id_responsavel_idx     ON public.kanban_cards (id_responsavel);

-- ── 3. Índices dos filtros mais usados ──
-- Faturamento do mês: status = 'Finalizado' e data_recebimento no período contábil
CREATE INDEX IF NOT EXISTS pedidos_status_recebimento_idx ON public.pedidos (status, data_recebimento);
-- Compras e aportes por período (Balanço)
CREATE INDEX IF NOT EXISTS compras_data_compra_idx ON public.compras (data_compra);
CREATE INDEX IF NOT EXISTS aportes_data_aporte_idx ON public.aportes (data_aporte);
-- Kanban: cartões de cada coluna em ordem
CREATE INDEX IF NOT EXISTS kanban_cards_status_ordem_idx ON public.kanban_cards (status, ordem);

-- ── 4. Exclusão em cascata dos itens ──
-- Apagar um pedido, uma compra, um insumo ou um fornecedor leva junto os
-- itens/vínculos dele numa única operação (antes eram duas chamadas).
ALTER TABLE public.produto_pedido DROP CONSTRAINT IF EXISTS produto_pedido_id_pedido_fkey;
ALTER TABLE public.produto_pedido ADD CONSTRAINT produto_pedido_id_pedido_fkey
  FOREIGN KEY (id_pedido) REFERENCES public.pedidos(id_pedido) ON DELETE CASCADE;
ALTER TABLE public.insumo_fornecedor DROP CONSTRAINT IF EXISTS insumo_fornecedor_id_insumo_fkey;
ALTER TABLE public.insumo_fornecedor ADD CONSTRAINT insumo_fornecedor_id_insumo_fkey
  FOREIGN KEY (id_insumo) REFERENCES public.insumos(id_insumo) ON DELETE CASCADE;
ALTER TABLE public.insumo_fornecedor DROP CONSTRAINT IF EXISTS insumo_fornecedor_id_fornecedor_fkey;
ALTER TABLE public.insumo_fornecedor ADD CONSTRAINT insumo_fornecedor_id_fornecedor_fkey
  FOREIGN KEY (id_fornecedor) REFERENCES public.fornecedores(id_fornecedor) ON DELETE CASCADE;
-- compra_insumo → compras já era ON DELETE CASCADE.
-- Continuam protegidos (não apagam se estiverem em uso): clientes com pedidos,
-- produtos vendidos, insumos comprados ou usados em produtos, fornecedores com compras.

-- ── 5. Valores válidos (os mesmos que as telas usam) ──
ALTER TABLE public.pedidos DROP CONSTRAINT IF EXISTS pedidos_status_check;
ALTER TABLE public.pedidos ADD CONSTRAINT pedidos_status_check
  CHECK (status IN ('Pendente', 'A receber', 'Finalizado', 'Cancelado'));
ALTER TABLE public.pedidos DROP CONSTRAINT IF EXISTS pedidos_valor_check;
ALTER TABLE public.pedidos ADD CONSTRAINT pedidos_valor_check CHECK (valor >= 0);

ALTER TABLE public.kanban_cards DROP CONSTRAINT IF EXISTS kanban_cards_status_check;
ALTER TABLE public.kanban_cards ADD CONSTRAINT kanban_cards_status_check
  CHECK (status IN ('Novo', 'A fazer', 'Fazendo', 'Bloqueado', 'Finalizado'));
ALTER TABLE public.kanban_cards DROP CONSTRAINT IF EXISTS kanban_cards_prioridade_check;
ALTER TABLE public.kanban_cards ADD CONSTRAINT kanban_cards_prioridade_check
  CHECK (prioridade IN ('baixa', 'media', 'alta', 'urgente'));
ALTER TABLE public.kanban_cards DROP CONSTRAINT IF EXISTS kanban_cards_horas_check;
ALTER TABLE public.kanban_cards ADD CONSTRAINT kanban_cards_horas_check CHECK (horas_estimadas >= 0);

ALTER TABLE public.aportes DROP CONSTRAINT IF EXISTS aportes_tipo_check;
ALTER TABLE public.aportes ADD CONSTRAINT aportes_tipo_check CHECK (tipo IN ('manual', 'lucro'));

ALTER TABLE public.produto_pedido DROP CONSTRAINT IF EXISTS produto_pedido_valores_check;
ALTER TABLE public.produto_pedido ADD CONSTRAINT produto_pedido_valores_check
  CHECK (quantidade >= 0 AND preco_unitario >= 0 AND preco_total >= 0);
ALTER TABLE public.compra_insumo DROP CONSTRAINT IF EXISTS compra_insumo_valores_check;
ALTER TABLE public.compra_insumo ADD CONSTRAINT compra_insumo_valores_check
  CHECK (quantidade >= 0 AND preco_unitario >= 0 AND preco_total >= 0);
ALTER TABLE public.compras DROP CONSTRAINT IF EXISTS compras_transporte_check;
ALTER TABLE public.compras ADD CONSTRAINT compras_transporte_check CHECK (valor_transporte >= 0);
ALTER TABLE public.produtos DROP CONSTRAINT IF EXISTS produtos_valores_check;
ALTER TABLE public.produtos ADD CONSTRAINT produtos_valores_check CHECK (preco_unitario >= 0 AND custo >= 0);
ALTER TABLE public.insumo_fornecedor DROP CONSTRAINT IF EXISTS insumo_fornecedor_valores_check;
ALTER TABLE public.insumo_fornecedor ADD CONSTRAINT insumo_fornecedor_valores_check CHECK (preco >= 0 AND quantidade >= 0);

-- Percentuais de 0 a 100; valores em R$ não negativos
ALTER TABLE public.custos_fixos DROP CONSTRAINT IF EXISTS custos_fixos_valor_check;
ALTER TABLE public.custos_fixos ADD CONSTRAINT custos_fixos_valor_check CHECK (valor >= 0);
ALTER TABLE public.custos_variaveis DROP CONSTRAINT IF EXISTS custos_variaveis_valor_check;
ALTER TABLE public.custos_variaveis ADD CONSTRAINT custos_variaveis_valor_check CHECK (valor >= 0 AND valor <= 100);
ALTER TABLE public.parametros_financeiros DROP CONSTRAINT IF EXISTS parametros_valores_check;
ALTER TABLE public.parametros_financeiros ADD CONSTRAINT parametros_valores_check
  CHECK (faturamento_base >= 0
         AND taxa_reinvestimento >= 0 AND taxa_reinvestimento <= 100
         AND margem_lucro_desejada >= 0 AND margem_lucro_desejada <= 100);

-- ── 6. Acesso: usuário não logado (anon) não chega nas tabelas ──
-- O RLS já bloqueava; aqui também se retira a permissão, como segunda barreira.
-- O login usa a API de autenticação, que não depende disto.
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM anon;

COMMIT;

-- Atualiza as estatísticas usadas pelo planejador de consultas
ANALYZE public.pedidos, public.produto_pedido, public.compras, public.compra_insumo,
        public.produtos, public.insumos, public.insumo_fornecedor, public.aportes, public.kanban_cards;

-- Avisa a API para reconhecer as mudanças imediatamente
NOTIFY pgrst, 'reload schema';
