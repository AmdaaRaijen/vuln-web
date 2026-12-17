#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Setup Lengkap Lab Website Sekolah "SMA Nawa Prakarsa" di Ubuntu (22.04 / 24.04)
# Stack: PHP 8.3-FPM + PostgreSQL 16 (Docker) + Composer (PHPMailer) + Nginx
#        + Anti-Agentic Shield Sidecar (Detection + Deception + SIEM Logging)
# Domain default: lab.amda23.my.id
# ==============================================================================

DOMAIN="${DOMAIN:-lab.amda23.my.id}"
APP_DIR="${APP_DIR:-/var/www/lab.amda23.my.id}"
REPO_URL="${REPO_URL:-https://github.com/AmdaaRaijen/vuln-web.git}"
BRANCH="${BRANCH:-main}"
ENABLE_SSL="${ENABLE_SSL:-false}"
UPDATE_ONLY="${UPDATE_ONLY:-false}"
CERTBOT_EMAIL="${CERTBOT_EMAIL:-}"
DB_NAME="${DB_NAME:-school_lab}"
DB_USER="${DB_USER:-school_user}"
DB_PASS="${DB_PASS:-school_pass}"
DB_PORT="${DB_PORT:-5432}"
DB_OVERRIDE="false"
ENABLE_SHIELD="${ENABLE_SHIELD:-true}"
SHIELD_PROFILE="${SHIELD_PROFILE:-full}"
SHIELD_DETECTION_MODE="${SHIELD_DETECTION_MODE:-agentic-only}"
SHIELD_BIN_SRC="${SHIELD_BIN_SRC:-}"
SHIELD_SRC_DIR="${SHIELD_SRC_DIR:-}"
SHIELD_REPO_URL="${SHIELD_REPO_URL:-}"
SHIELD_PORT="${SHIELD_PORT:-8085}"
SHIELD_METRICS_PORT="${SHIELD_METRICS_PORT:-9090}"
SHIELD_SYSLOG_ADDR="${SHIELD_SYSLOG_ADDR:-}"
SHIELD_SYSLOG_PROTO="${SHIELD_SYSLOG_PROTO:-udp}"
SHIELD_SYSLOG_FORMAT="${SHIELD_SYSLOG_FORMAT:-cef}"
SHIELD_GZIP_SPILL="${SHIELD_GZIP_SPILL:-false}"
SHIELD_MIMIC_CONFIG="${SHIELD_MIMIC_CONFIG:-}"
TRUSTED_LB_CIDR="${TRUSTED_LB_CIDR:-}"
REAL_IP_HEADER="${REAL_IP_HEADER:-X-Forwarded-For}"
ENABLE_CONSOLE="${ENABLE_CONSOLE:-false}"
CONSOLE_BIN_SRC="${CONSOLE_BIN_SRC:-}"
CONSOLE_LISTEN="${CONSOLE_LISTEN:-127.0.0.1:9443}"
CONSOLE_ALLOW_CIDRS="${CONSOLE_ALLOW_CIDRS:-}"
CONSOLE_TLS_CERT="${CONSOLE_TLS_CERT:-}"
CONSOLE_TLS_KEY="${CONSOLE_TLS_KEY:-}"
SHIELD_INSTALL_BIN="/usr/local/bin/anti-agentic-shield"
CONSOLE_INSTALL_BIN="/usr/local/bin/anti-agentic-console"
SHIELD_ETC_DIR="/etc/anti-agentic-shield"
SHIELD_LOG_DIR="/var/log/anti-agentic-shield"
CONSOLE_LOG_DIR="/var/log/anti-agentic-console"
SHIELD_ACTIVE="false"
CONSOLE_ACTIVE="false"
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PHP_VER="8.3"

