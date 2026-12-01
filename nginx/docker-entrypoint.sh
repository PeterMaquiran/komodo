#!/bin/sh
set -eu

SSL_DIR="/etc/nginx/ssl"
CERT_FILE="${SSL_DIR}/local.crt"
KEY_FILE="${SSL_DIR}/local.key"
DOMAIN="${SSL_DOMAIN:-vpn.lan}"
DAYS="${SSL_DAYS:-365}"
EXTRA_SANS="${SSL_EXTRA_SANS:-}"

mkdir -p "$SSL_DIR"

if [ -f "$CERT_FILE" ] && [ -f "$KEY_FILE" ]; then
  echo "[10-generate-ssl] Existing certificate and key found in ${SSL_DIR}; skipping generation."
  exit 0
fi

if ! command -v openssl >/dev/null 2>&1; then
  echo "[10-generate-ssl] Installing openssl..."
  apk add --no-cache openssl >/dev/null
fi

# vpn.lan plus the wildcard covers code.vpn.lan and the other lab names.
SAN_LIST="DNS:${DOMAIN},DNS:*.${DOMAIN}"

if [ -n "$EXTRA_SANS" ]; then
  OLD_IFS="$IFS"
  IFS=','
  for entry in $EXTRA_SANS; do
    trimmed=$(printf '%s' "$entry" | xargs)
    [ -z "$trimmed" ] && continue
    case "$trimmed" in
      DNS:*|IP:*)
        SAN_LIST="${SAN_LIST},${trimmed}"
        ;;
      *)
        SAN_LIST="${SAN_LIST},DNS:${trimmed}"
        ;;
    esac
  done
  IFS="$OLD_IFS"
fi

echo "[10-generate-ssl] Generating self-signed certificate for CN=${DOMAIN} (${DAYS} days) with SANs: ${SAN_LIST}"

openssl req -x509 -nodes -newkey rsa:2048 \
  -keyout "$KEY_FILE" \
  -out "$CERT_FILE" \
  -days "$DAYS" \
  -subj "/CN=${DOMAIN}" \
  -addext "subjectAltName=${SAN_LIST}" \
  >/dev/null 2>&1

chmod 600 "$KEY_FILE"
chmod 644 "$CERT_FILE"
echo "[10-generate-ssl] Certificate generated at ${CERT_FILE} and ${KEY_FILE}."