#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Setup Lengkap Lab Website Sekolah "SMA Nawa Prakarsa" di Ubuntu (22.04 / 24.04)
# Stack: PHP 8.3-FPM + SQLite3 + Composer (PHPMailer) + Nginx
# Domain default: lab.amda23.my.id
# ==============================================================================

DOMAIN="${DOMAIN:-lab.amda23.my.id}"
APP_DIR="${APP_DIR:-/var/www/lab.amda23.my.id}"
REPO_URL="${REPO_URL:-https://github.com/AmdaaRaijen/vuln-web.git}"
BRANCH="${BRANCH:-main}"
ENABLE_SSL="${ENABLE_SSL:-false}"
UPDATE_ONLY="${UPDATE_ONLY:-false}"
CERTBOT_EMAIL="${CERTBOT_EMAIL:-}"
SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PHP_VER="8.3"

usage() {
  cat <<EOF
Penggunaan:
  sudo bash setup-ubuntu.sh [opsi]

Opsi:
  --domain <host>       Domain Nginx (default: lab.amda23.my.id)
  --app-dir <path>      Direktori instalasi web (default: /var/www/lab.amda23.my.id)
  --repo <url>          URL repository Git (default: https://github.com/AmdaaRaijen/vuln-web.git)
  --branch <branch>     Branch Git yang dipakai (default: main)
  --update              Tarik update terbaru dari Git (git pull) & reload layanan
  --ssl                 Aktifkan HTTPS otomatis dengan Certbot Let's Encrypt
  --email <email>       Email untuk notifikasi Certbot (opsional, dipakai bersama --ssl)
  -h, --help            Tampilkan bantuan ini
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

fix_permissions() {
  chown -R root:www-data "${APP_DIR}"
  find "${APP_DIR}" -not -path "${APP_DIR}/.git*" -type d -exec chmod 755 {} +
  find "${APP_DIR}" -not -path "${APP_DIR}/.git*" -type f -exec chmod 644 {} +
  if [[ -f "${APP_DIR}/.env" ]]; then
    chmod 640 "${APP_DIR}/.env"
  fi
  chown -R www-data:www-data "${APP_DIR}/data" "${APP_DIR}/public/uploads"
  chmod 775 "${APP_DIR}/data" "${APP_DIR}/public/uploads"
  if [[ -f "${APP_DIR}/data/school.db" ]]; then
    chmod 664 "${APP_DIR}/data/school.db"
  fi
  if [[ -d "${APP_DIR}/.git" ]]; then
    git config --global --add safe.directory "${APP_DIR}" >/dev/null 2>&1 || true
  fi
}

if [[ "${UPDATE_ONLY}" == "true" ]]; then
  if [[ ! -d "${APP_DIR}/.git" ]]; then
    echo "Direktori ${APP_DIR} belum berupa repository Git." >&2
    exit 1
  fi
  echo "[1/3] Menarik update terbaru (${BRANCH}) dari Git..."
  git config --global --add safe.directory "${APP_DIR}" >/dev/null 2>&1 || true
  git -C "${APP_DIR}" pull --ff-only origin "${BRANCH}"

  echo "[2/3] Memperbarui dependensi Composer & hak akses..."
  COMPOSER_ALLOW_SUPERUSER=1 composer install \
    --working-dir="${APP_DIR}" \
    --no-dev \
    --optimize-autoloader \
    --no-interaction
  fix_permissions

  echo "[3/3] Memuat ulang PHP ${PHP_VER}-FPM & Nginx..."
  nginx -t
  systemctl restart "php${PHP_VER}-fpm"
  systemctl reload nginx
  echo "Deploy update dari Git selesai!"
  exit 0
fi

echo "[1/8] Memperbarui paket sistem dan memasang utilitas dasar + Nginx..."
apt-get update -y
apt-get install -y \
  ca-certificates \
  curl \
  git \
  unzip \
  rsync \
  sqlite3 \
  software-properties-common \
  nginx

echo "[2/8] Memasang PHP ${PHP_VER}-FPM dan ekstensi yang diperlukan..."
if ! apt-cache show "php${PHP_VER}-fpm" >/dev/null 2>&1; then
  add-apt-repository -y ppa:ondrej/php
  apt-get update -y
fi

apt-get install -y \
  "php${PHP_VER}-fpm" \
  "php${PHP_VER}-cli" \
  "php${PHP_VER}-sqlite3" \
  "php${PHP_VER}-mysql" \
  "php${PHP_VER}-mbstring" \
  "php${PHP_VER}-xml" \
  "php${PHP_VER}-curl" \
  "php${PHP_VER}-zip" \
  "php${PHP_VER}-gd"

echo "[3/8] Memastikan Composer terpasang..."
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

echo "[4/8] Menyiapkan source aplikasi dari Git di ${APP_DIR}..."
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

echo "[5/8] Memasang dependensi Composer (PHPMailer)..."
COMPOSER_ALLOW_SUPERUSER=1 composer install \
  --working-dir="${APP_DIR}" \
  --no-dev \
  --optimize-autoloader \
  --no-interaction

echo "[6/8] Menyiapkan konfigurasi .env dan inisialisasi database + seeder 500 siswa..."
if [[ ! -f "${APP_DIR}/.env" ]]; then
  cp "${APP_DIR}/.env.example" "${APP_DIR}/.env"
fi

TARGET_SCHEME="http"
if [[ "${ENABLE_SSL}" == "true" ]]; then
  TARGET_SCHEME="https"
fi

if grep -q '^APP_URL=' "${APP_DIR}/.env"; then
  sed -i "s|^APP_URL=.*|APP_URL=\"${TARGET_SCHEME}://${DOMAIN}\"|" "${APP_DIR}/.env"
else
  echo "APP_URL=\"${TARGET_SCHEME}://${DOMAIN}\"" >> "${APP_DIR}/.env"
fi

# Inisialisasi schema SQLite & seeder 500 siswa (idempoten, aman dijalankan ulang)
SISWA_COUNT="$(php${PHP_VER} -r "
require '${APP_DIR}/src/db.php';
\$pdo = getDb();
echo (int) \$pdo->query(\"SELECT COUNT(*) FROM users WHERE role = 'siswa'\")->fetchColumn();
")"
echo "Database siap. Jumlah siswa terdaftar: ${SISWA_COUNT}"

echo "[7/8] Mengatur hak akses file & batas upload PHP-FPM..."
cat > "/etc/php/${PHP_VER}/fpm/conf.d/99-nawa-prakarsa.ini" <<'EOF'
upload_max_filesize = 16M
post_max_size = 20M
EOF

fix_permissions

echo "[8/8] Mengonfigurasi virtual host Nginx untuk ${DOMAIN}..."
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

    # Blokir file tersembunyi (.env, .htaccess, .git, dll)
    location ~ /\. {
        deny all;
    }

    # Aset statis langsung dilayani oleh Nginx
    location ^~ /assets/ {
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
HOME_CODE="$(curl -s -o /dev/null -w '%{http_code}' -H "Host: ${DOMAIN}" http://127.0.0.1/)"
SISWA_CODE="$(curl -s -o /dev/null -w '%{http_code}' -H "Host: ${DOMAIN}" http://127.0.0.1/siswa)"
API_CODE="$(curl -s -o /dev/null -w '%{http_code}' -H "Host: ${DOMAIN}" http://127.0.0.1/api/pelajaran)"
IP_CODE="$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1/ || true)"
echo "GET / (Host: ${DOMAIN}) -> HTTP ${HOME_CODE} (diharapkan 200)"
echo "GET /siswa (anonim)      -> HTTP ${SISWA_CODE} (diharapkan 302)"
echo "GET /api/pelajaran       -> HTTP ${API_CODE} (diharapkan 200)"
echo "GET via IP langsung      -> HTTP ${IP_CODE} (diharapkan 000 / ditolak)"

echo
echo "Setup selesai! Pastikan DNS A record ${DOMAIN} mengarah ke IP publik server Ubuntu ini."
echo "Akses website: ${TARGET_SCHEME}://${DOMAIN}"
echo
echo "Kredensial bawaan lab:"
echo "  Admin : admin / admin123"
echo "  Guru  : guru_budi / guru123"
echo "  Siswa : 202605388 / Prakasa2026!!  (belum ganti sandi)"
echo "  Siswa : 202605027 / DikaAman#2026  (NIS 2026050027, sudah ganti sandi)"
