#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Script Opsional Pemasangan SSL/TLS untuk Lab "SMA Nawa Prakarsa" (Ubuntu)
# TIDAK dijalankan sebagai default oleh setup-ubuntu.sh.
# Cocok digunakan setelah reverse-proxy Cloudflare dimatikan (DNS Only / Grey Cloud)
# agar server origin memiliki sertifikat HTTPS sendiri (Let's Encrypt / Custom)
# sekaligus menjaga integrasi Anti-Agentic Shield Sidecar & IP asli penyerang.
# ==============================================================================

DOMAIN="${DOMAIN:-lab.amda23.my.id}"
APP_DIR="${APP_DIR:-/var/www/lab.amda23.my.id}"
MODE="${MODE:-letsencrypt}" # letsencrypt | custom
CERTBOT_EMAIL="${CERTBOT_EMAIL:-}"
CUSTOM_CERT="${CUSTOM_CERT:-}"
CUSTOM_KEY="${CUSTOM_KEY:-}"
STAGING="${STAGING:-false}"
SKIP_DNS_CHECK="${SKIP_DNS_CHECK:-false}"
DISABLE_SSL="${DISABLE_SSL:-false}"
PHP_VER="${PHP_VER:-8.3}"

usage() {
  cat <<EOF
Penggunaan:
  sudo bash setup-ssl.sh [opsi]

Opsi:
  --domain <host>        Domain Nginx target (default: lab.amda23.my.id)
  --app-dir <path>       Direktori instalasi lab (default: /var/www/lab.amda23.my.id)
  --mode <mode>          Mode sertifikat: letsencrypt (default) | custom
  --email <email>        Email notifikasi Let's Encrypt (opsional, untuk --mode letsencrypt)
  --staging              Gunakan server staging Let's Encrypt (untuk uji coba tanpa kena rate-limit)
  --cert <path>          Path file fullchain certificate (wajib jika --mode custom)
  --key <path>           Path file private key (wajib jika --mode custom)
  --skip-dns-check       Lewati pengecekan DNS A record terhadap IP publik VPS
  --disable              Nonaktifkan SSL dan kembalikan vhost ke HTTP-only (port 80)
  -h, --help             Tampilkan bantuan ini

Contoh (setelah proxy Cloudflare dimatikan ke DNS Only):
  sudo bash setup-ssl.sh --domain lab.amda23.my.id --email admin@amda23.my.id
  sudo bash setup-ssl.sh --domain lab.amda23.my.id --staging
  sudo bash setup-ssl.sh --domain lab.amda23.my.id --mode custom --cert /etc/ssl/fullchain.pem --key /etc/ssl/privkey.pem
  sudo bash setup-ssl.sh --domain lab.amda23.my.id --disable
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
    --mode)
      MODE="${2:?--mode membutuhkan nilai}"
      shift 2
      ;;
    --email)
      CERTBOT_EMAIL="${2:?--email membutuhkan nilai}"
      shift 2
      ;;
    --staging)
      STAGING="true"
      shift
      ;;
    --cert)
      CUSTOM_CERT="${2:?--cert membutuhkan nilai}"
      shift 2
      ;;
    --key)
      CUSTOM_KEY="${2:?--key membutuhkan nilai}"
      shift 2
      ;;
    --skip-dns-check)
      SKIP_DNS_CHECK="true"
      shift
      ;;
    --disable)
      DISABLE_SSL="true"
      shift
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
  echo "  sudo bash $0 --domain ${DOMAIN}" >&2
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive

NGINX_CONF="/etc/nginx/sites-available/${DOMAIN}.conf"
REJECT_CONF="/etc/nginx/sites-available/00-reject-ip.conf"
PHP_SOCK="/run/php/php${PHP_VER}-fpm.sock"

set_env_var() {
  local env_file="$1"
  local key="$2"
  local val="$3"
  if [[ ! -f "${env_file}" ]]; then
    return 0
  fi
  local tmp_file
  tmp_file="$(mktemp)"
  local found="false"
  while IFS= read -r line || [[ -n "${line}" ]]; do
    if [[ "${line}" == "${key}="* ]]; then
      printf '%s="%s"\n' "${key}" "${val}" >> "${tmp_file}"
      found="true"
    else
      printf '%s\n' "${line}" >> "${tmp_file}"
    fi
  done < "${env_file}"
  if [[ "${found}" == "false" ]]; then
    printf '%s="%s"\n' "${key}" "${val}" >> "${tmp_file}"
  fi
  mv "${tmp_file}" "${env_file}"
  chown root:www-data "${env_file}" 2>/dev/null || true
  chmod 640 "${env_file}" 2>/dev/null || true
}

