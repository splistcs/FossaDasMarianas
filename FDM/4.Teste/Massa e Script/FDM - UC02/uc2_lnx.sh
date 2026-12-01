#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# Roteiro de teste do UC02 - Validar Solicitação de Cadastro (fdmapi)
#
# Uso:      ./uc2_lnx.sh
# Requer:   bash e curl; o fdmapi rodando (padrão: http://localhost:8081).
#           Outra URL: BASE_URL=http://outro-host:8081 ./uc2_lnx.sh
#           Outro id do gestor inicial: GESTOR_ID=1 ./uc2_lnx.sh
#
# O script cria as duas solicitações de que precisa (A e B) pelo UC01, com
# e-mails e CPFs novos a cada execução. Ao final, A fica aprovada e B é
# recriada pelo cenário 7; esses cadastros ficam no banco.
# O código de saída é o número de cenários que falharam (0 = todos passaram).
# -----------------------------------------------------------------------------

BASE_URL="${BASE_URL:-http://localhost:8081}"
GESTOR_ID="${GESTOR_ID:-1}"
URL_SOLICITACAO="$BASE_URL/fdm/solicitacoes-cadastro"
URL_GESTOR="$BASE_URL/fdm/gestor/solicitacoes"
URL_CADASTROS="$BASE_URL/fdm/cadastros"

CORPO="$(mktemp)"
trap 'rm -f "$CORPO"' EXIT
FALHAS=0
STATUS=""

# --- Funções auxiliares ------------------------------------------------------

# Gera um CPF aleatório, só com dígitos, com dígitos verificadores válidos
gerar_cpf() {
    local d=() i s r
    for i in 0 1 2 3 4 5 6 7 8; do d[i]=$((RANDOM % 10)); done
    s=0; for i in 0 1 2 3 4 5 6 7 8; do s=$((s + d[i] * (10 - i))); done
    r=$((s * 10 % 11)); [ "$r" -eq 10 ] && r=0; d[9]=$r
    s=0; for i in 0 1 2 3 4 5 6 7 8 9; do s=$((s + d[i] * (11 - i))); done
    r=$((s * 10 % 11)); [ "$r" -eq 10 ] && r=0; d[10]=$r
    printf '%s' "${d[@]}"
}

# Corpo JSON de uma solicitação: nome, e-mail e CPF
json_solicitacao() {
    printf '{"nomeCompleto":"%s","email":"%s","cpf":"%s","telefone":"(11) 98765-4321","senha":"senhaSegura1","enderecos":[{"cep":"01310-100","numero":"1000","bairro":"Bela Vista","rua":"Avenida Paulista","cidade":"São Paulo"}]}' \
        "$1" "$2" "$3"
}

# Envia a requisição; guarda o status em STATUS e o corpo no arquivo CORPO
requisitar() {   # metodo url [json]
    if [ -n "$3" ]; then
        STATUS=$(curl -s -o "$CORPO" -w '%{http_code}' -X "$1" \
            -H 'Content-Type: application/json' --data "$3" "$2")
    else
        STATUS=$(curl -s -o "$CORPO" -w '%{http_code}' -X "$1" "$2")
    fi
}

# Confere o status e trechos do corpo
#   conferir "nr" "descrição" status_esperado [+trecho_que_deve_existir | -trecho_que_nao_pode_existir]...
conferir() {
    local nr="$1" desc="$2" esperado="$3" ok=1 motivo="" t
    shift 3
    if [ "$STATUS" != "$esperado" ]; then
        ok=0; motivo="status $STATUS, esperado $esperado"
    fi
    for t in "$@"; do
        case "$t" in
            +*) grep -qF -- "${t#+}" "$CORPO" || { ok=0; motivo="$motivo; faltou: ${t#+}"; } ;;
            -*) grep -qF -- "${t#-}" "$CORPO" && { ok=0; motivo="$motivo; não devia conter: ${t#-}"; } ;;
        esac
    done
    if [ "$ok" -eq 1 ]; then
        echo "[OK]     Cenário $nr - $desc (HTTP $STATUS)"
    else
        echo "[FALHOU] Cenário $nr - $desc (${motivo#; })"
        echo "         Resposta: $(cat "$CORPO")"
        FALHAS=$((FALHAS + 1))
    fi
}