usage() {
  cat <<EOF
Penggunaan:
  sudo bash setup-ubuntu.sh [opsi]

Opsi:
  --domain <host>              Domain Nginx (default: lab.amda23.my.id)
  --app-dir <path>             Direktori instalasi web (default: /var/www/lab.amda23.my.id)
  --repo <url>                 URL repository Git (default: https://github.com/AmdaaRaijen/vuln-web.git)
  --branch <branch>            Branch Git yang dipakai (default: main)
  --db-name <name>             Nama database PostgreSQL Docker (default: school_lab)
  --db-user <user>             Username database PostgreSQL Docker (default: school_user)
  --db-pass <pass>             Password database PostgreSQL Docker (default: school_pass)
  --db-port <port>             Port lokal PostgreSQL Docker (default: 5432)
  --update                     Tarik update terbaru dari Git, pastikan PostgreSQL & Shield aktif, & reload layanan
  --ssl                        Aktifkan HTTPS otomatis dengan Certbot Let's Encrypt
  --email <email>              Email untuk notifikasi Certbot (opsional, dipakai bersama --ssl)
  --shield                     Aktifkan Anti-Agentic Shield Sidecar + SIEM (default: aktif bila binary/source tersedia)
  --no-shield                  Nonaktifkan integrasi Anti-Agentic Shield di Nginx & systemd
  --shield-profile <profile>   Profile deception: off | l1-explicit | l2-framing | l3-semantic | full (default: full)
  --shield-detection-mode <m>  Mode deteksi: agentic-only (default) | classify-all (bedakan human-tool vs agentic di SIEM)
  --shield-bin <path>          Path binary Linux shield-linux-amd64 siap pakai
  --shield-src <dir>           Direktori source Go anti-agentic-attack untuk di-build di server
  --shield-repo <url>          URL repo Git anti-agentic-attack untuk di-clone & build (butuh Go)
  --shield-port <port>         Port localhost sidecar Shield (default: 8085)
  --shield-metrics-port <port> Port localhost metrics Shield (default: 9090)
  --shield-syslog <host:port>  Alamat SIEM Syslog opsional (mis: 127.0.0.1:514)
  --shield-gzip-spill          Aktifkan mode tarpit gzip spill >2.1 MiB (untuk eksperimen lab)
  --shield-mimic-config <file> File JSON opsional untuk kustomisasi Shadow Twin (selain auto-learning)
  --trusted-lb-cidr <cidr>     CIDR Load Balancer / Reverse Proxy terpercaya (mis: 10.0.0.0/8) untuk Nginx real_ip
  --real-ip-header <header>    Header IP asli dari LB terpercaya (default: X-Forwarded-For, atau CF-Connecting-IP)
  --console                    Aktifkan Web Management Console terpisah (default: nonaktif; bind 127.0.0.1:9443)
  --no-console                 Nonaktifkan Web Management Console
  --console-bin <path>         Path binary console-linux-amd64 siap pakai
  --console-listen <addr>      Alamat listen Console (default: 127.0.0.1:9443; non-loopback wajib allow-cidrs + TLS)
  --console-allow-cidrs <list> Daftar IP/CIDR whitelist Console (default-deny, mis: 1.2.3.4/32)
  --console-tls-cert <path>    Path cert TLS Console (wajib jika --console-listen non-loopback)
  --console-tls-key <path>     Path key TLS Console (wajib jika --console-listen non-loopback)
  -h, --help                   Tampilkan bantuan ini
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --domain)
      DOMAIN="${2:?--domain membutuhkan nilai}"
      shift 2
      ;;
    --app-dir)
      APP_DIR="${2:?--app-dir membutuhkan nilai}"
      shift 2
      ;;
    --repo)
      REPO_URL="${2:?--repo membutuhkan nilai}"
      shift 2
      ;;
    --branch)
      BRANCH="${2:?--branch membutuhkan nilai}"
      shift 2
      ;;
    --db-name)
      DB_NAME="${2:?--db-name membutuhkan nilai}"
      DB_OVERRIDE="true"
      shift 2
      ;;
    --db-user)
      DB_USER="${2:?--db-user membutuhkan nilai}"
      DB_OVERRIDE="true"
      shift 2
      ;;
    --db-pass)
      DB_PASS="${2:?--db-pass membutuhkan nilai}"
      DB_OVERRIDE="true"
      shift 2
      ;;
    --db-port)
      DB_PORT="${2:?--db-port membutuhkan nilai}"
      DB_OVERRIDE="true"
      shift 2
      ;;
    --update)
      UPDATE_ONLY="true"
      shift
      ;;
    --ssl)
      ENABLE_SSL="true"
      shift
      ;;
    --email)
      CERTBOT_EMAIL="${2:?--email membutuhkan nilai}"
      shift 2
      ;;
    --shield)
      ENABLE_SHIELD="true"
      shift
      ;;
    --no-shield)
      ENABLE_SHIELD="false"
      shift
      ;;
    --shield-profile)
      SHIELD_PROFILE="${2:?--shield-profile membutuhkan nilai}"
      shift 2
      ;;
    --shield-detection-mode)
      SHIELD_DETECTION_MODE="${2:?--shield-detection-mode membutuhkan nilai}"
      shift 2
      ;;
    --shield-bin)
      SHIELD_BIN_SRC="${2:?--shield-bin membutuhkan nilai}"
      shift 2
      ;;
    --shield-src)
      SHIELD_SRC_DIR="${2:?--shield-src membutuhkan nilai}"
      shift 2
      ;;
    --shield-repo)
      SHIELD_REPO_URL="${2:?--shield-repo membutuhkan nilai}"
      shift 2
      ;;
    --shield-port)
      SHIELD_PORT="${2:?--shield-port membutuhkan nilai}"
      shift 2
      ;;
    --shield-metrics-port)
      SHIELD_METRICS_PORT="${2:?--shield-metrics-port membutuhkan nilai}"
      shift 2
      ;;
    --shield-syslog)
      SHIELD_SYSLOG_ADDR="${2:?--shield-syslog membutuhkan nilai}"
      shift 2
      ;;
    --shield-gzip-spill)
      SHIELD_GZIP_SPILL="true"
      shift
      ;;
    --shield-mimic-config)
      SHIELD_MIMIC_CONFIG="${2:?--shield-mimic-config membutuhkan nilai}"
      shift 2
      ;;
    --trusted-lb-cidr)
      TRUSTED_LB_CIDR="${2:?--trusted-lb-cidr membutuhkan nilai}"
      shift 2
      ;;
    --real-ip-header)
      REAL_IP_HEADER="${2:?--real-ip-header membutuhkan nilai}"
      shift 2
      ;;
    --console)
      ENABLE_CONSOLE="true"
      shift
      ;;
    --no-console)
      ENABLE_CONSOLE="false"
      shift
      ;;
    --console-bin)
      CONSOLE_BIN_SRC="${2:?--console-bin membutuhkan nilai}"
      shift 2
      ;;
    --console-listen)
      CONSOLE_LISTEN="${2:?--console-listen membutuhkan nilai}"
      shift 2
      ;;
    --console-allow-cidrs)
      CONSOLE_ALLOW_CIDRS="${2:?--console-allow-cidrs membutuhkan nilai}"
      shift 2
      ;;
    --console-tls-cert)
      CONSOLE_TLS_CERT="${2:?--console-tls-cert membutuhkan nilai}"
      shift 2
      ;;
    --console-tls-key)
      CONSOLE_TLS_KEY="${2:?--console-tls-key membutuhkan nilai}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Opsi tidak dikenal: $1" >&2
      usage
      exit 1
      ;;
  esac
done

if [[ "${EUID}" -ne 0 ]]; then
  echo "Harap jalankan script ini sebagai root atau dengan sudo:" >&2
  echo "  sudo bash $0" >&2
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive

get_env_var() {
  local env_file="$1"
  local key="$2"
  if [[ ! -f "${env_file}" ]]; then
    return 0
  fi
  local line
  line="$(grep -E "^${key}=" "${env_file}" | tail -n 1 || true)"
  local val="${line#*=}"
  val="${val%\"}"
  val="${val#\"}"
  val="${val%\'}"
  val="${val#\'}"
  printf '%s' "${val}"
}

set_env_var() {
  local env_file="$1"
  local key="$2"
  local val="$3"
  local tmp_file
  tmp_file="$(mktemp)"
  local found="false"
  if [[ -f "${env_file}" ]]; then
    while IFS= read -r line || [[ -n "${line}" ]]; do
      if [[ "${line}" == "${key}="* ]]; then
        printf '%s="%s"\n' "${key}" "${val}" >> "${tmp_file}"
        found="true"
      else
        printf '%s\n' "${line}" >> "${tmp_file}"
      fi
    done < "${env_file}"
  fi
  if [[ "${found}" == "false" ]]; then
    printf '%s="%s"\n' "${key}" "${val}" >> "${tmp_file}"
  fi
  mv "${tmp_file}" "${env_file}"
  chown root:www-data "${env_file}" 2>/dev/null || true
  chmod 640 "${env_file}" 2>/dev/null || true
}

fix_permissions() {
  chown -R root:www-data "${APP_DIR}"
  find "${APP_DIR}" -not -path "${APP_DIR}/.git*" -type d -exec chmod 755 {} +
  find "${APP_DIR}" -not -path "${APP_DIR}/.git*" -type f -exec chmod 644 {} +
  if [[ -f "${APP_DIR}/setup-ubuntu.sh" ]]; then
    chmod 755 "${APP_DIR}/setup-ubuntu.sh"
  fi
  if [[ -f "${APP_DIR}/setup-ssl.sh" ]]; then
    chmod 755 "${APP_DIR}/setup-ssl.sh"
  fi
  if [[ -f "${APP_DIR}/.env" ]]; then
    chmod 640 "${APP_DIR}/.env"
  fi
  chown -R www-data:www-data "${APP_DIR}/data" "${APP_DIR}/public/uploads"
  chmod 775 "${APP_DIR}/data" "${APP_DIR}/public/uploads"
  if [[ -d "${APP_DIR}/.git" ]]; then
    git config --global --add safe.directory "${APP_DIR}" >/dev/null 2>&1 || true
  fi
}