ensure_reject_ip_ssl() {
  mkdir -p /etc/nginx/ssl
  if [[ ! -f /etc/nginx/ssl/reject-ip.crt || ! -f /etc/nginx/ssl/reject-ip.key ]]; then
    openssl req -x509 -nodes -days 3650 -newkey rsa:2048 \
      -keyout /etc/nginx/ssl/reject-ip.key \
      -out /etc/nginx/ssl/reject-ip.crt \
      -subj "/CN=invalid" >/dev/null 2>&1
    chmod 600 /etc/nginx/ssl/reject-ip.key
  fi
  cat > "${REJECT_CONF}" <<'EOF'
# Tolak seluruh akses langsung via IP VPS atau Host tidak dikenal (HTTP & HTTPS)
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;
    return 444;
}

server {
    listen 443 ssl default_server;
    listen [::]:443 ssl default_server;
    server_name _;
    ssl_certificate /etc/nginx/ssl/reject-ip.crt;
    ssl_certificate_key /etc/nginx/ssl/reject-ip.key;
    return 444;
}
EOF
  ln -sfn "${REJECT_CONF}" /etc/nginx/sites-enabled/00-reject-ip.conf
}

write_http_only_vhost() {
  mkdir -p /etc/nginx/snippets
  if [[ ! -f /etc/nginx/snippets/anti-agentic-shield-server.conf ]]; then
    echo "# Anti-Agentic Shield sidecar tidak aktif." > /etc/nginx/snippets/anti-agentic-shield-server.conf
  fi
  if [[ ! -f /etc/nginx/snippets/anti-agentic-shield-location.conf ]]; then
    echo "# Anti-Agentic Shield auth_request tidak aktif." > /etc/nginx/snippets/anti-agentic-shield-location.conf
  fi
  cat > "${NGINX_CONF}" <<EOF
server {
    listen 80;
    listen [::]:80;
    server_name ${DOMAIN};

    root ${APP_DIR}/public;
    client_max_body_size 16M;

    access_log /var/log/nginx/${DOMAIN}.access.log;
    error_log  /var/log/nginx/${DOMAIN}.error.log;

    include /etc/nginx/snippets/anti-agentic-shield-server.conf;

    # Izinkan ACME HTTP-01 challenge Let's Encrypt tanpa terblokir oleh /\. atau auth_request
    location ^~ /.well-known/acme-challenge/ {
        try_files \$uri =404;
    }

    location ~ /\. {
        deny all;
    }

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

    location ~ ^/uploads/.+\.php$ {
        include /etc/nginx/snippets/anti-agentic-shield-location.conf;
        include fastcgi_params;
        fastcgi_param SCRIPT_FILENAME \$request_filename;
        fastcgi_pass unix:${PHP_SOCK};
    }

    location ^~ /uploads/ {
        try_files \$uri =404;
    }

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
}

if [[ "${DISABLE_SSL}" == "true" ]]; then
  echo "[1/3] Mengembalikan virtual host ${DOMAIN} ke HTTP-only (port 80)..."
  write_http_only_vhost
  cat > "${REJECT_CONF}" <<'EOF'
# Tolak seluruh akses langsung via IP VPS atau Host tidak dikenal
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;
    return 444;
}
EOF
  echo "[2/3] Mengatur APP_URL=http://${DOMAIN} di ${APP_DIR}/.env..."
  set_env_var "${APP_DIR}/.env" "APP_URL" "http://${DOMAIN}"
  echo "[3/3] Memuat ulang Nginx..."
  nginx -t
  systemctl reload nginx
  echo "SSL dinonaktifkan. Website kembali berjalan pada http://${DOMAIN}"
  exit 0
fi

if [[ ! -f "${NGINX_CONF}" ]]; then
  echo "Konfigurasi Nginx ${NGINX_CONF} belum ditemukan. Jalankan setup-ubuntu.sh terlebih dahulu." >&2
  exit 1
fi

# Pastikan UFW membuka port 80 & 443 sebelum verifikasi ACME HTTP-01
if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
  ufw allow 'Nginx Full' >/dev/null || true
fi

