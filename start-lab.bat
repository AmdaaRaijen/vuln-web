@echo off
echo Menjalankan Portal Sekolah SMA Nawa Prakarsa (PHP 8.3 + PostgreSQL Docker)...
echo Pastikan container PostgreSQL sudah berjalan: docker compose up -d
echo Akses di http://127.0.0.1:8000
php -S 127.0.0.1:8000 -t public router.php
