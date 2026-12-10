@echo off
echo Menjalankan Portal Sekolah SMA Nawa Prakarsa (PHP 8.3 + SQLite)...
echo Akses di http://127.0.0.1:8000
php -d extension=pdo_sqlite -d extension=sqlite3 -S 127.0.0.1:8000 -t public router.php