if [[ "${MODE}" == "letsencrypt" ]]; then
  if [[ "${SKIP_DNS_CHECK}" != "true" ]]; then
    echo "[1/5] Memeriksa DNS A record ${DOMAIN} (memastikan Cloudflare proxy sudah dimatikan)..."
    RESOLVED_IP="$(getent ahostsv4 "${DOMAIN}" 2>/dev/null | awk 'NR==1 {print $1}' || true)"
    PUBLIC_IP="$(curl -4 -fsS --max-time 5 https://api.ipify.org 2>/dev/null || curl -4 -fsS --max-time 5 https://ifconfig.me 2>/dev/null || true)"
    if [[ -z "${RESOLVED_IP}" ]]; then
      echo "PERINGATAN: DNS A record untuk ${DOMAIN} belum resolve. Gunakan --skip-dns-check jika sengaja." >&2
      exit 1
    fi
    echo "  DNS ${DOMAIN} -> ${RESOLVED_IP}"
    if [[ -n "${PUBLIC_IP}" ]]; then
      echo "  IP publik VPS  -> ${PUBLIC_IP}"
      if [[ "${RESOLVED_IP}" != "${PUBLIC_IP}" ]]; then
        echo "PERINGATAN: IP DNS (${RESOLVED_IP}) berbeda dengan IP publik VPS (${PUBLIC_IP})!" >&2
        echo "  Pastikan reverse-proxy Cloudflare (Orange Cloud) sudah dimatikan menjadi DNS Only (Grey Cloud)," >&2
        echo "  dan tunggu propagasi DNS selesai sebelum menjalankan Let's Encrypt." >&2
        echo "  (Atau tambahkan --skip-dns-check jika yakin ingin tetap lanjut.)" >&2
        exit 1
      fi
    fi
  else
    echo "[1/5] Pengecekan DNS dilewati (--skip-dns-check)."
  fi

  echo "[2/5] Memasang Certbot + plugin Nginx & OpenSSL..."
  apt-get update -y
  apt-get install -y certbot python3-certbot-nginx openssl

  echo "[3/5] Menyiapkan sertifikat SSL Let's Encrypt untuk ${DOMAIN}..."
  if ! grep -q "acme-challenge" "${NGINX_CONF}"; then
    cp "${NGINX_CONF}" "${NGINX_CONF}.acme.bak"
    awk '
      /location ~ \/\\\./ && !done_acme {
        print "    # Izinkan ACME HTTP-01 challenge Let'\''s Encrypt tanpa terblokir oleh /\\. atau auth_request"
        print "    location ^~ /.well-known/acme-challenge/ {"
        print "        try_files $uri =404;"
        print "    }"
        print ""
        done_acme = 1
      }
      { print }
    ' "${NGINX_CONF}.acme.bak" > "${NGINX_CONF}"
    if nginx -t >/dev/null 2>&1; then
      rm -f "${NGINX_CONF}.acme.bak"
      systemctl reload nginx
    else
      mv "${NGINX_CONF}.acme.bak" "${NGINX_CONF}"
    fi
  fi
  CERTBOT_ARGS=(--nginx -d "${DOMAIN}" --non-interactive --agree-tos --redirect)
  if [[ -n "${CERTBOT_EMAIL}" ]]; then
    CERTBOT_ARGS+=(-m "${CERTBOT_EMAIL}")
  else
    CERTBOT_ARGS+=(--register-unsafely-without-email)
  fi
  if [[ "${STAGING}" == "true" ]]; then
    CERTBOT_ARGS+=(--staging)
  fi
  certbot "${CERTBOT_ARGS[@]}"

  echo "[4/5] Mengonfigurasi reject-IP port 443, APP_URL=https://${DOMAIN}, & auto-renewal..."
  ensure_reject_ip_ssl
  set_env_var "${APP_DIR}/.env" "APP_URL" "https://${DOMAIN}"
  systemctl enable --now certbot.timer >/dev/null 2>&1 || true

  echo "[5/5] Memvalidasi Nginx & menguji auto-renewal..."
  nginx -t
  systemctl reload nginx
  certbot renew --dry-run >/dev/null 2>&1 && echo "  Certbot dry-run renewal: OK" || echo "  Catatan: certbot renew --dry-run gagal (cek port 80/DNS)."