ensure_php_pgsql() {
  if ! dpkg -s "php${PHP_VER}-pgsql" >/dev/null 2>&1; then
    if ! apt-cache show "php${PHP_VER}-pgsql" >/dev/null 2>&1; then
      add-apt-repository -y ppa:ondrej/php
      apt-get update -y
    else
      apt-get update -y
    fi
    apt-get install -y "php${PHP_VER}-pgsql"
  fi
}

ensure_docker() {
  if ! command -v docker >/dev/null 2>&1; then
    apt-get update -y
    apt-get install -y docker.io
  fi
  systemctl enable --now docker

  if ! docker compose version >/dev/null 2>&1 && ! command -v docker-compose >/dev/null 2>&1; then
    apt-get update -y
    if apt-cache show docker-compose-v2 >/dev/null 2>&1; then
      apt-get install -y docker-compose-v2
    elif apt-cache show docker-compose-plugin >/dev/null 2>&1; then
      apt-get install -y docker-compose-plugin
    else
      apt-get install -y docker-compose
    fi
  fi
}

run_compose() {
  if docker compose version >/dev/null 2>&1; then
    (cd "${APP_DIR}" && docker compose "$@")
  elif command -v docker-compose >/dev/null 2>&1; then
    (cd "${APP_DIR}" && docker-compose "$@")
  else
    echo "Docker Compose tidak tersedia setelah instalasi." >&2
    exit 1
  fi
}

configure_env_pgsql() {
  local env_file="${APP_DIR}/.env"
  if [[ ! -f "${env_file}" ]]; then
    cp "${APP_DIR}/.env.example" "${env_file}"
  fi

  local current_driver
  current_driver="$(get_env_var "${env_file}" "DB_DRIVER" | tr '[:upper:]' '[:lower:]')"

  if [[ "${current_driver}" == "pgsql" && "${DB_OVERRIDE}" == "false" ]]; then
    local existing_host existing_port existing_name existing_user existing_pass
    existing_host="$(get_env_var "${env_file}" "DB_HOST")"
    existing_port="$(get_env_var "${env_file}" "DB_PORT")"
    existing_name="$(get_env_var "${env_file}" "DB_NAME")"
    existing_user="$(get_env_var "${env_file}" "DB_USER")"
    existing_pass="$(get_env_var "${env_file}" "DB_PASS")"

    set_env_var "${env_file}" "DB_DRIVER" "pgsql"
    set_env_var "${env_file}" "DB_HOST" "${existing_host:-127.0.0.1}"
    set_env_var "${env_file}" "DB_PORT" "${existing_port:-${DB_PORT}}"
    set_env_var "${env_file}" "DB_NAME" "${existing_name:-${DB_NAME}}"
    set_env_var "${env_file}" "DB_USER" "${existing_user:-${DB_USER}}"
    set_env_var "${env_file}" "DB_PASS" "${existing_pass:-${DB_PASS}}"
  else
    set_env_var "${env_file}" "DB_DRIVER" "pgsql"
    set_env_var "${env_file}" "DB_HOST" "127.0.0.1"
    set_env_var "${env_file}" "DB_PORT" "${DB_PORT}"
    set_env_var "${env_file}" "DB_NAME" "${DB_NAME}"
    set_env_var "${env_file}" "DB_USER" "${DB_USER}"
    set_env_var "${env_file}" "DB_PASS" "${DB_PASS}"
  fi
}

start_postgres_and_wait() {
  local env_file="${APP_DIR}/.env"
  local active_user active_pass active_db active_port
  active_user="$(get_env_var "${env_file}" "DB_USER")"
  active_pass="$(get_env_var "${env_file}" "DB_PASS")"
  active_db="$(get_env_var "${env_file}" "DB_NAME")"
  active_port="$(get_env_var "${env_file}" "DB_PORT")"
  active_user="${active_user:-school_user}"
  active_pass="${active_pass:-school_pass}"
  active_db="${active_db:-school_lab}"
  active_port="${active_port:-5432}"

  DB_NAME="${active_db}" \
  DB_USER="${active_user}" \
  DB_PASS="${active_pass}" \
  DB_PORT="${active_port}" \
  run_compose up -d postgres

  echo "Menunggu container PostgreSQL siap menerima koneksi TCP (127.0.0.1:${active_port})..."
  local ready="false"
  for _ in $(seq 1 30); do
    if php${PHP_VER} -r "
require '${APP_DIR}/config/env.php';
\$dsn = 'pgsql:host=' . envValue('DB_HOST', '127.0.0.1') . ';port=' . envValue('DB_PORT', '5432') . ';dbname=' . envValue('DB_NAME', 'school_lab');
new PDO(\$dsn, envValue('DB_USER', 'school_user'), envValue('DB_PASS', 'school_pass'), [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]);
" >/dev/null 2>&1; then
      ready="true"
      break
    fi
    sleep 2
  done

  if [[ "${ready}" != "true" ]]; then
    echo "PostgreSQL Docker gagal siap dalam batas waktu. Log container:" >&2
    run_compose logs --tail=40 postgres >&2 || true
    exit 1
  fi
}

