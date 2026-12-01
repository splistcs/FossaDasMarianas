#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# Roteiro de teste do UC01 - Solicitar Cadastro (fdmapi)
#
# Uso:      ./uc1_lnx.sh
# Requer:   bash e curl; o fdmapi rodando (padrão: http://localhost:8081).
#           Outra URL: BASE_URL=http://outro-host:8081 ./uc1_lnx.sh
#
# Cada execução gera e-mails e CPFs novos, então o script pode ser rodado
# várias vezes sem limpar o banco. Os cadastros criados ficam no banco.
# O código de saída é o número de cenários que falharam (0 = todos passaram).
# -----------------------------------------------------------------------------

BASE_URL="${BASE_URL:-http://localhost:8081}"
URL_SOLICITACAO="$BASE_URL/fdm/solicitacoes-cadastro"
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

# 12345678909 -> 123.456.789-09
formatar_cpf() {
    local c="$1"
    printf '%s.%s.%s-%s' "${c:0:3}" "${c:3:3}" "${c:6:3}" "${c:9:2}"
}

# Corpo JSON de uma solicitação: nome, e-mail, CPF e um trecho extra opcional
json_solicitacao() {
    printf '{"nomeCompleto":"%s","email":"%s","cpf":"%s","telefone":"(11) 98765-4321","senha":"senhaSegura1",%s"enderecos":[{"cep":"01310-100","numero":"1000","complemento":"Apto 12","bairro":"Bela Vista","rua":"Avenida Paulista","cidade":"São Paulo"}]}' \
        "$1" "$2" "$3" "$4"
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

# --- Pré-condição: o fdm-api deve estar rodando ------------------------------

if [ "$(curl -s -o /dev/null -w '%{http_code}' "$BASE_URL/v3/api-docs")" != "200" ]; then
    echo "O fdm-api não respondeu em $BASE_URL. Inicie a aplicação e rode o script de novo."
    exit 99
fi

# --- Massa de teste, nova a cada execução ------------------------------------

SUFIXO="$(date +%s)$RANDOM"
EMAIL_1="Ana.Souza.$SUFIXO@Email.com"                     # com maiúsculas, de propósito
EMAIL_1_NORMALIZADO="$(printf '%s' "$EMAIL_1" | tr 'A-Z' 'a-z')"
CPF_1="$(gerar_cpf)"
EMAIL_3="outro.$SUFIXO@email.com"
EMAIL_5="admin.$SUFIXO@email.com"
CPF_5="$(gerar_cpf)"

echo "UC01 - Solicitar Cadastro | $URL_SOLICITACAO"
echo

# --- Cenários ----------------------------------------------------------------

# 1. Solicitação válida: CPF com pontuação e e-mail com maiúsculas
requisitar POST "$URL_SOLICITACAO" "$(json_solicitacao 'Ana Souza' "$EMAIL_1" "$(formatar_cpf "$CPF_1")" '')"
conferir 1 "Solicitar cadastro com dados válidos" 201 \
    '+"ativo":false' '+"tipoCadastro":"CLIENTE"' "+\"email\":\"$EMAIL_1_NORMALIZADO\"" \
    "+\"cpf\":\"$CPF_1\"" '+"telefone":"11987654321"' '+"cep":"01310100"' '-"senha"'

# 2. Mesmo JSON do cenário 1
requisitar POST "$URL_SOLICITACAO" "$(json_solicitacao 'Ana Souza' "$EMAIL_1" "$(formatar_cpf "$CPF_1")" '')"
conferir 2 "Solicitar com e-mail já cadastrado" 409 '+Já existe um cadastro com este e-mail.'

# 3. Outro e-mail, mesmo CPF só com dígitos
requisitar POST "$URL_SOLICITACAO" "$(json_solicitacao 'Ana Souza' "$EMAIL_3" "$CPF_1" '')"
conferir 3 "Solicitar com CPF já cadastrado, em outro formato" 409 '+Já existe um cadastro com este CPF.'

# 4. Dados inválidos: e-mail, CPF, senha e lista de endereços vazia
requisitar POST "$URL_SOLICITACAO" \
    '{"nomeCompleto":"Ana Souza","email":"abc","cpf":"123.456.789-00","telefone":"(11) 98765-4321","senha":"123","enderecos":[]}'
conferir 4 "Solicitar com dados inválidos" 400 \
    '+"email":"E-mail inválido"' '+"cpf":"CPF inválido"' \
    '+"senha":"Senha deve ter entre 8 e 72 caracteres"' '+"enderecos":"Informe ao menos um endereço"'

# 5. Tentativa de escalada de privilégio
requisitar POST "$URL_SOLICITACAO" \
    "$(json_solicitacao 'Admin Falso' "$EMAIL_5" "$(formatar_cpf "$CPF_5")" '"ativo":true,"tipoCadastro":"ADMIN",')"
conferir 5 "Tentar se cadastrar como ADMIN e já ativo" 201 \
    '+"ativo":false' '+"tipoCadastro":"CLIENTE"' '-"ADMIN"'

# 6. Conferência
requisitar GET "$URL_CADASTROS"
conferir 6 "Conferir os cadastros gravados" 200 \
    "+$EMAIL_1_NORMALIZADO" "+$EMAIL_5" '+"enderecos"' '-"senha"'

echo
if [ "$FALHAS" -eq 0 ]; then
    echo "Resultado: os 6 cenários passaram."
else
    echo "Resultado: $FALHAS de 6 cenários falharam."
fi
exit "$FALHAS"