# Cria uma solicitação pelo UC01 e imprime o id devolvido
criar_solicitacao() {   # nome email cpf
    requisitar POST "$URL_SOLICITACAO" "$(json_solicitacao "$1" "$2" "$3")"
    if [ "$STATUS" != "201" ]; then
        echo "Não foi possível criar a solicitação de $2 (HTTP $STATUS): $(cat "$CORPO")" >&2
        exit 98
    fi
    # A resposta começa com {"id":N,...
    sed -n 's/^{"id":\([0-9][0-9]*\).*/\1/p' "$CORPO"
}

# --- Pré-condição: o fdm-api deve estar rodando ------------------------------

if [ "$(curl -s -o /dev/null -w '%{http_code}' "$BASE_URL/v3/api-docs")" != "200" ]; then
    echo "O fdm-api não respondeu em $BASE_URL. Inicie a aplicação e rode o script de novo."
    exit 99
fi

# --- Massa de teste: solicitações A e B, novas a cada execução ---------------

SUFIXO="$(date +%s)$RANDOM"
EMAIL_A="solicitante.a.$SUFIXO@email.com"; CPF_A="$(gerar_cpf)"
EMAIL_B="solicitante.b.$SUFIXO@email.com"; CPF_B="$(gerar_cpf)"

# Em subshell, o exit da função não encerraria o script: o id vazio é tratado aqui
ID_A="$(criar_solicitacao 'Solicitante A' "$EMAIL_A" "$CPF_A")"
ID_B="$(criar_solicitacao 'Solicitante B' "$EMAIL_B" "$CPF_B")"
if [ -z "$ID_A" ] || [ -z "$ID_B" ]; then
    echo "Pré-condição falhou: não foi possível criar as solicitações A e B."
    exit 98
fi

echo "UC02 - Validar Solicitação de Cadastro | $URL_GESTOR"
echo "Solicitação A: id $ID_A | Solicitação B: id $ID_B | Gestor: id $GESTOR_ID"
echo

# --- Cenários ----------------------------------------------------------------

# 1. Listar pendentes: A e B aparecem; o gestor, não
requisitar GET "$URL_GESTOR"
conferir 1 "Listar solicitações pendentes" 200 \
    "+$EMAIL_A" "+$EMAIL_B" '-gestor@fdm.com.br' '-"ativo":true' '-"senha"'

# 2. Aprovar A
requisitar POST "$URL_GESTOR/$ID_A/aprovar"
conferir 2 "Aprovar solicitação pendente" 200 "+\"id\":$ID_A," '+"ativo":true'
requisitar GET "$URL_GESTOR"
conferir 2 "  ...e A deixa a lista de pendentes" 200 "-$EMAIL_A"

# 3. Aprovar A de novo
requisitar POST "$URL_GESTOR/$ID_A/aprovar"
conferir 3 "Aprovar solicitação já aprovada" 409 '+Este cadastro não está pendente de aprovação.'

# 4. Recusar B
requisitar POST "$URL_GESTOR/$ID_B/recusar"
conferir 4 "Recusar solicitação pendente" 204
requisitar GET "$URL_CADASTROS"
conferir 4 "  ...e B deixa de existir" 200 "-$EMAIL_B"

# 5. Recusar B de novo: já foi excluída
requisitar POST "$URL_GESTOR/$ID_B/recusar"
conferir 5 "Recusar solicitação inexistente" 404 '+Solicitação de cadastro não encontrada.'

# 6. Recusar o gestor
requisitar POST "$URL_GESTOR/$GESTOR_ID/recusar"
conferir 6 "Recusar o gestor" 409 '+Este cadastro não está pendente de aprovação.'
requisitar GET "$URL_CADASTROS/$GESTOR_ID"
conferir 6 "  ...e o gestor continua existindo" 200 '+"tipoCadastro":"ADMIN"'

# 7. Solicitar de novo com o e-mail e o CPF recusados
requisitar POST "$URL_SOLICITACAO" "$(json_solicitacao 'Solicitante B' "$EMAIL_B" "$CPF_B")"
conferir 7 "Solicitar de novo com dados recusados" 201 "+\"email\":\"$EMAIL_B\""

echo
if [ "$FALHAS" -eq 0 ]; then
    echo "Resultado: os 7 cenários passaram."
else
    echo "Resultado: $FALHAS verificação(ões) falharam."
fi
exit "$FALHAS"
