Write-Host "Menjalankan Portal Sekolah SMA Nawa Prakarsa (PHP 8.3 + PostgreSQL Docker) di http://127.0.0.1:8000 ..." -ForegroundColor Cyan
Write-Host "Pastikan container PostgreSQL sudah berjalan: docker compose up -d" -ForegroundColor Yellow
php -S 127.0.0.1:8000 -t public router.php
