Write-Host "Menjalankan Portal Sekolah SMA Nawa Prakarsa di http://127.0.0.1:8000 ..." -ForegroundColor Cyan
php -d extension=pdo_sqlite -d extension=sqlite3 -S 127.0.0.1:8000 -t public router.php
