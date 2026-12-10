-- Skema MySQL opsional untuk Laragon / XAMPP (jika DB_DRIVER=mysql di .env)
CREATE DATABASE IF NOT EXISTS school_lab CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
USE school_lab;

-- Tabel otomatis dibuat oleh src/db.php saat aplikasi pertama kali diakses.
