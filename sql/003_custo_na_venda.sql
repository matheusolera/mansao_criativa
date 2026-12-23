-- Guarda em cada item do pedido o custo do produto no momento da venda.
-- Assim, mudar o custo de um produto não altera o lucro das vendas já feitas.
--
-- Como aplicar: Supabase → SQL Editor → colar este arquivo inteiro → Run.
-- Aplique depois do 001 e do 002. Pode ser executado mais de uma vez. Se o 001
-- for executado de novo, execute este em seguida (ele substitui salvar_pedido).

BEGIN;

-- Nulo = o produto ainda não tinha custo preenchido (0 ou o marcador 0,01)
ALTER TABLE public.produto_pedido ADD COLUMN IF NOT EXISTS custo_unitario float8;
ALTER TABLE public.produto_pedido DROP CONSTRAINT IF EXISTS produto_pedido_custo_check;
ALTER TABLE public.produto_pedido ADD CONSTRAINT produto_pedido_custo_check CHECK (custo_unitario >= 0);

-- Item novo: copia o custo atual do produto
CREATE OR REPLACE FUNCTION public.guardar_custo_do_item()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = '' AS $$
BEGIN
  IF NEW.custo_unitario IS NULL THEN
    SELECT p.custo INTO NEW.custo_unitario FROM public.produtos p
    WHERE p.id_produto = NEW.id_produto AND p.custo > 0.01;
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS guardar_custo_do_item ON public.produto_pedido;
CREATE TRIGGER guardar_custo_do_item BEFORE INSERT ON public.produto_pedido
  FOR EACH ROW EXECUTE FUNCTION public.guardar_custo_do_item();

-- Produto que ganhou custo: completa só os itens que ainda esperavam por ele
CREATE OR REPLACE FUNCTION public.completar_custo_dos_itens()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = '' AS $$
BEGIN
  UPDATE public.produto_pedido SET custo_unitario = NEW.custo
  WHERE id_produto = NEW.id_produto AND custo_unitario IS NULL;
  RETURN NULL;
END $$;
DROP TRIGGER IF EXISTS completar_custo_dos_itens ON public.produtos;
CREATE TRIGGER completar_custo_dos_itens AFTER UPDATE OF custo ON public.produtos
  FOR EACH ROW WHEN (NEW.custo > 0.01) EXECUTE FUNCTION public.completar_custo_dos_itens();

-- Itens que já existiam: recebem o custo atual, o melhor dado disponível
UPDATE public.produto_pedido i SET custo_unitario = p.custo
FROM public.produtos p
WHERE p.id_produto = i.id_produto AND i.custo_unitario IS NULL AND p.custo > 0.01;

-- Editar um pedido regrava os itens; os que continuam mantêm o custo guardado
CREATE OR REPLACE FUNCTION public.salvar_pedido(p_id bigint, p_dados jsonb, p_itens jsonb)
RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER SET search_path = '' AS $$
DECLARE v_id bigint := p_id; v_custos jsonb;
BEGIN
  IF v_id IS NULL THEN
    INSERT INTO public.pedidos (id_cliente, forma_pagamento, status, valor, data_pedido, data_recebimento)
    SELECT d.id_cliente, d.forma_pagamento, d.status, d.valor, d.data_pedido, d.data_recebimento
    FROM jsonb_to_record(p_dados) AS d(id_cliente bigint, forma_pagamento text, status text,
                                       valor float8, data_pedido date, data_recebimento date)
    RETURNING id_pedido INTO v_id;
  ELSE
    UPDATE public.pedidos p
    SET id_cliente = d.id_cliente, forma_pagamento = d.forma_pagamento, status = d.status,
        valor = d.valor, data_pedido = d.data_pedido, data_recebimento = d.data_recebimento
    FROM jsonb_to_record(p_dados) AS d(id_cliente bigint, forma_pagamento text, status text,
                                       valor float8, data_pedido date, data_recebimento date)
    WHERE p.id_pedido = v_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pedido #% não encontrado.', v_id; END IF;
    SELECT jsonb_object_agg(c.id_produto, c.custo_unitario) INTO v_custos
    FROM (SELECT DISTINCT ON (id_produto) id_produto, custo_unitario FROM public.produto_pedido
          WHERE id_pedido = v_id AND id_produto IS NOT NULL AND custo_unitario IS NOT NULL
          ORDER BY id_produto, id_produto_pedido) c;
    DELETE FROM public.produto_pedido WHERE id_pedido = v_id;
  END IF;

  INSERT INTO public.produto_pedido (id_pedido, id_produto, quantidade, preco_unitario, preco_total, custo_unitario)
  SELECT v_id, i.id_produto, i.quantidade, i.preco_unitario, i.preco_total, (v_custos ->> i.id_produto::text)::float8
  FROM jsonb_to_recordset(p_itens) AS i(id_produto bigint, quantidade bigint, preco_unitario float8, preco_total float8);
  RETURN v_id;
END $$;

REVOKE EXECUTE ON FUNCTION public.salvar_pedido(bigint, jsonb, jsonb), public.guardar_custo_do_item(),
                           public.completar_custo_dos_itens() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.salvar_pedido(bigint, jsonb, jsonb) TO authenticated;

COMMIT;

-- Avisa a API para reconhecer a coluna nova imediatamente
NOTIFY pgrst, 'reload schema';
