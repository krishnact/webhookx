#!/usr/bin/env sh
set -eu

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
REPO_ROOT="$(dirname -- "$SCRIPT_DIR")"

ENV_EXAMPLE="${1:-$REPO_ROOT/.env.example}"
ENV_FILE="${2:-$REPO_ROOT/.env}"

if [ -e "$ENV_FILE" ]; then
    echo "$ENV_FILE already exists. Leaving it unchanged."
    exit 0
fi

if [ ! -f "$ENV_EXAMPLE" ]; then
    echo "Error: template file not found: $ENV_EXAMPLE" >&2
    exit 1
fi

generate_secret() {
    if command -v openssl >/dev/null 2>&1; then
        openssl rand -hex 32
    elif command -v python3 >/dev/null 2>&1; then
        python3 -c 'import secrets; print(secrets.token_hex(32))'
    elif [ -r /dev/urandom ] && command -v od >/dev/null 2>&1; then
        od -An -tx1 -N32 /dev/urandom | tr -d ' \n'
    else
        echo "Error: unable to generate secret (install openssl or python3)." >&2
        exit 1
    fi
}

CR="$(printf '\r')"
umask 077
TMP_FILE="$(mktemp "${ENV_FILE}.tmp.XXXXXX")"
trap 'rm -f "$TMP_FILE"' EXIT HUP INT TERM

while IFS= read -r line || [ -n "$line" ]; do
    line="${line%"$CR"}"
    case "$line" in
        \#*)
            printf '%s\n' "$line" >> "$TMP_FILE"
            ;;
        *=CHANGE_ME_*)
            key="${line%%=*}"
            secret="$(generate_secret)"
            printf '%s=%s\n' "$key" "$secret" >> "$TMP_FILE"
            ;;
        *)
            printf '%s\n' "$line" >> "$TMP_FILE"
            ;;
    esac
done < "$ENV_EXAMPLE"

chmod 600 "$TMP_FILE"
mv "$TMP_FILE" "$ENV_FILE"
trap - EXIT HUP INT TERM

echo "Created $ENV_FILE from $ENV_EXAMPLE with generated secrets."