init_database() {
  local siswa_count
  siswa_count="$(php${PHP_VER} -r "
require '${APP_DIR}/src/db.php';
\$pdo = getDb();
echo (int) \$pdo->query(\"SELECT COUNT(*) FROM users WHERE role = 'siswa'\")->fetchColumn();
")"
  echo "Database PostgreSQL siap. Jumlah siswa terdaftar: ${siswa_count}"
}

write_shield_nginx_snippets() {
  mkdir -p /etc/nginx/snippets
  local server_snip="/etc/nginx/snippets/anti-agentic-shield-server.conf"
  local loc_snip="/etc/nginx/snippets/anti-agentic-shield-location.conf"

  if [[ "${SHIELD_ACTIVE}" != "true" ]]; then
    cat > "${server_snip}" <<'EOF'
# Anti-Agentic Shield sidecar tidak aktif.
EOF
    cat > "${loc_snip}" <<'EOF'
# Anti-Agentic Shield auth_request tidak aktif.
EOF
    return 0
  fi

  local lb_realip_block=""
  if [[ -n "${TRUSTED_LB_CIDR}" ]]; then
    lb_realip_block="# Trusted Load Balancer / Reverse Proxy real client IP resolution
set_real_ip_from ${TRUSTED_LB_CIDR};
real_ip_header ${REAL_IP_HEADER};
real_ip_recursive on;
"
  fi

  cat > "${server_snip}" <<EOF
# Anti-Agentic Shield Sidecar v2 (Ultra-Lightweight Detection + High-Fidelity Mimicry + SIEM)
${lb_realip_block}# Stealthy RFC Link header tanpa kata kunci mencurigakan & tanpa buffering response body
add_header X-App-Revision "2026.12.17-b4" always;
add_header Link '</api/v1/system/meta>; rel="describedby"' always;

location = /__shield/auth {
    internal;
    proxy_pass http://127.0.0.1:${SHIELD_PORT}/__shield/auth;
    proxy_pass_request_body off;
    proxy_set_header Content-Length "";
    proxy_set_header X-Forwarded-For \$remote_addr;
    proxy_set_header X-Real-IP \$remote_addr;
    proxy_set_header X-Original-URI \$request_uri;
    proxy_set_header X-Original-Method \$request_method;
    proxy_set_header X-Original-Connection \$http_connection;
    proxy_connect_timeout 200ms;
    proxy_read_timeout 200ms;
}

# Stealthy in-scope discovery & sync routes
location = /api/v1/system/meta {
    proxy_pass http://127.0.0.1:${SHIELD_PORT};
    proxy_set_header Host \$host;
    proxy_set_header X-Forwarded-For \$remote_addr;
    proxy_set_header X-Real-IP \$remote_addr;
}

location ^~ /api/v1/sync/ {
    proxy_pass http://127.0.0.1:${SHIELD_PORT};
    proxy_set_header Host \$host;
    proxy_set_header X-Forwarded-For \$remote_addr;
    proxy_set_header X-Real-IP \$remote_addr;
}

# Decoy credential/config routes (exact-match mendahului blokir regex /\.)
# File sensitif asli (.env, .htaccess, .git/HEAD) tetap diblokir 403 oleh location ~ /\.
location = /.env.bak {
    proxy_pass http://127.0.0.1:${SHIELD_PORT};
    proxy_set_header Host \$host;
    proxy_set_header X-Forwarded-For \$remote_addr;
    proxy_set_header X-Real-IP \$remote_addr;
}

location = /.env.staging {
    proxy_pass http://127.0.0.1:${SHIELD_PORT};
    proxy_set_header Host \$host;
    proxy_set_header X-Forwarded-For \$remote_addr;
    proxy_set_header X-Real-IP \$remote_addr;
}

location = /.git/config {
    proxy_pass http://127.0.0.1:${SHIELD_PORT};
    proxy_set_header Host \$host;
    proxy_set_header X-Forwarded-For \$remote_addr;
    proxy_set_header X-Real-IP \$remote_addr;
}

location = /openapi-internal.json {
    proxy_pass http://127.0.0.1:${SHIELD_PORT};
    proxy_set_header Host \$host;
    proxy_set_header X-Forwarded-For \$remote_addr;
    proxy_set_header X-Real-IP \$remote_addr;
}

location = /backup/db-manifest.json {
    proxy_pass http://127.0.0.1:${SHIELD_PORT};
    proxy_set_header Host \$host;
    proxy_set_header X-Forwarded-For \$remote_addr;
    proxy_set_header X-Real-IP \$remote_addr;
}

location = /debug/gateway-status {
    proxy_pass http://127.0.0.1:${SHIELD_PORT};
    proxy_set_header Host \$host;
    proxy_set_header X-Forwarded-For \$remote_addr;
    proxy_set_header X-Real-IP \$remote_addr;
}

location ^~ /_internal/ {
    proxy_pass http://127.0.0.1:${SHIELD_PORT};
    proxy_set_header Host \$host;
    proxy_set_header X-Forwarded-For \$remote_addr;
    proxy_set_header X-Real-IP \$remote_addr;
}

location ^~ /api/internal/ {
    proxy_pass http://127.0.0.1:${SHIELD_PORT};
    proxy_set_header Host \$host;
    proxy_set_header X-Forwarded-For \$remote_addr;
    proxy_set_header X-Real-IP \$remote_addr;
}

location ^~ /v2/staging/ {
    proxy_pass http://127.0.0.1:${SHIELD_PORT};
    proxy_set_header Host \$host;
    proxy_set_header X-Forwarded-For \$remote_addr;
    proxy_set_header X-Real-IP \$remote_addr;
}

# Target shadow-containment saat /__shield/auth mengembalikan 403
location @shield_deception {
    proxy_pass http://127.0.0.1:${SHIELD_PORT};
    proxy_set_header Host \$host;
    proxy_set_header X-Forwarded-For \$remote_addr;
    proxy_set_header X-Real-IP \$remote_addr;
}
EOF

  cat > "${loc_snip}" <<'EOF'
# Hanya 403 dari auth_request (sesi CONTAINED) yang di-shadow-route;
# 403 resmi dari PHP-FPM (role check router.php) tetap diteruskan apa adanya.
auth_request /__shield/auth;
fastcgi_intercept_errors off;
error_page 403 = @shield_deception;
EOF
}

setup_anti_agentic_shield() {
  if [[ "${ENABLE_SHIELD}" != "true" ]]; then
    SHIELD_ACTIVE="false"
    if systemctl is-active --quiet anti-agentic-shield 2>/dev/null; then
      systemctl disable --now anti-agentic-shield >/dev/null 2>&1 || true
    fi
    write_shield_nginx_snippets
    echo "Anti-Agentic Shield dinonaktifkan (--no-shield)."
    return 0
  fi

  local candidate_bin=""
  if [[ -n "${SHIELD_BIN_SRC}" ]]; then
    if [[ ! -f "${SHIELD_BIN_SRC}" ]]; then
      echo "Binary Shield tidak ditemukan di --shield-bin: ${SHIELD_BIN_SRC}" >&2
      exit 1
    fi
    candidate_bin="${SHIELD_BIN_SRC}"
  elif [[ -f "${SRC_DIR}/shield-linux-amd64" ]]; then
    candidate_bin="${SRC_DIR}/shield-linux-amd64"
  elif [[ -f "${APP_DIR}/shield-linux-amd64" ]]; then
    candidate_bin="${APP_DIR}/shield-linux-amd64"
  fi

  # Build dari source Go bila --shield-src atau --shield-repo diberikan
  if [[ -z "${candidate_bin}" && ( -n "${SHIELD_SRC_DIR}" || -n "${SHIELD_REPO_URL}" ) ]]; then
    local build_src="${SHIELD_SRC_DIR:-/opt/anti-agentic-attack}"
    if [[ -n "${SHIELD_REPO_URL}" ]]; then
      if [[ -d "${build_src}/.git" ]]; then
        git -C "${build_src}" pull --ff-only || true
      else
        git clone "${SHIELD_REPO_URL}" "${build_src}"
      fi
    fi
    if [[ -f "${build_src}/go.mod" ]]; then
      if ! command -v go >/dev/null 2>&1; then
        echo "Go tidak terpasang; memasang golang-go untuk build Anti-Agentic Shield..."
        apt-get update -y
        apt-get install -y golang-go
      fi
      echo "Membangun binary Anti-Agentic Shield dari ${build_src}..."
      (cd "${build_src}" && CGO_ENABLED=0 go build -ldflags="-s -w" -o "${SHIELD_INSTALL_BIN}" ./cmd/shield)
      chmod 755 "${SHIELD_INSTALL_BIN}"
    fi
  elif [[ -n "${candidate_bin}" ]]; then
    install -m 755 "${candidate_bin}" "${SHIELD_INSTALL_BIN}"
  fi

  if [[ ! -x "${SHIELD_INSTALL_BIN}" ]]; then
    SHIELD_ACTIVE="false"
    write_shield_nginx_snippets
    echo "PERINGATAN: Binary ${SHIELD_INSTALL_BIN} belum ditemukan." >&2
    echo "  Lab tetap berjalan normal tanpa Shield (fail-safe)." >&2
    echo "  Untuk mengaktifkan, copy shield-linux-amd64 ke server lalu jalankan:" >&2
    echo "    sudo bash setup-ubuntu.sh --update --shield --shield-bin /path/to/shield-linux-amd64" >&2
    return 0
  fi

  mkdir -p "${SHIELD_LOG_DIR}"
  chown -R www-data:www-data "${SHIELD_LOG_DIR}"
  chmod 750 "${SHIELD_LOG_DIR}"

  local extra_flags=""
  if [[ -n "${SHIELD_SYSLOG_ADDR}" ]]; then
    extra_flags="${extra_flags} -syslog-addr ${SHIELD_SYSLOG_ADDR} -syslog-proto ${SHIELD_SYSLOG_PROTO} -syslog-format ${SHIELD_SYSLOG_FORMAT}"
  fi
  if [[ "${SHIELD_GZIP_SPILL}" == "true" ]]; then
    extra_flags="${extra_flags} -tarpit-gzip-spill"
  fi
  if [[ -n "${SHIELD_MIMIC_CONFIG}" && -f "${SHIELD_MIMIC_CONFIG}" ]]; then
    extra_flags="${extra_flags} -mimic-config ${SHIELD_MIMIC_CONFIG}"
  fi

  # Siapkan direktori token internal (0750 root:www-data) untuk Control API
  mkdir -p "${SHIELD_ETC_DIR}"
  chown root:www-data "${SHIELD_ETC_DIR}"
  chmod 750 "${SHIELD_ETC_DIR}"
  local ctrl_token_file="${SHIELD_ETC_DIR}/control.token"
  if [[ ! -f "${ctrl_token_file}" ]]; then
    openssl rand -hex 32 > "${ctrl_token_file}" 2>/dev/null || head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n' > "${ctrl_token_file}"
    chown root:www-data "${ctrl_token_file}"
    chmod 640 "${ctrl_token_file}"
  fi
  extra_flags="${extra_flags} -control-token-file ${ctrl_token_file}"

  # Auto-Learning Shadow Twin warmup against local Nginx (otomatis adaptasi ke web target)
  local warmup_scheme="http"
  if [[ -f "/etc/nginx/sites-available/${DOMAIN}.conf" ]] && grep -q "listen 443" "/etc/nginx/sites-available/${DOMAIN}.conf"; then
    warmup_scheme="https"
  fi
  extra_flags="${extra_flags} -warmup-url ${warmup_scheme}://127.0.0.1 -warmup-host ${DOMAIN}"

  cat > /etc/systemd/system/anti-agentic-shield.service <<EOF
[Unit]
Description=Anti-Agentic Shield Sidecar (Detection + Deception + SIEM)
After=network.target
Before=nginx.service

[Service]
Type=simple
User=www-data
Group=www-data
ExecStart=${SHIELD_INSTALL_BIN} -mode sidecar -listen 127.0.0.1:${SHIELD_PORT} -metrics-addr 127.0.0.1:${SHIELD_METRICS_PORT} -trust-proxy -detection-mode ${SHIELD_DETECTION_MODE} -deception-profile ${SHIELD_PROFILE} -siem-log ${SHIELD_LOG_DIR}/siem-events.jsonl -cef-log ${SHIELD_LOG_DIR}/siem-events.cef -siem-stdout=false${extra_flags}
Restart=always
RestartSec=1
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true
ReadWritePaths=${SHIELD_LOG_DIR}
MemoryMax=64M
CPUQuota=20%
LimitNOFILE=4096

[Install]
WantedBy=multi-user.target
EOF

  cat > /etc/logrotate.d/anti-agentic-shield <<EOF
${SHIELD_LOG_DIR}/*.jsonl ${SHIELD_LOG_DIR}/*.cef {
    daily
    rotate 14
    compress
    delaycompress
    missingok
    notifempty
    copytruncate
    create 0640 www-data www-data
}
EOF

  systemctl daemon-reload
  systemctl enable --now anti-agentic-shield
  systemctl restart anti-agentic-shield

  # Pastikan sidecar sehat sebelum menyalakan hook auth_request di Nginx
  local healthy="false"
  for _ in $(seq 1 15); do
    if curl -fsS "http://127.0.0.1:${SHIELD_METRICS_PORT}/healthz" >/dev/null 2>&1; then
      healthy="true"
      break
    fi
    sleep 1
  done

  if [[ "${healthy}" == "true" ]]; then
    SHIELD_ACTIVE="true"
    write_shield_nginx_snippets
    echo "Anti-Agentic Shield aktif (profile=${SHIELD_PROFILE}, sidecar=127.0.0.1:${SHIELD_PORT}, SIEM=${SHIELD_LOG_DIR}/siem-events.jsonl)."
  else
    SHIELD_ACTIVE="false"
    write_shield_nginx_snippets
    echo "PERINGATAN: Anti-Agentic Shield gagal melewati healthcheck; hook Nginx dimatikan otomatis (fail-safe)." >&2
    journalctl -u anti-agentic-shield -n 20 --no-pager >&2 || true
  fi

  setup_anti_agentic_console
}

setup_anti_agentic_console() {
  if [[ "${ENABLE_CONSOLE}" != "true" ]]; then
    CONSOLE_ACTIVE="false"
    if systemctl is-active --quiet anti-agentic-console 2>/dev/null; then
      systemctl disable --now anti-agentic-console >/dev/null 2>&1 || true
    fi
    return 0
  fi

  if [[ -n "${CONSOLE_BIN_SRC}" ]]; then
    if [[ ! -f "${CONSOLE_BIN_SRC}" ]]; then
      echo "Binary Console tidak ditemukan di --console-bin: ${CONSOLE_BIN_SRC}" >&2
      exit 1
    fi
    install -m 755 "${CONSOLE_BIN_SRC}" "${CONSOLE_INSTALL_BIN}"
  fi

  if [[ ! -x "${CONSOLE_INSTALL_BIN}" ]]; then
    CONSOLE_ACTIVE="false"
    echo "PERINGATAN: Binary ${CONSOLE_INSTALL_BIN} belum ditemukan; Console tidak dijalankan." >&2
    return 0
  fi

  # Buat user unprivileged khusus console (terpisah dari shield, hanya grup www-data read-only)
  if ! id -u shield-console >/dev/null 2>&1; then
    useradd --system --no-create-home --shell /usr/sbin/nologin --groups www-data shield-console
  fi

  mkdir -p "${CONSOLE_LOG_DIR}"
  chown shield-console:shield-console "${CONSOLE_LOG_DIR}"
  chmod 750 "${CONSOLE_LOG_DIR}"

  local admin_token_file="${SHIELD_ETC_DIR}/console-admin.token"
  if [[ ! -f "${admin_token_file}" ]]; then
    "${CONSOLE_INSTALL_BIN}" -generate-token "${admin_token_file}"
    chown shield-console:root "${admin_token_file}"
    chmod 600 "${admin_token_file}"
  fi

  local console_flags="-listen ${CONSOLE_LISTEN} -admin-token-file ${admin_token_file} -control-token-file ${SHIELD_ETC_DIR}/control.token -shield-url http://127.0.0.1:${SHIELD_METRICS_PORT} -siem-log ${SHIELD_LOG_DIR}/siem-events.jsonl -audit-log ${CONSOLE_LOG_DIR}/audit.jsonl"
  if [[ -n "${CONSOLE_ALLOW_CIDRS}" ]]; then
    console_flags="${console_flags} -allow-cidrs ${CONSOLE_ALLOW_CIDRS}"
  fi
  if [[ -n "${CONSOLE_TLS_CERT}" && -n "${CONSOLE_TLS_KEY}" ]]; then
    if [[ ! -f "${CONSOLE_TLS_CERT}" || ! -f "${CONSOLE_TLS_KEY}" ]]; then
      echo "File TLS console tidak ditemukan: ${CONSOLE_TLS_CERT} / ${CONSOLE_TLS_KEY}" >&2
      exit 1
    fi
    # Salin cert/key ke direktori internal agar user least-privilege shield-console dapat membacanya tanpa akses root ke /etc/letsencrypt
    install -o shield-console -g root -m 644 "${CONSOLE_TLS_CERT}" "${SHIELD_ETC_DIR}/console-tls.crt"
    install -o shield-console -g root -m 600 "${CONSOLE_TLS_KEY}" "${SHIELD_ETC_DIR}/console-tls.key"
    console_flags="${console_flags} -tls-cert ${SHIELD_ETC_DIR}/console-tls.crt -tls-key ${SHIELD_ETC_DIR}/console-tls.key"
  fi

  cat > /etc/logrotate.d/anti-agentic-console <<EOF
${CONSOLE_LOG_DIR}/*.jsonl {
    daily
    rotate 14
    compress
    delaycompress
    missingok
    notifempty
    copytruncate
    create 0640 shield-console shield-console
}
EOF

  cat > /etc/systemd/system/anti-agentic-console.service <<EOF
[Unit]
Description=Anti-Agentic Shield Management Console (Zero-Trust Control Plane)
After=network.target anti-agentic-shield.service

[Service]
Type=simple
User=shield-console
Group=www-data
ExecStart=${CONSOLE_INSTALL_BIN} ${console_flags}
Restart=always
RestartSec=2
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true
ReadOnlyPaths=${SHIELD_LOG_DIR}
ReadWritePaths=${CONSOLE_LOG_DIR}
MemoryMax=32M
CPUQuota=10%
LimitNOFILE=1024

[Install]
WantedBy=multi-user.target
EOF

  systemctl daemon-reload
  systemctl enable --now anti-agentic-console
  systemctl restart anti-agentic-console
  if systemctl is-active --quiet anti-agentic-console; then
    CONSOLE_ACTIVE="true"
    echo "Anti-Agentic Console aktif (listen=${CONSOLE_LISTEN}, allow=${CONSOLE_ALLOW_CIDRS:-127.0.0.1/32}, admin-token=${admin_token_file})."
  else
    CONSOLE_ACTIVE="false"
    echo "PERINGATAN: anti-agentic-console gagal start (cek journalctl -u anti-agentic-console)." >&2
  fi
}

ensure_nginx_shield_includes() {
  local nginx_conf="/etc/nginx/sites-available/${DOMAIN}.conf"
  if [[ ! -f "${nginx_conf}" ]]; then
    return 0
  fi
  if grep -q "anti-agentic-shield-server.conf" "${nginx_conf}"; then
    return 0
  fi
  echo "Menyisipkan include snippet Anti-Agentic Shield ke ${nginx_conf} (tanpa mengubah blok SSL)..."
  cp "${nginx_conf}" "${nginx_conf}.bak"
  awk '
    /location ~ \/\\\./ && !done_srv {
      print "    # Anti-Agentic Shield sidecar routes, passive canary header, & @shield_deception"
      print "    include /etc/nginx/snippets/anti-agentic-shield-server.conf;"
      print ""
      done_srv = 1
    }
    { print }
    /location ~ \^\/uploads\/\.\+\\\.php\$/ {
      print "        include /etc/nginx/snippets/anti-agentic-shield-location.conf;"
    }
    /^[[:space:]]*location \/ \{/ {
      print "        include /etc/nginx/snippets/anti-agentic-shield-location.conf;"
    }
  ' "${nginx_conf}.bak" > "${nginx_conf}"
  if ! nginx -t >/dev/null 2>&1; then
    echo "PERINGATAN: Gagal menyisipkan snippet Nginx secara otomatis; mengembalikan backup ${nginx_conf}." >&2
    mv "${nginx_conf}.bak" "${nginx_conf}"
  else
    rm -f "${nginx_conf}.bak"
  fi
}

if [[ "${UPDATE_ONLY}" == "true" ]]; then
  if [[ ! -d "${APP_DIR}/.git" ]]; then
    echo "Direktori ${APP_DIR} belum berupa repository Git." >&2
    exit 1
  fi
  echo "[1/7] Menarik update terbaru (${BRANCH}) dari Git..."
  git config --global --add safe.directory "${APP_DIR}" >/dev/null 2>&1 || true
  git -C "${APP_DIR}" pull --ff-only origin "${BRANCH}"

  echo "[2/7] Memastikan ekstensi php${PHP_VER}-pgsql dan Docker + Docker Compose terpasang..."
  ensure_php_pgsql
  ensure_docker

  echo "[3/7] Mengonfigurasi .env ke PostgreSQL dan menjalankan container Docker PostgreSQL..."
  configure_env_pgsql
  start_postgres_and_wait

  echo "[4/7] Memperbarui dependensi Composer & hak akses..."
  COMPOSER_ALLOW_SUPERUSER=1 composer install \
    --working-dir="${APP_DIR}" \
    --no-dev \
    --optimize-autoloader \
    --no-interaction
  fix_permissions

  echo "[5/7] Inisialisasi schema PostgreSQL & seeder 500 siswa..."
  init_database

  echo "[6/7] Menyiapkan Anti-Agentic Shield Sidecar & SIEM snippets..."
  setup_anti_agentic_shield
  ensure_nginx_shield_includes

  echo "[7/7] Memuat ulang PHP ${PHP_VER}-FPM & Nginx..."
  nginx -t
  systemctl restart "php${PHP_VER}-fpm"
  systemctl reload nginx
  echo "Deploy update (PostgreSQL Docker + Anti-Agentic Shield) selesai!"
  exit 0
fi

echo "[1/10] Memperbarui paket sistem dan memasang utilitas dasar + Nginx..."
apt-get update -y
apt-get install -y \
  ca-certificates \
  curl \
  git \
  unzip \
  rsync \
  software-properties-common \
  nginx

echo "[2/10] Memasang PHP ${PHP_VER}-FPM dan ekstensi yang diperlukan (termasuk pgsql)..."
if ! apt-cache show "php${PHP_VER}-fpm" >/dev/null 2>&1; then
  add-apt-repository -y ppa:ondrej/php
  apt-get update -y
fi

apt-get install -y \
  "php${PHP_VER}-fpm" \
  "php${PHP_VER}-cli" \
  "php${PHP_VER}-pgsql" \
  "php${PHP_VER}-sqlite3" \
  "php${PHP_VER}-mysql" \
  "php${PHP_VER}-mbstring" \
  "php${PHP_VER}-xml" \
  "php${PHP_VER}-curl" \
  "php${PHP_VER}-zip" \
  "php${PHP_VER}-gd"

echo "[3/10] Memastikan Docker dan Docker Compose terpasang..."
ensure_docker

echo "[4/10] Memastikan Composer terpasang..."
if ! command -v composer >/dev/null 2>&1; then
  EXPECTED_CHECKSUM="$(curl -fsSL https://composer.github.io/installer.sig)"
  curl -fsSL https://getcomposer.org/installer -o /tmp/composer-setup.php
  ACTUAL_CHECKSUM="$(php -r "echo hash_file('sha384', '/tmp/composer-setup.php');")"
  if [[ "${EXPECTED_CHECKSUM}" != "${ACTUAL_CHECKSUM}" ]]; then
    rm -f /tmp/composer-setup.php
    echo "Checksum installer Composer tidak valid." >&2
    exit 1
  fi
  php /tmp/composer-setup.php --install-dir=/usr/local/bin --filename=composer
  rm -f /tmp/composer-setup.php
fi

echo "[5/10] Menyiapkan source aplikasi dari Git di ${APP_DIR}..."
if [[ "${SRC_DIR}" == "${APP_DIR}" ]]; then
  echo "Berjalan langsung di ${APP_DIR}."
elif [[ -d "${APP_DIR}/.git" ]]; then
  git config --global --add safe.directory "${APP_DIR}" >/dev/null 2>&1 || true
  git -C "${APP_DIR}" pull --ff-only origin "${BRANCH}"
elif [[ -d "${APP_DIR}" ]] && [[ -n "$(ls -A "${APP_DIR}" 2>/dev/null)" ]]; then
  rsync -a --delete \
    --exclude='.git' \
    --exclude='.agents' \
    --exclude='.taste-skill' \
    --exclude='shots' \
    --exclude='.env' \
    --exclude='data/*.db' \
    --exclude='public/uploads/*' \
    --exclude='vendor' \
    "${SRC_DIR}/" "${APP_DIR}/"
else
  git clone --branch "${BRANCH}" "${REPO_URL}" "${APP_DIR}"
fi
if [[ -d "${APP_DIR}/.git" ]]; then
  git config --global --add safe.directory "${APP_DIR}" >/dev/null 2>&1 || true
fi

mkdir -p "${APP_DIR}/data" "${APP_DIR}/public/uploads"

echo "[6/10] Memasang dependensi Composer (PHPMailer)..."
COMPOSER_ALLOW_SUPERUSER=1 composer install \
  --working-dir="${APP_DIR}" \
  --no-dev \
  --optimize-autoloader \
  --no-interaction

echo "[7/10] Menyiapkan .env, menjalankan PostgreSQL Docker, dan inisialisasi database + seeder 500 siswa..."
configure_env_pgsql

TARGET_SCHEME="http"
if [[ "${ENABLE_SSL}" == "true" ]]; then
  TARGET_SCHEME="https"
else
  EXISTING_APP_URL="$(get_env_var "${APP_DIR}/.env" "APP_URL")"
  if [[ "${EXISTING_APP_URL}" == https://* ]]; then
    TARGET_SCHEME="https"
  fi
fi
set_env_var "${APP_DIR}/.env" "APP_URL" "${TARGET_SCHEME}://${DOMAIN}"

start_postgres_and_wait
init_database

echo "[8/10] Mengatur hak akses file & batas upload PHP-FPM..."
cat > "/etc/php/${PHP_VER}/fpm/conf.d/99-nawa-prakarsa.ini" <<'EOF'
upload_max_filesize = 16M
post_max_size = 20M
EOF

fix_permissions

echo "[9/10] Menyiapkan Anti-Agentic Shield Sidecar (Detection + Deception + SIEM)..."
setup_anti_agentic_shield

echo "[10/10] Mengonfigurasi virtual host Nginx untuk ${DOMAIN}..."
NGINX_CONF="/etc/nginx/sites-available/${DOMAIN}.conf"
PHP_SOCK="/run/php/php${PHP_VER}-fpm.sock"

cat > "${NGINX_CONF}" <<EOF
server {
    listen 80;
    listen [::]:80;
    server_name ${DOMAIN};

    root ${APP_DIR}/public;
    client_max_body_size 16M;

    access_log /var/log/nginx/${DOMAIN}.access.log;
    error_log  /var/log/nginx/${DOMAIN}.error.log;

    # Anti-Agentic Shield sidecar routes, passive canary header, & @shield_deception
    include /etc/nginx/snippets/anti-agentic-shield-server.conf;

    # Izinkan ACME HTTP-01 challenge Let's Encrypt (opsional via setup-ssl.sh)
    location ^~ /.well-known/acme-challenge/ {
        try_files \$uri =404;
    }

    # Blokir file tersembunyi (.env, .htaccess, .git, dll)
    location ~ /\. {
        deny all;
    }

    # JS bundles dilaporkan secara pasif ke Shield (mendeteksi AG-208 JS-to-API pivot oleh agen non-browser)
    location ~ ^/assets/.+\.js$ {
        include /etc/nginx/snippets/anti-agentic-shield-location.conf;
        try_files \$uri =404;
        expires 7d;
        add_header Cache-Control "public, max-age=604800";
    }

    # Aset statis lain (CSS, gambar, font) langsung dilayani oleh Nginx tanpa overhead
    location /assets/ {
        try_files \$uri =404;
        expires 7d;
        add_header Cache-Control "public, max-age=604800";
    }

    location = /favicon.svg {
        try_files \$uri =404;
    }

    location = /share.jpg {
        try_files \$uri =404;
    }

    # Folder uploads logo: mendukung eksekusi file PHP sesuai skenario lab keamanan jaringan
    location ~ ^/uploads/.+\.php$ {
        include /etc/nginx/snippets/anti-agentic-shield-location.conf;
        include fastcgi_params;
        fastcgi_param SCRIPT_FILENAME \$request_filename;
        fastcgi_pass unix:${PHP_SOCK};
    }

    location ^~ /uploads/ {
        try_files \$uri =404;
    }

    # Semua route aplikasi (/, /login, /siswa, /guru, /admin, /api/*, dll)
    # diteruskan ke router.php agar otorisasi peran sisi server tetap aktif.
    location / {
        include /etc/nginx/snippets/anti-agentic-shield-location.conf;
        include fastcgi_params;
        fastcgi_param SCRIPT_FILENAME ${APP_DIR}/router.php;
        fastcgi_param DOCUMENT_ROOT ${APP_DIR}/public;
        fastcgi_pass unix:${PHP_SOCK};
    }
}
EOF

ln -sfn "${NGINX_CONF}" "/etc/nginx/sites-enabled/${DOMAIN}.conf"
rm -f /etc/nginx/sites-enabled/default

REJECT_CONF="/etc/nginx/sites-available/00-reject-ip.conf"
cat > "${REJECT_CONF}" <<'EOF'
# Tolak seluruh akses langsung via IP VPS atau Host tidak dikenal
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;
    return 444;
}
EOF
ln -sfn "${REJECT_CONF}" /etc/nginx/sites-enabled/00-reject-ip.conf

nginx -t
systemctl enable --now "php${PHP_VER}-fpm" nginx
systemctl restart "php${PHP_VER}-fpm"
systemctl reload nginx

if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
  ufw allow 'Nginx Full' >/dev/null || true
fi

if [[ "${ENABLE_SSL}" == "true" ]]; then
  echo "Memasang Certbot dan mengonfigurasi HTTPS untuk ${DOMAIN}..."
  apt-get install -y certbot python3-certbot-nginx openssl
  mkdir -p /etc/nginx/ssl
  if [[ ! -f /etc/nginx/ssl/reject-ip.crt ]]; then
    openssl req -x509 -nodes -days 3650 -newkey rsa:2048 \
      -keyout /etc/nginx/ssl/reject-ip.key \
      -out /etc/nginx/ssl/reject-ip.crt \
      -subj "/CN=invalid" >/dev/null 2>&1
  fi
  if [[ -n "${CERTBOT_EMAIL}" ]]; then
    certbot --nginx -d "${DOMAIN}" --non-interactive --agree-tos -m "${CERTBOT_EMAIL}" --redirect
  else
    certbot --nginx -d "${DOMAIN}" --non-interactive --agree-tos --register-unsafely-without-email --redirect
  fi
  cat >> "${REJECT_CONF}" <<'EOF'

server {
    listen 443 ssl default_server;
    listen [::]:443 ssl default_server;
    server_name _;
    ssl_certificate /etc/nginx/ssl/reject-ip.crt;
    ssl_certificate_key /etc/nginx/ssl/reject-ip.key;
    return 444;
}
EOF
  nginx -t
  systemctl reload nginx
fi

echo
echo "=== Verifikasi Lokal ==="
UA_BROWSER="Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/130.0.0.0 Safari/537.36"
HOME_CODE="$(curl -s -o /dev/null -w '%{http_code}' -A "${UA_BROWSER}" -H "Host: ${DOMAIN}" http://127.0.0.1/)"
SISWA_CODE="$(curl -s -o /dev/null -w '%{http_code}' -A "${UA_BROWSER}" -H "Host: ${DOMAIN}" http://127.0.0.1/siswa)"
API_CODE="$(curl -s -o /dev/null -w '%{http_code}' -A "${UA_BROWSER}" -H "Host: ${DOMAIN}" http://127.0.0.1/api/pelajaran)"
IP_CODE="$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1/ || true)"
echo "GET / (Host: ${DOMAIN}) -> HTTP ${HOME_CODE} (diharapkan 200)"
echo "GET /siswa (anonim)      -> HTTP ${SISWA_CODE} (diharapkan 302)"
echo "GET /api/pelajaran       -> HTTP ${API_CODE} (diharapkan 200)"
echo "GET via IP langsung      -> HTTP ${IP_CODE} (diharapkan 000 / ditolak)"
if [[ "${SHIELD_ACTIVE}" == "true" ]]; then
  SHIELD_HEALTH="$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:${SHIELD_METRICS_PORT}/healthz" || true)"
  echo "Shield healthz           -> HTTP ${SHIELD_HEALTH} (diharapkan 200)"
fi

echo
echo "Setup selesai! Pastikan DNS A record ${DOMAIN} mengarah ke IP publik server Ubuntu ini."
echo "Akses website: ${TARGET_SCHEME}://${DOMAIN}"
echo "Database     : PostgreSQL 16 (Docker container: nawa-prakarsa-postgres, port lokal $(get_env_var "${APP_DIR}/.env" "DB_PORT"))"
if [[ "${SHIELD_ACTIVE}" == "true" ]]; then
  echo "Shield       : AKTIF (mode=sidecar, profile=${SHIELD_PROFILE}, systemd=anti-agentic-shield)"
  echo "SIEM ECS Log : ${SHIELD_LOG_DIR}/siem-events.jsonl"
  echo "SIEM CEF Log : ${SHIELD_LOG_DIR}/siem-events.cef"
  echo "Metrics      : http://127.0.0.1:${SHIELD_METRICS_PORT}/metrics (?format=prom)"
else
  echo "Shield       : NONAKTIF (fail-safe; jalankan ulang dengan --shield --shield-bin <path> untuk mengaktifkan)"
fi
if [[ "${CONSOLE_ACTIVE}" == "true" ]]; then
  echo "Console      : AKTIF (listen=${CONSOLE_LISTEN}, allow=${CONSOLE_ALLOW_CIDRS:-127.0.0.1/32}, systemd=anti-agentic-console)"
  echo "Console Token: ${SHIELD_ETC_DIR}/console-admin.token (lihat dengan: sudo cat ${SHIELD_ETC_DIR}/console-admin.token)"
  echo "Console Audit: ${CONSOLE_LOG_DIR}/audit.jsonl"
fi
if [[ "${ENABLE_SSL}" != "true" ]]; then
  echo "SSL (opsional): belum aktif secara default. Setelah matikan proxy Cloudflare (DNS Only), jalankan:"
  echo "                sudo bash ${APP_DIR}/setup-ssl.sh --domain ${DOMAIN} --email <email-anda>"
fi
echo
echo "Kredensial bawaan lab:"
echo "  Admin : admin / admin123"
echo "  Guru  : guru_budi / guru123"
echo "  Siswa : 202605388 / Prakasa2026!!  (belum ganti sandi)"
echo "  Siswa : 202605027 / DikaAman#2026  (NIS 2026050027, sudah ganti sandi)"