elif [[ "${MODE}" == "custom" ]]; then
  if [[ -z "${CUSTOM_CERT}" || -z "${CUSTOM_KEY}" ]]; then
    echo "Mode custom membutuhkan --cert <path> dan --key <path>." >&2
    exit 1
  fi
  if [[ ! -f "${CUSTOM_CERT}" || ! -f "${CUSTOM_KEY}" ]]; then
    echo "File cert atau key tidak ditemukan." >&2
    exit 1
  fi

  echo "[1/4] Memasang sertifikat custom untuk ${DOMAIN}..."
  apt-get update -y
  apt-get install -y openssl
  mkdir -p "/etc/nginx/ssl/${DOMAIN}"
  install -m 644 "${CUSTOM_CERT}" "/etc/nginx/ssl/${DOMAIN}/fullchain.pem"
  install -m 600 "${CUSTOM_KEY}" "/etc/nginx/ssl/${DOMAIN}/privkey.pem"

  echo "[2/4] Menulis virtual host HTTPS + redirect HTTP->HTTPS (tetap memuat snippet Anti-Agentic Shield)..."
  mkdir -p /etc/nginx/snippets
  if [[ ! -f /etc/nginx/snippets/anti-agentic-shield-server.conf ]]; then
    echo "# Anti-Agentic Shield sidecar tidak aktif." > /etc/nginx/snippets/anti-agentic-shield-server.conf
  fi
  if [[ ! -f /etc/nginx/snippets/anti-agentic-shield-location.conf ]]; then
    echo "# Anti-Agentic Shield auth_request tidak aktif." > /etc/nginx/snippets/anti-agentic-shield-location.conf
  fi

  cat > "${NGINX_CONF}" <<EOF
server {
    listen 80;
    listen [::]:80;
    server_name ${DOMAIN};
    return 301 https://\$host\$request_uri;
}

server {
    listen 443 ssl http2;
    listen [::]:443 ssl http2;
    server_name ${DOMAIN};

    ssl_certificate     /etc/nginx/ssl/${DOMAIN}/fullchain.pem;
    ssl_certificate_key /etc/nginx/ssl/${DOMAIN}/privkey.pem;
    ssl_protocols       TLSv1.2 TLSv1.3;
    ssl_prefer_server_ciphers on;
    ssl_session_cache   shared:SSL:10m;
    ssl_session_timeout 10m;

    root ${APP_DIR}/public;
    client_max_body_size 16M;

    access_log /var/log/nginx/${DOMAIN}.access.log;
    error_log  /var/log/nginx/${DOMAIN}.error.log;

    include /etc/nginx/snippets/anti-agentic-shield-server.conf;

    # Izinkan ACME HTTP-01 challenge Let's Encrypt tanpa terblokir oleh /\. atau auth_request
    location ^~ /.well-known/acme-challenge/ {
        try_files \$uri =404;
    }

    location ~ /\. {
        deny all;
    }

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

    location ~ ^/uploads/.+\.php$ {
        include /etc/nginx/snippets/anti-agentic-shield-location.conf;
        include fastcgi_params;
        fastcgi_param SCRIPT_FILENAME \$request_filename;
        fastcgi_pass unix:${PHP_SOCK};
    }

    location ^~ /uploads/ {
        try_files \$uri =404;
    }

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

  echo "[3/4] Mengonfigurasi reject-IP port 443 & APP_URL=https://${DOMAIN}..."
  ensure_reject_ip_ssl
  set_env_var "${APP_DIR}/.env" "APP_URL" "https://${DOMAIN}"

  echo "[4/4] Memvalidasi & memuat ulang Nginx..."
  nginx -t
  systemctl reload nginx
else
  echo "Mode tidak dikenal: ${MODE} (gunakan letsencrypt atau custom)" >&2
  exit 1
fi

echo
echo "=== Verifikasi HTTPS Lokal ==="
UA_BROWSER="Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/130.0.0.0 Safari/537.36"
HTTP_REDIR="$(curl -s -o /dev/null -w '%{http_code}' -A "${UA_BROWSER}" -H "Host: ${DOMAIN}" http://127.0.0.1/ || true)"
HTTPS_CODE="$(curl -ks -o /dev/null -w '%{http_code}' -A "${UA_BROWSER}" --resolve "${DOMAIN}:443:127.0.0.1" "https://${DOMAIN}/" || true)"
echo "HTTP  / -> ${HTTP_REDIR} (diharapkan 301 redirect ke HTTPS)"
echo "HTTPS / -> ${HTTPS_CODE} (diharapkan 200)"
echo
echo "SSL aktif untuk https://${DOMAIN} (mode=${MODE})."
echo "Catatan: Karena Cloudflare reverse-proxy dimatikan, Nginx & Anti-Agentic Shield kini menerima IP klien asli langsung via \$remote_addr."
