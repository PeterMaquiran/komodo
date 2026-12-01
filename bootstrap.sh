#!/usr/bin/env sh
set -eu

cd "$(dirname "$0")"

require() {
  if [ ! -s "$1" ]; then
    echo "Missing ${1}. This tree should already include it."
    exit 1
  fi
}

require .env
require registry/auth/htpasswd
require nginx/ssl/local.crt
require nginx/ssl/local.key

set -a
. ./.env
set +a

mkdir -p komodo
chmod 600 .env registry/auth/htpasswd nginx/ssl/local.key

docker compose config --quiet
docker compose up -d

echo
echo "Platform started."
echo "Gitea:    ${GITEA_ROOT_URL}"
echo "Registry: ${REGISTRY_DOMAIN}"
echo "Komodo:   ${KOMODO_HOST}"
echo
echo "VPN clients resolve code.vpn.lan through 10.13.13.1."
echo "Drone stays behind the ci profile until its Gitea OAuth app is configured."
echo "See README.md, then run: docker compose --profile ci up -d"
