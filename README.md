# TVOne self-hosted DevOps platform

This bundle starts Gitea, PostgreSQL, a private Docker Registry, Komodo Core,
Komodo Periphery, and (after one OAuth setup step) Drone CI with its Docker runner.

## Assumptions

- Your existing Nginx reverse proxy is already running and attached to Docker network `web-network`.
- Nginx terminates HTTPS and proxies to the service names below on `web-network`.
- DNS records point to your server:
  - `code.vpn.lan`
  - `cicd.vpn.lan`
  - `registry.vpn.lan`
  - `komodo.vpn.lan`
- Gitea SSH is published on host port `2222`.

If your external network has a different name, edit the `web` network at the bottom of `compose.yaml`.

## 1. Start the base services

```bash
chmod +x bootstrap.sh
./bootstrap.sh
```

This checks that `.env`, the registry `htpasswd` file, and the Nginx certificate are
already in the tree, then starts the base services. Those files contain live secrets.

### Initial administrator accounts

**Gitea** — This stack does **not** ship a pre-created Gitea web administrator. Values such as `GITEA_DB_USER` and `GITEA_DB_PASSWORD` in `.env` are only for Gitea's PostgreSQL database; they are **not** login credentials for the Gitea UI.

On a fresh install there are no users until you create one. Open Gitea at `GITEA_ROOT_URL` (for local `.env` that is typically `http://localhost:3000`). **Register the first account** — Gitea makes the first registered user the site administrator.

To create an admin from the CLI instead:

```bash
docker exec -it tvone-platform-gitea-1 su git -c \
  'gitea admin user create --admin --username YOUR_USER --password YOUR_PASSWORD --email you@example.com'
```

Check existing users:

```bash
docker exec tvone-platform-gitea-1 su git -c 'gitea admin user list'
```

**Komodo** — The first UI login is in `.env`: `KOMODO_INIT_ADMIN_USERNAME` and `KOMODO_INIT_ADMIN_PASSWORD`. Change the password after first login.

## 2. Configure Nginx

Your Nginx container must share `web-network` with these services. Add HTTPS virtual hosts
that proxy to these upstreams:

| Public hostname | Upstream |
|---|---|
| `code.vpn.lan` | `http://gitea:3000` |
| `cicd.vpn.lan` | `http://drone:80` |
| `registry.vpn.lan` | `http://registry:5000` |
| `komodo.vpn.lan` | `http://komodo-core:9120` |

Important proxy settings:

- Forward `Host`, `X-Real-IP`, `X-Forwarded-For`, and `X-Forwarded-Proto`.
- For Komodo, enable HTTP/1.1 WebSocket upgrade headers.
- For Registry, set `client_max_body_size 0`, disable request buffering, and use long read/send timeouts.
- Keep Registry's HTTP upstream private to `web-network`; expose it to Docker clients only through HTTPS.
- Do not publish Registry port 5000 directly to the public internet.

Example Nginx locations:

```nginx
# Gitea
location / {
    proxy_pass http://gitea:3000;
    proxy_set_header Host $host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto https;
}

# Drone
location / {
    proxy_pass http://drone:80;
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-Proto https;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
}

# Registry
client_max_body_size 0;
proxy_request_buffering off;
proxy_read_timeout 900s;
proxy_send_timeout 900s;
location / {
    proxy_pass http://registry:5000;
    proxy_set_header Host $http_host;
    proxy_set_header X-Forwarded-Proto https;
}

# Komodo (WebSocket support)
location / {
    proxy_pass http://komodo-core:9120;
    proxy_http_version 1.1;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection "upgrade";
    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-Proto https;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
}
```

Use your existing TLS certificate configuration in each server block. Do not copy the
locations into one server block; each hostname needs its own `server_name`.

## 3. First Gitea login and Drone OAuth

1. Open Gitea at your public URL (for example `https://code.vpn.lan`, or `GITEA_ROOT_URL` for local dev).
2. Create your first Gitea user (see **Initial administrator accounts** above). The first user becomes the site administrator.
3. In Gitea, create an OAuth2 application for Drone.
4. Set the redirect URI exactly to `https://cicd.vpn.lan/login`.
5. Copy its Client ID and Client Secret into `.env`:
   - `DRONE_GITEA_CLIENT_ID`
   - `DRONE_GITEA_CLIENT_SECRET`
6. Start Drone and its runner **on your Linux server** (see **Where to run Drone** below):

```bash
docker compose --profile ci up -d
```

7. Open `https://cicd.vpn.lan` and authorize with Gitea.

Drone is in a Compose profile intentionally, so it does not start with placeholder OAuth
credentials.

