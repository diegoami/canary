# Running Canary natively in WSL

This is the non-Docker companion to the [Docker quickstart](docker/DOCKER.md): a local Canary
world server with the full global map, running as systemd user services inside WSL and reachable
from Windows. It is meant for development, bot experiments and LAN demos. Do not expose it to the
Internet with the test accounts.

Everything was verified on Windows with WSL2 (Ubuntu 26.04, MariaDB 11.8) using the `v3.6.1`
release binary and `opentibiabr/login-server` `v1.1.3`.

## What runs

| Service | What it is | Listens on |
| --- | --- | --- |
| `canary-db.service` | A private MariaDB instance with its data directory under the clone | `127.0.0.1:3306` |
| `canary.service` | The Canary world server | `127.0.0.1:7271`, `7272` (game), `7273` |
| `canary-login.service` | [`opentibiabr/login-server`](https://github.com/opentibiabr/login-server), the client login webservice | `127.0.0.1:8088`, `9090` |

Canary itself does not serve the client login. Clients log in through the login webservice
(`POST /login` or `/login.php`) and are then pointed at the game port. All three services are bound
to loopback only and are enabled, so they start with WSL.

## Differences from the defaults in `config.lua.dist`

| Setting | Value | Why |
| --- | --- | --- |
| `loginProtocolPort`, `gameProtocolPort`, `statusProtocolPort` | `7271`, `7272`, `7273` | Avoids a Forgotten Server on the usual `7171`/`7172` |
| `bindOnlyGlobalAddress` | `true` | Loopback only |
| `worldType` | `no-pvp` | Friendlier for bot tests. Canary accepts `pvp`, `no-pvp` and `pvp-enforced` only |
| `toggleDownloadMap` | `false` | The map is already in place |
| `serverName` | `Canary` | |

## Requirements

- WSL2 with systemd enabled, plus `git`, `curl`, `unzip`, `python3` and the `mariadb-server` package.
- A fork of this repository.
- Three release downloads, taken from the release that matches your checkout tag:
  - `canary-linux-release.zip` (the server binary) and `otservbr.otbm` (the global map) from this repository's releases.
  - `login-server-vX.Y.Z-linux-amd64.tar.gz` from the login-server releases.

The protocol of this release is 15.11, so clients need the 15.11 assets.

## Layout

All of this is git-ignored and lives under the clone:

```text
config.lua                                  written by the bootstrap script
data-otservbr-global/world/otservbr.otbm    the global map
build/local/dl/                             downloaded archives
build/local/release/canary                  the server binary
build/local/login-server/login-server       the login webservice binary
build/local/runtime/db/                     MariaDB data directory
build/local/runtime/canary*.service         the unit files, linked into ~/.config/systemd/user
build/local/runtime/login-server.env        environment of the login webservice
build/local/runtime/db-password.txt         database password (mode 600), generated on first run
```

## Steps

Commands run inside WSL unless noted. They assume the clone is at `~/projects/canary`; set
`CANARY_HOME` when it is elsewhere.

1. Fork and clone at a release tag, and add the upstream remote:

   ```bash
   git clone --depth 1 --branch v3.6.1 https://github.com/<you>/canary.git ~/projects/canary
   cd ~/projects/canary && git remote add upstream https://github.com/opentibiabr/canary.git
   ```

2. Download the release assets and unpack the two binaries:

   ```bash
   base=https://github.com/opentibiabr/canary/releases/download/v3.6.1
   mkdir -p build/local/dl build/local/release build/local/login-server
   curl -fsSL -o build/local/dl/otservbr.otbm        $base/otservbr.otbm
   curl -fsSL -o build/local/dl/canary-linux-release.zip $base/canary-linux-release.zip
   unzip -q build/local/dl/canary-linux-release.zip -d build/local/release
   curl -fsSL -o build/local/dl/login-server.tar.gz \
     https://github.com/opentibiabr/login-server/releases/download/v1.1.3/login-server-v1.1.3-linux-amd64.tar.gz
   tar -xzf build/local/dl/login-server.tar.gz -C build/local/login-server
   cp build/local/dl/otservbr.otbm data-otservbr-global/world/otservbr.otbm
   ```

3. Create the database, import the schema and test accounts, and write `config.lua` and the
   login webservice environment:

   ```bash
   bash tools/local-wsl/canary-bootstrap.sh
   ```

4. Start the services:

   ```bash
   systemctl --user start canary.service canary-login.service
   ```

5. Verify. Loading the global map takes about 20 seconds.

   ```bash
   journalctl --user -u canary.service -n 5 -o cat          # ends with "Canary server online!"
   ss -ltn | grep -E ':(3306|727[123]|8088)'          # all on 127.0.0.1
   curl -s -X POST http://127.0.0.1:8088/login.php -H 'Content-Type: application/json' \
     -d '{"type":"login","email":"@test1","password":"test"}' | head -c 400
   ```

## Client

- HTTP login against `http://127.0.0.1:8088/login.php` (the port in that URL is used for the login
  request; the game port comes from the login response).
- Client version 1511.
- A test account: `@test1` with password `test`. The password is the public upstream default, so
  change it before anyone else can reach the server.

## Operating

```bash
wsl -e systemctl --user status canary.service canary-login.service canary-db.service
wsl -e systemctl --user restart canary.service     # after editing data packs or config.lua
wsl -e systemctl --user stop canary-db.service     # stops everything, including the database
```

## Limits

- The server binary is upstream's release build. Local changes to `data/`, `data-canary/`,
  `data-otservbr-global/` and `config.lua` apply after a restart; changes to C++ need a local build.
- The unit files hard-code `~/projects/canary`. The bootstrap script rewrites the path when
  `CANARY_HOME` is set.
- The real map is derived from CipSoft's game data. Review that before redistributing it.
