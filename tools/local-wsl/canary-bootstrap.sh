#!/bin/bash -e
# Native WSL bootstrap for Canary: private MariaDB, schema, test accounts, config.lua, login-server env.
# Run from anywhere. Set CANARY_HOME if the clone is not at ~/projects/canary.
P="${CANARY_HOME:-$HOME/projects/canary}"
R="$P/build/local/runtime"
SOCK="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/canary/mariadb.sock"
DEFAULT_HOME="$HOME/projects/canary"
umask 077

mkdir -p "$R/db" "$HOME/.config/systemd/user"
cd "$P"

if [ ! -f build/local/release/canary ]; then
    echo "build/local/release/canary is missing; see docs/local-wsl-setup.md" >&2
    exit 1
fi
if [ ! -f build/local/login-server/login-server ]; then
    echo "build/local/login-server/login-server is missing; see docs/local-wsl-setup.md" >&2
    exit 1
fi

if [ ! -d "$R/db/mysql" ]; then
    echo "== initialising MariaDB data dir"
    mariadb-install-db --datadir="$R/db" --auth-root-authentication-method=normal --skip-test-db
else
    echo "== MariaDB data dir already initialised"
fi

for u in canary-db.service canary.service canary-login.service; do
    sed "s|%h/projects/canary|$P|" "tools/local-wsl/systemd/$u" > "$R/$u"
    chmod 600 "$R/$u"
    ln -sfn "$R/$u" "$HOME/.config/systemd/user/$u"
done
systemctl --user daemon-reload
systemctl --user enable canary.service canary-login.service >/dev/null 2>&1 || true

echo "== starting database"
systemctl --user restart canary-db.service
for _ in $(seq 1 40); do
    if mariadb --protocol=socket --socket="$SOCK" -u root -e "SELECT 1" >/dev/null 2>&1; then
        break
    fi
    sleep 1
done
echo "MariaDB: $(mariadb --protocol=socket --socket="$SOCK" -u root -N -e 'SELECT VERSION()')"

if [ -s "$R/db-password.txt" ]; then
    . "$R/db-password.txt"
else
    PW=$(head -c 24 /dev/urandom | base64 | tr -d '/+=' | head -c 32)
    printf 'PW=%s\n' "$PW" > "$R/db-password.txt"
fi

mariadb --protocol=socket --socket="$SOCK" -u root <<SQL
CREATE DATABASE IF NOT EXISTS \`canary\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS 'canary'@'127.0.0.1' IDENTIFIED BY '$PW';
CREATE USER IF NOT EXISTS 'canary'@'localhost' IDENTIFIED BY '$PW';
ALTER USER 'canary'@'127.0.0.1' IDENTIFIED BY '$PW';
ALTER USER 'canary'@'localhost' IDENTIFIED BY '$PW';
GRANT ALL PRIVILEGES ON \`canary\`.* TO 'canary'@'127.0.0.1';
GRANT ALL PRIVILEGES ON \`canary\`.* TO 'canary'@'localhost';
FLUSH PRIVILEGES;
SQL

if ! mariadb --protocol=socket --socket="$SOCK" -u root canary -e 'SHOW TABLES LIKE "server_config"' | grep -q server_config; then
    echo "== importing schema"
    mariadb --protocol=socket --socket="$SOCK" -u root canary < "$P/schema.sql"
    echo "== importing test accounts"
    mariadb --protocol=socket --socket="$SOCK" -u root canary < "$P/docker/data/01-test_account.sql"
    mariadb --protocol=socket --socket="$SOCK" -u root canary < "$P/docker/data/02-test_account_players.sql"
else
    echo "== schema already present"
fi
echo "accounts=$(mariadb --protocol=socket --socket="$SOCK" -u root canary -N -e 'SELECT COUNT(*) FROM accounts') players=$(mariadb --protocol=socket --socket="$SOCK" -u root canary -N -e 'SELECT COUNT(*) FROM players')"

[ -f config.lua ] || cp config.lua.dist config.lua

setcfg() {
    python3 - "$1" "$2" <<'PY'
import re
import sys

key, val = sys.argv[1], sys.argv[2]
path = 'config.lua'
text = open(path, encoding='utf-8').read()
new, count = re.subn(r'(?m)^%s\s*=.*$' % re.escape(key), '%s = %s' % (key, val), text)
if count == 0:
    new = text.rstrip('\n') + '\n%s = %s\n' % (key, val)
open(path, 'w', encoding='utf-8').write(new)
PY
}

setcfg mysqlHost '"127.0.0.1"'
setcfg mysqlUser '"canary"'
setcfg mysqlPass "\"$PW\""
setcfg mysqlDatabase '"canary"'
setcfg mysqlPort 3306
setcfg mysqlSock '""'
setcfg ip '"127.0.0.1"'
setcfg serverName '"Canary"'
setcfg worldType '"no-pvp"'
setcfg bindOnlyGlobalAddress true
setcfg loginProtocolPort 7271
setcfg gameProtocolPort 7272
setcfg statusProtocolPort 7273
setcfg dataPackDirectory '"data-otservbr-global"'
setcfg toggleDownloadMap false

cat > "$R/login-server.env" <<EOF
LOGIN_IP=127.0.0.1
LOGIN_HTTP_PORT=8088
LOGIN_GRPC_PORT=9090
MYSQL_HOST=127.0.0.1
MYSQL_PORT=3306
MYSQL_DBNAME=canary
MYSQL_USER=canary
MYSQL_PASS=$PW
SERVER_NAME=Canary
SERVER_IP=127.0.0.1
SERVER_PORT=7272
SERVER_LOCATION=BRA
RATE_LIMITER_RATE=2
RATE_LIMITER_BURST=5
EOF

echo "== config.lua changes vs dist"
diff <(grep -vE '^\s*(--|$)' config.lua.dist) <(grep -vE '^\s*(--|$)' config.lua) | grep -E '^[<>]' | sed -E 's/(mysqlPass = ).*/\1"<redacted>"/' || true
echo "== bootstrap finished; start with: systemctl --user start canary.service canary-login.service"
