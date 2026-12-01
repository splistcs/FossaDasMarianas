#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# FDM - UC08 Realizar Pedido - roteiro de teste (bash + curl)
#
# Rodar no Git Bash (Windows) ou em qualquer Linux:
#   export ACQUIREMOCK_WEBHOOK_SECRET='<mesmo valor usado pela API>'
#   bash uc8_lnx.sh
#
# Pré-condições (ver aba UC08 do Roteiro de Teste):
#   - fdm-api rodando em http://localhost:8081 (ou defina API=...).
#   - AcquireMock rodando no Docker (porta 8000) e alcançável pela API:
#     na máquina local, a constante TICKET do AcquireMockService aponta para
#     http://localhost:8000/api/create-invoice (ajuste local, não commitar;
#     ver o passo a passo dos testes do UC08).
#   - openssl disponível (o Git Bash já traz): o cenário 8 faz o papel do
#     AcquireMock e envia a confirmação de pagamento assinada.
#
# Cada execução gera e-mails e CPFs novos. Ids e valores variáveis
# aparecem como % no roteiro.
# ---------------------------------------------------------------------------

API="${API:-http://localhost:8081/fdm}"
SEGREDO="${ACQUIREMOCK_WEBHOOK_SECRET:?Defina ACQUIREMOCK_WEBHOOK_SECRET com o mesmo segredo configurado na API}"
SUFIXO="$(date +%s)$RANDOM"

# ---------------------------------------------------------------- utilitários

# Imprime o título do cenário e o resultado esperado
cenario() {
  echo
  echo "=== Cenário $1 - $2 ==="
  echo "Esperado: $3"
}

# Executa o curl e imprime código HTTP + corpo; guarda o corpo em $CORPO
chamar() {
  local saida
  saida="$(curl -s -w $'\n%{http_code}' "$@")"
  CODIGO="${saida##*$'\n'}"
  CORPO="${saida%$'\n'*}"
  echo "Obtido:   HTTP $CODIGO $CORPO"
}

# Primeiro valor numérico de um campo JSON: campo_num '{"id":5}' id -> 5
campo_num() {
  echo "$1" | grep -o "\"$2\":[0-9.]*" | head -1 | cut -d: -f2
}

# Gera um CPF válido (9 dígitos aleatórios + dígitos verificadores)
gerar_cpf() {
  local d=() i soma resto
  for i in 0 1 2 3 4 5 6 7 8; do d[$i]=$((RANDOM % 10)); done
  soma=0; for i in 0 1 2 3 4 5 6 7 8; do soma=$((soma + d[i] * (10 - i))); done
  resto=$(( (soma * 10) % 11 )); [ $resto -eq 10 ] && resto=0; d[9]=$resto
  soma=0; for i in 0 1 2 3 4 5 6 7 8 9; do soma=$((soma + d[i] * (11 - i))); done
  resto=$(( (soma * 10) % 11 )); [ $resto -eq 10 ] && resto=0; d[10]=$resto
  local IFS=''; echo "${d[*]}"
}

# Cria uma solicitação de cadastro (UC01), aprova (UC02) e devolve o id.
# Os JSONs do script não têm acentos de propósito: no Git Bash do Windows,
# o curl recebe os argumentos na página de código do Windows, e não em
# UTF-8, e a API recusa o corpo com HTTP 400.
criar_cliente() {
  local nome="$1" email="$2" r id
  r="$(curl -s -X POST "$API/solicitacoes-cadastro" -H 'Content-Type: application/json' -d "{
    \"nomeCompleto\":\"$nome\",\"email\":\"$email\",\"cpf\":\"$(gerar_cpf)\",
    \"telefone\":\"11987654321\",\"senha\":\"senhaSegura1\",
    \"enderecos\":[{\"cep\":\"01310100\",\"numero\":\"1000\",\"complemento\":\"Apto 12\",
      \"bairro\":\"Bela Vista\",\"rua\":\"Avenida Paulista\",\"cidade\":\"Sao Paulo\"}]}")"
  id="$(campo_num "$r" id)"
  if [ -z "$id" ]; then
    echo "Erro ao criar $nome: $r" >&2
    return
  fi
  curl -s -o /dev/null -X POST "$API/gestor/solicitacoes/$id/aprovar"
  echo "$id"
}

# ---------------------------------------------------------------- preparo

echo "=== PREPARO DO AMBIENTE DE TESTE ==="

# Clientes A, B e C aprovados (UC01 + UC02)
CLI_A="$(criar_cliente "Cliente A UC08" "uc08.a.$SUFIXO@email.com")"
CLI_B="$(criar_cliente "Cliente B UC08" "uc08.b.$SUFIXO@email.com")"
CLI_C="$(criar_cliente "Cliente C UC08" "uc08.c.$SUFIXO@email.com")"
echo "Clientes A: $CLI_A | B: $CLI_B | C: $CLI_C"