### Where to run Drone

Run Gitea, Registry, and Komodo locally or on the VPN host as you prefer, but treat
**Drone + `drone-runner` as production CI** on a **Linux amd64** machine (your VPS or a
dedicated VM), not on an Apple Silicon Mac.

On a Mac, `docker compose up -d` (without `--profile ci`) is enough for daily dev. Skip
`--profile ci` locally to avoid arm64/amd64 mismatches, missing compose images, and a
Docker socket runner on your laptop.

On the **CI host**:

- Use `DRONE_DOMAIN` / `GITEA_ROOT_URL` / OAuth redirect URLs that match **`*.vpn.lan`** (or your real public URLs), not `localhost`.
- Gitea webhook for each repo: `http://<drone-container-ip>/hook` on the Docker network (for example `http://172.29.200.12/hook` on this stack's `net1`).
- Set `DRONE_GIT_ALWAYS_AUTH=true` if repositories are private.
- Pipeline `.drone.yml` files assume **linux/amd64** (default); no `platform: arm64` block.

To turn off CI on a machine that should not run builds:

```bash
docker compose --profile ci stop drone drone-runner
```

After creating your Gitea administrator, disable open registration in Gitea's
`app.ini` or through its configuration settings.

## 4. Registry login and push

The generated credentials are in `.env`:

- Username: `REGISTRY_USER`
- Password: `REGISTRY_PASSWORD`

Docker clients must trust the TLS certificate served by Nginx for `registry.vpn.lan`.

```bash
docker login registry.vpn.lan
docker tag my-image:latest registry.vpn.lan/my-project/my-image:1.0.0
docker push registry.vpn.lan/my-project/my-image:1.0.0
```

For production, use separate least-privilege registry accounts for CI and humans.
The generated account is a bootstrap account.

## 5. Komodo

Open Komodo at your public URL (for example `https://komodo.vpn.lan`, or `KOMODO_HOST` for local dev) and log in with `KOMODO_INIT_ADMIN_USERNAME` / `KOMODO_INIT_ADMIN_PASSWORD` from `.env` (see **Initial administrator accounts**). The local Periphery agent is included and has access to the local Docker daemon through `/var/run/docker.sock`.

The Periphery terminal and container-terminal features are disabled in this starter
configuration. Re-enable them only if you deliberately want that remote access.

To manage another Docker host, install a separate Periphery agent on that host and
connect it to Komodo over a private VPN or otherwise restricted network.

## 6. Useful commands

```bash
# Status and logs
docker compose ps
docker compose logs -f gitea komodo-core komodo-periphery registry

# Start Drone after OAuth setup
docker compose --profile ci up -d

# Validate changes
docker compose config --quiet

# Update images and recreate services
docker compose pull
docker compose up -d

# Stop services without deleting persistent data
docker compose down
```

Do not use `docker compose down -v` unless you intentionally want to delete all persistent
volumes and lose Gitea, registry, Drone and Komodo data.

## Security notes

- `.env`, `registry/auth/htpasswd`, and `nginx/ssl/local.key` are part of this tree so a clone can start without regenerating them. They are live credentials; treat the repository as private.
- The registry uses HTTP only between Registry and the trusted internal Docker network.
  TLS must be enabled at Nginx because Registry Basic Auth must not be exposed over plain HTTP.
- Drone's Docker runner mounts `/var/run/docker.sock`. A pipeline with access to this socket
  can effectively gain root-level control of the Docker host. Only enable trusted repositories
  and trusted maintainers; consider a dedicated runner host for untrusted builds.
- Komodo Periphery also mounts the Docker socket and is effectively a privileged management
  component. Restrict access to Komodo, keep Periphery on private networks, and protect the
  Gitea repository and Komodo credentials.
- This starter is a single-host Compose deployment, not a high-availability setup.
- Back up the named volumes and the `.env` file separately. Store backups encrypted/off-host.
- Pin image versions to tested patch releases before treating this as a production baseline.
# komodo
# komodo
# komodo


export KOMODO_WEBHOOK_SECRET="123123"                                          
PAYLOAD='{"ref":"refs/heads/main"}'
SIG="sha256=$(printf '%s' "$PAYLOAD" | openssl dgst -sha256 -hmac "$KOMODO_WEBHOOK_SECRET" -hex | awk '{print $2}')"

curl -ki -X POST "https://komodo.vpn.lan/listener/github/repo/6b0f45adff72e13e8e1d834f/pull" \
  -H "Content-Type: application/json" \
  -H "X-Hub-Signature-256: $SIG" \
  -d "$PAYLOAD"