-- Gravação "tudo ou nada" de pedidos, compras e insumos com seus itens.
-- Cada função roda em uma única transação: se algo falhar, nada muda no banco.
--
-- Como aplicar: Supabase → SQL Editor → colar este arquivo inteiro → Run.
-- Aplique ANTES de publicar as telas que usam estas funções.
-- Não altera tabelas nem dados existentes e pode ser executado mais de uma vez.
--
-- p_id nulo cria um registro; preenchido, edita e substitui os itens.
-- SECURITY INVOKER: continuam valendo as políticas RLS de quem está logado.

CREATE OR REPLACE FUNCTION public.salvar_pedido(p_id bigint, p_dados jsonb, p_itens jsonb)
RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER SET search_path = '' AS $$
DECLARE v_id bigint := p_id;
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
    DELETE FROM public.produto_pedido WHERE id_pedido = v_id;
  END IF;

  INSERT INTO public.produto_pedido (id_pedido, id_produto, quantidade, preco_unitario, preco_total)
  SELECT v_id, i.id_produto, i.quantidade, i.preco_unitario, i.preco_total
  FROM jsonb_to_recordset(p_itens) AS i(id_produto bigint, quantidade bigint, preco_unitario float8, preco_total float8);
  RETURN v_id;
END $$;

CREATE OR REPLACE FUNCTION public.salvar_compra(p_id bigint, p_dados jsonb, p_itens jsonb)
RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER SET search_path = '' AS $$
DECLARE v_id bigint := p_id;
BEGIN
  IF v_id IS NULL THEN
    INSERT INTO public.compras (id_fornecedor, data_compra, valor_transporte, observacao)
    SELECT d.id_fornecedor, d.data_compra, d.valor_transporte, d.observacao
    FROM jsonb_to_record(p_dados) AS d(id_fornecedor bigint, data_compra date, valor_transporte float8, observacao text)
    RETURNING id_compra INTO v_id;
  ELSE
    UPDATE public.compras c
    SET id_fornecedor = d.id_fornecedor, data_compra = d.data_compra,
        valor_transporte = d.valor_transporte, observacao = d.observacao
    FROM jsonb_to_record(p_dados) AS d(id_fornecedor bigint, data_compra date, valor_transporte float8, observacao text)
    WHERE c.id_compra = v_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Compra #% não encontrada.', v_id; END IF;
    DELETE FROM public.compra_insumo WHERE id_compra = v_id;
  END IF;

  INSERT INTO public.compra_insumo (id_compra, id_insumo, quantidade, preco_unitario, preco_total)
  SELECT v_id, i.id_insumo, i.quantidade, i.preco_unitario, i.preco_total
  FROM jsonb_to_recordset(p_itens) AS i(id_insumo bigint, quantidade bigint, preco_unitario float8, preco_total float8);
  RETURN v_id;
END $$;

CREATE OR REPLACE FUNCTION public.salvar_insumo(p_id bigint, p_dados jsonb, p_itens jsonb)
RETURNS bigint LANGUAGE plpgsql SECURITY INVOKER SET search_path = '' AS $$
DECLARE v_id bigint := p_id;
BEGIN
  IF v_id IS NULL THEN
    INSERT INTO public.insumos (nome, quantidade)
    SELECT d.nome, d.quantidade FROM jsonb_to_record(p_dados) AS d(nome text, quantidade bigint)
    RETURNING id_insumo INTO v_id;
  ELSE
    UPDATE public.insumos s SET nome = d.nome, quantidade = d.quantidade
    FROM jsonb_to_record(p_dados) AS d(nome text, quantidade bigint)
    WHERE s.id_insumo = v_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Insumo #% não encontrado.', v_id; END IF;
    DELETE FROM public.insumo_fornecedor WHERE id_insumo = v_id;
  END IF;

  INSERT INTO public.insumo_fornecedor (id_insumo, id_fornecedor, id_produto_fornecedor, preco, quantidade)
  SELECT v_id, i.id_fornecedor, i.id_produto_fornecedor, i.preco, i.quantidade
  FROM jsonb_to_recordset(p_itens) AS i(id_fornecedor bigint, id_produto_fornecedor text, preco float8, quantidade bigint);
  RETURN v_id;
END $$;

-- Só usuários logados podem chamar as funções
REVOKE EXECUTE ON FUNCTION public.salvar_pedido(bigint, jsonb, jsonb),
                           public.salvar_compra(bigint, jsonb, jsonb),
                           public.salvar_insumo(bigint, jsonb, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.salvar_pedido(bigint, jsonb, jsonb),
                          public.salvar_compra(bigint, jsonb, jsonb),
                          public.salvar_insumo(bigint, jsonb, jsonb) TO authenticated;

-- Avisa a API para reconhecer as funções imediatamente
NOTIFY pgrst, 'reload schema';