# Produto com um SKU de R\$ 50,00 (UC05)
PROD="$(curl -s -X POST "$API/produtos" -H 'Content-Type: application/json' -d "{
  \"nome\":\"Camiseta UC08 $SUFIXO\",\"descricao\":\"Produto para teste do UC08\",
  \"material\":\"algodao\",\"marca\":\"FDM\",\"ativo\":true,\"imagemPrincipalUrl\":\"string\",
  \"skus\":[{\"estoque\":10,\"preco\":50.00,\"especificacoes\":{\"tamanho\":\"M\",\"cor\":\"preta\"},
    \"pesoGramas\":200,\"codigoUniversal\":\"UC08-$SUFIXO\",\"alturaCm\":2,\"larguraCm\":30,\"comprimentoCm\":40}]}")"
SKU="$(echo "$PROD" | grep -o '"skus":\[{"id":[0-9]*' | grep -o '[0-9]*$')"
echo "SKU (preço 50.00): $SKU"

# Carrinho do cliente C com um item, usado no cenário 9
curl -s -o /dev/null -X POST "$API/item?cadastroId=$CLI_C&skuId=$SKU&quant=1"

if [ -z "$CLI_A" ] || [ -z "$CLI_B" ] || [ -z "$CLI_C" ] || [ -z "$SKU" ]; then
  echo "Falha no preparo: verifique se a API está rodando em $API"
  exit 1
fi

echo
echo "Veja o Roteiro de Teste (aba UC08) para mais detalhes"
echo "[INICIO]"

# ---------------------------------------------------------------- carrinho

cenario 1 "Adicionar produto ao carrinho" \
  "HTTP 200, quantidade 2 e precoFinal 100"
chamar -X POST "$API/item?cadastroId=$CLI_A&skuId=$SKU&quant=2"
ITEM_A="$(campo_num "$CORPO" id)"

cenario 2 "Alterar a quantidade no carrinho" \
  "HTTP 200, quantidade 1 e precoFinal 50"
chamar -X PUT "$API/item/$ITEM_A?quant=1"

cenario 3 "Adicionar com quantidade inválida" \
  "HTTP 400"
chamar -X POST "$API/item?cadastroId=$CLI_A&skuId=$SKU&quant=0"

cenario 4 "Adicionar produto inexistente" \
  "HTTP 400"
chamar -X POST "$API/item?cadastroId=$CLI_A&skuId=999999&quant=1"

# A remoção fica depois de todas as inclusões de item do script.
cenario 5 "Remover produto do carrinho" \
  "HTTP 200; o carrinho do cliente B fica vazio"
ITEM_B="$(campo_num "$(curl -s -X POST "$API/item?cadastroId=$CLI_B&skuId=$SKU&quant=1")" id)"
echo "Item incluído no carrinho do cliente B: $ITEM_B"
chamar -X DELETE "$API/item/$ITEM_B"
echo "Conferência: $(curl -s -X POST "$API/pedido?cadastroId=$CLI_B")"

# ---------------------------------------------------------------- finalizar compra

cenario 6 "Finalizar compra com carrinho vazio" \
  "HTTP 400"
PED_B="$(campo_num "$(curl -s -X POST "$API/pedido?cadastroId=$CLI_B")" id)"
chamar -X POST "$API/pedido/$PED_B/pagamento"

cenario 7 "Finalizar compra" \
  "HTTP 200 com a URL da página de pagamento; pedido PENDENTE com valorTotal 50"
PED_A="$(campo_num "$(curl -s -X POST "$API/pedido?cadastroId=$CLI_A")" id)"
chamar -X POST "$API/pedido/$PED_A/pagamento"
echo "Conferência: $(curl -s "$API/pedido/$PED_A")"

cenario 8 "Pagamento confirmado" \
  "HTTP 200; pedido $PED_A PAGO, com dataPedido preenchida"
# Corpo e assinatura iguais aos que o AcquireMock envia quando o pagamento é aprovado
CW="{\"amount\":5000,\"card_mask\":\"**** **** **** 4444\",\"payment_id\":\"pay_teste_$SUFIXO\",\"reference\":\"$PED_A\",\"status\":\"paid\",\"timestamp\":\"2026-12-01T12:00:00\"}"
ASSINATURA="$(printf '%s' "$CW" | openssl dgst -sha256 -hmac "$SEGREDO" | sed 's/^.*= //')"
chamar -X POST "$API/webhook/acquiremock" -H 'Content-Type: application/json' \
  -H "X-Signature: $ASSINATURA" -d "$CW"
echo "Conferência: $(curl -s "$API/pedido/$PED_A")"

cenario 9 "Pagamento não concluído" \
  "o pedido do cliente C continua PENDENTE, sem dataPedido"
PED_C="$(campo_num "$(curl -s -X POST "$API/pedido?cadastroId=$CLI_C")" id)"
curl -s -o /dev/null -X POST "$API/pedido/$PED_C/pagamento"
# nenhuma confirmação é enviada, como quando o pagamento é recusado
chamar "$API/pedido/$PED_C"

# ---------------------------------------------------------------- consulta

cenario 10 "Consultar meus pedidos" \
  "HTTP 200; lista com o pedido $PED_A PAGO"
chamar "$API/pedidos?cadastroId=$CLI_A"

echo
echo "[FIM]"
