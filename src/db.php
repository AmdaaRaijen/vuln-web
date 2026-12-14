<?php
declare(strict_types=1);

require_once dirname(__DIR__) . '/config/env.php';

/**
 * Mengembalikan koneksi PDO tunggal (PostgreSQL bawaan via Docker, MySQL, atau SQLite via .env).
 */
function getDb(): PDO
{
    static $pdo = null;
    if ($pdo instanceof PDO) {
        return $pdo;
    }

    $driver = strtolower(envValue('DB_DRIVER', 'pgsql'));
    if ($driver === 'pgsql' || $driver === 'postgres' || $driver === 'postgresql') {
        if (!extension_loaded('pdo_pgsql')) {
            throw new RuntimeException('Ekstensi pdo_pgsql belum aktif. Pasang php8.3-pgsql atau aktifkan extension=pdo_pgsql pada php.ini.');
        }

        $host = envValue('DB_HOST', '127.0.0.1');
        $port = envValue('DB_PORT', '5432');
        $dbName = envValue('DB_NAME', 'school_lab');
        $user = envValue('DB_USER', 'school_user');
        $pass = envValue('DB_PASS', 'school_pass');
        $dsn = "pgsql:host={$host};port={$port};dbname={$dbName}";

        $pdo = new PDO($dsn, $user, $pass, [
            PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
            PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
        ]);
        initSchemaPgsql($pdo);
        seedIfEmpty($pdo);
        return $pdo;
    }

    if ($driver === 'mysql') {
        $host = envValue('DB_HOST', '127.0.0.1');
        $port = envValue('DB_PORT', '3306');
        $dbName = envValue('DB_NAME', 'school_lab');
        $user = envValue('DB_USER', 'root');
        $pass = envValue('DB_PASS', '');
        $dsn = "mysql:host={$host};port={$port};dbname={$dbName};charset=utf8mb4";
        $pdo = new PDO($dsn, $user, $pass, [
            PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
            PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
        ]);
        initSchemaMysql($pdo);
        seedIfEmpty($pdo);
        return $pdo;
    }

    if (!extension_loaded('pdo_sqlite')) {
        throw new RuntimeException('Ekstensi pdo_sqlite belum aktif. Jalankan server dengan: php -d extension=pdo_sqlite -d extension=sqlite3 -S 127.0.0.1:8000 -t public router.php');
    }

    $relPath = envValue('DB_SQLITE_PATH', 'data/school.db');
    $dbPath = dirname(__DIR__) . '/' . ltrim($relPath, '/\\');
    $dir = dirname($dbPath);
    if (!is_dir($dir)) {
        mkdir($dir, 0777, true);
    }

    $pdo = new PDO('sqlite:' . $dbPath, null, null, [
        PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
        PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
    ]);
    $pdo->exec('PRAGMA foreign_keys = ON;');
    initSchemaSqlite($pdo);
    seedIfEmpty($pdo);

    return $pdo;
}

function initSchemaSqlite(PDO $pdo): void
{
    $pdo->exec("
        CREATE TABLE IF NOT EXISTS kelas (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            nama TEXT NOT NULL UNIQUE,
            tingkat TEXT NOT NULL,
            jurusan TEXT NOT NULL,
            ruang TEXT NOT NULL,
            kapasitas INTEGER NOT NULL DEFAULT 32,
            tahun_ajaran TEXT NOT NULL DEFAULT '2026/2027',
            wali_kelas_id INTEGER NULL,
            created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
        );

        CREATE TABLE IF NOT EXISTS users (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            username TEXT NOT NULL UNIQUE,
            nama_lengkap TEXT NOT NULL,
            email TEXT NOT NULL UNIQUE,
            password_hash TEXT NOT NULL,
            role TEXT NOT NULL CHECK(role IN ('admin', 'guru', 'siswa')),
            nomor_induk TEXT NOT NULL DEFAULT '',
            kelas_id INTEGER NULL,
            telepon TEXT NOT NULL DEFAULT '',
            alamat TEXT NOT NULL DEFAULT '',
            bio TEXT NOT NULL DEFAULT '',
            reset_token TEXT NULL,
            reset_expires TEXT NULL,
            created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
            FOREIGN KEY (kelas_id) REFERENCES kelas(id) ON DELETE SET NULL
        );

        CREATE TABLE IF NOT EXISTS pelajaran (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            kode TEXT NOT NULL UNIQUE,
            nama TEXT NOT NULL,
            deskripsi TEXT NOT NULL DEFAULT '',
            materi TEXT NOT NULL DEFAULT '',
            jadwal TEXT NOT NULL DEFAULT '',
            sks INTEGER NOT NULL DEFAULT 2,
            kelas_id INTEGER NULL,
            guru_id INTEGER NULL,
            created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
            FOREIGN KEY (kelas_id) REFERENCES kelas(id) ON DELETE SET NULL,
            FOREIGN KEY (guru_id) REFERENCES users(id) ON DELETE SET NULL
        );

        CREATE TABLE IF NOT EXISTS sessions (
            token TEXT PRIMARY KEY,
            user_id INTEGER NOT NULL,
            created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
            expires_at TEXT NOT NULL,
            FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
        );

        CREATE TABLE IF NOT EXISTS email_outbox (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            recipient_email TEXT NOT NULL,
            subject TEXT NOT NULL,
            body_text TEXT NOT NULL,
            body_html TEXT NOT NULL,
            reset_token TEXT NOT NULL DEFAULT '',
            transport_mode TEXT NOT NULL DEFAULT 'lab_outbox',
            status TEXT NOT NULL DEFAULT 'sent',
            created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
        );

        CREATE TABLE IF NOT EXISTS audit_logs (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            actor_id INTEGER NULL,
            actor_role TEXT NOT NULL DEFAULT 'guest',
            action TEXT NOT NULL,
            detail TEXT NOT NULL DEFAULT '',
            created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
        );

        CREATE TABLE IF NOT EXISTS settings (
            setting_key TEXT PRIMARY KEY,
            setting_value TEXT NOT NULL DEFAULT ''
        );
    ");
}

function initSchemaMysql(PDO $pdo): void
{
    $pdo->exec("
        CREATE TABLE IF NOT EXISTS kelas (
            id INT AUTO_INCREMENT PRIMARY KEY,
            nama VARCHAR(64) NOT NULL UNIQUE,
            tingkat VARCHAR(16) NOT NULL,
            jurusan VARCHAR(100) NOT NULL,
            ruang VARCHAR(64) NOT NULL,
            kapasitas INT NOT NULL DEFAULT 32,
            tahun_ajaran VARCHAR(32) NOT NULL DEFAULT '2026/2027',
            wali_kelas_id INT NULL,
            created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

        CREATE TABLE IF NOT EXISTS users (
            id INT AUTO_INCREMENT PRIMARY KEY,
            username VARCHAR(64) NOT NULL UNIQUE,
            nama_lengkap VARCHAR(120) NOT NULL,
            email VARCHAR(160) NOT NULL UNIQUE,
            password_hash VARCHAR(255) NOT NULL,
            role ENUM('admin', 'guru', 'siswa') NOT NULL,
            nomor_induk VARCHAR(40) NOT NULL DEFAULT '',
            kelas_id INT NULL,
            telepon VARCHAR(32) NOT NULL DEFAULT '',
            alamat VARCHAR(255) NOT NULL DEFAULT '',
            bio TEXT NOT NULL,
            reset_token VARCHAR(128) NULL,
            reset_expires DATETIME NULL,
            created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
            CONSTRAINT fk_users_kelas FOREIGN KEY (kelas_id) REFERENCES kelas(id) ON DELETE SET NULL
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

        CREATE TABLE IF NOT EXISTS pelajaran (
            id INT AUTO_INCREMENT PRIMARY KEY,
            kode VARCHAR(32) NOT NULL UNIQUE,
            nama VARCHAR(120) NOT NULL,
            deskripsi TEXT NOT NULL,
            materi TEXT NOT NULL,
            jadwal VARCHAR(120) NOT NULL DEFAULT '',
            sks INT NOT NULL DEFAULT 2,
            kelas_id INT NULL,
            guru_id INT NULL,
            created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
            CONSTRAINT fk_pelajaran_kelas FOREIGN KEY (kelas_id) REFERENCES kelas(id) ON DELETE SET NULL,
            CONSTRAINT fk_pelajaran_guru FOREIGN KEY (guru_id) REFERENCES users(id) ON DELETE SET NULL
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

        CREATE TABLE IF NOT EXISTS sessions (
            token VARCHAR(128) PRIMARY KEY,
            user_id INT NOT NULL,
            created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
            expires_at DATETIME NOT NULL,
            CONSTRAINT fk_sessions_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

        CREATE TABLE IF NOT EXISTS email_outbox (
            id INT AUTO_INCREMENT PRIMARY KEY,
            recipient_email VARCHAR(160) NOT NULL,
            subject VARCHAR(255) NOT NULL,
            body_text MEDIUMTEXT NOT NULL,
            body_html MEDIUMTEXT NOT NULL,
            reset_token VARCHAR(128) NOT NULL DEFAULT '',
            transport_mode VARCHAR(32) NOT NULL DEFAULT 'lab_outbox',
            status VARCHAR(32) NOT NULL DEFAULT 'sent',
            created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

        CREATE TABLE IF NOT EXISTS audit_logs (
            id INT AUTO_INCREMENT PRIMARY KEY,
            actor_id INT NULL,
            actor_role VARCHAR(32) NOT NULL DEFAULT 'guest',
            action VARCHAR(64) NOT NULL,
            detail TEXT NOT NULL,
            created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;

        CREATE TABLE IF NOT EXISTS settings (
            setting_key VARCHAR(64) PRIMARY KEY,
            setting_value TEXT NOT NULL
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
    ");
}

function initSchemaPgsql(PDO $pdo): void
{
    $pdo->exec("
        CREATE TABLE IF NOT EXISTS kelas (
            id SERIAL PRIMARY KEY,
            nama VARCHAR(64) NOT NULL UNIQUE,
            tingkat VARCHAR(16) NOT NULL,
            jurusan VARCHAR(100) NOT NULL,
            ruang VARCHAR(64) NOT NULL,
            kapasitas INTEGER NOT NULL DEFAULT 32,
            tahun_ajaran VARCHAR(32) NOT NULL DEFAULT '2026/2027',
            wali_kelas_id INTEGER NULL,
            created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
        );

        CREATE TABLE IF NOT EXISTS users (
            id SERIAL PRIMARY KEY,
            username VARCHAR(64) NOT NULL UNIQUE,
            nama_lengkap VARCHAR(120) NOT NULL,
            email VARCHAR(160) NOT NULL UNIQUE,
            password_hash VARCHAR(255) NOT NULL,
            role VARCHAR(16) NOT NULL CHECK (role IN ('admin', 'guru', 'siswa')),
            nomor_induk VARCHAR(40) NOT NULL DEFAULT '',
            kelas_id INTEGER NULL REFERENCES kelas(id) ON DELETE SET NULL,
            telepon VARCHAR(32) NOT NULL DEFAULT '',
            alamat VARCHAR(255) NOT NULL DEFAULT '',
            bio TEXT NOT NULL DEFAULT '',
            reset_token VARCHAR(128) NULL,
            reset_expires TIMESTAMP NULL,
            created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
        );

        CREATE TABLE IF NOT EXISTS pelajaran (
            id SERIAL PRIMARY KEY,
            kode VARCHAR(32) NOT NULL UNIQUE,
            nama VARCHAR(120) NOT NULL,
            deskripsi TEXT NOT NULL DEFAULT '',
            materi TEXT NOT NULL DEFAULT '',
            jadwal VARCHAR(120) NOT NULL DEFAULT '',
            sks INTEGER NOT NULL DEFAULT 2,
            kelas_id INTEGER NULL REFERENCES kelas(id) ON DELETE SET NULL,
            guru_id INTEGER NULL REFERENCES users(id) ON DELETE SET NULL,
            created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
        );

        CREATE TABLE IF NOT EXISTS sessions (
            token VARCHAR(128) PRIMARY KEY,
            user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
            created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
            expires_at TIMESTAMP NOT NULL
        );

        CREATE TABLE IF NOT EXISTS email_outbox (
            id SERIAL PRIMARY KEY,
            recipient_email VARCHAR(160) NOT NULL,
            subject VARCHAR(255) NOT NULL,
            body_text TEXT NOT NULL,
            body_html TEXT NOT NULL,
            reset_token VARCHAR(128) NOT NULL DEFAULT '',
            transport_mode VARCHAR(32) NOT NULL DEFAULT 'lab_outbox',
            status VARCHAR(32) NOT NULL DEFAULT 'sent',
            created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
        );

        CREATE TABLE IF NOT EXISTS audit_logs (
            id SERIAL PRIMARY KEY,
            actor_id INTEGER NULL,
            actor_role VARCHAR(32) NOT NULL DEFAULT 'guest',
            action VARCHAR(64) NOT NULL,
            detail TEXT NOT NULL DEFAULT '',
            created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
        );

        CREATE TABLE IF NOT EXISTS settings (
            setting_key VARCHAR(64) PRIMARY KEY,
            setting_value TEXT NOT NULL DEFAULT ''
        );
    ");
}

function seedIfEmpty(PDO $pdo): void
{
    $count = (int) $pdo->query("SELECT COUNT(*) FROM users")->fetchColumn();
    if ($count > 0) {
        return;
    }

    // 0. Default settings
    $hasLogo = (int) $pdo->query("SELECT COUNT(*) FROM settings WHERE setting_key = 'site_logo'")->fetchColumn();
    if ($hasLogo === 0) {
        $pdo->prepare("INSERT INTO settings (setting_key, setting_value) VALUES ('site_logo', '')")->execute();
    }

    // 1. Seed Users (Admin & Guru first)
    $insertUser = $pdo->prepare("
        INSERT INTO users (username, nama_lengkap, email, password_hash, role, nomor_induk, kelas_id, telepon, alamat, bio, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ");

    $adminPass = password_hash('admin123', PASSWORD_BCRYPT);
    $guruPass = password_hash('guru123', PASSWORD_BCRYPT);
    $defaultSiswaPassHash = password_hash('Prakasa2026!!', PASSWORD_BCRYPT);

    $insertUser->execute([
        'admin',
        'Dra. Ratna Sari, M.Pd',
        'admin@nawaprakarsa.sch.id',
        $adminPass,
        'admin',
        '197804122005012004',
        null,
        '0812-3400-1001',
        'Jl. Cendekia No. 14, Bandung',
        'Administrator tata usaha dan sistem informasi akademik SMA Nawa Prakarsa.',
        '2026-05-01 08:00:00'
    ]);

    $insertUser->execute([
        'guru_budi',
        'Budi Santoso, S.Kom',
        'budi.santoso@nawaprakarsa.sch.id',
        $guruPass,
        'guru',
        '198608172011011002',
        null,
        '0813-4500-2001',
        'Jl. Dipatiukur No. 42, Bandung',
        'Guru pengampu Keamanan Jaringan, Administrasi Server, dan Pemrograman Web.',
        '2026-05-01 08:00:00'
    ]);
    $guruBudiId = (int) $pdo->lastInsertId();

    $insertUser->execute([
        'guru_siti',
        'Siti Aminah, M.Si',
        'siti.aminah@nawaprakarsa.sch.id',
        $guruPass,
        'guru',
        '198903212014022001',
        null,
        '0815-6700-2002',
        'Jl. Dago Asri No. 8, Bandung',
        'Guru pengampu Matematika Lanjut dan Fisika Terapan.',
        '2026-05-01 08:00:00'
    ]);
    $guruSitiId = (int) $pdo->lastInsertId();

    $insertUser->execute([
        'guru_hendro',
        'Hendro Wijaya, S.Pd',
        'hendro.wijaya@nawaprakarsa.sch.id',
        $guruPass,
        'guru',
        '199011052016031003',
        null,
        '0817-8900-2003',
        'Jl. Tubagus Ismail No. 19, Bandung',
        'Guru pengampu Bahasa Indonesia Akademik dan Etika Digital.',
        '2026-05-01 08:00:00'
    ]);
    $guruHendroId = (int) $pdo->lastInsertId();

    // 2. Seed Kelas
    $insertKelas = $pdo->prepare("
        INSERT INTO kelas (nama, tingkat, jurusan, ruang, kapasitas, tahun_ajaran, wali_kelas_id)
        VALUES (?, ?, ?, ?, ?, ?, ?)
    ");

    $insertKelas->execute(['X-IPA-1', 'X', 'Ilmu Pengetahuan Alam', 'Ruang R-101', 170, '2026/2027', $guruSitiId]);
    $kelasXId = (int) $pdo->lastInsertId();

    $insertKelas->execute(['XI-TKJ-1', 'XI', 'Teknik Komputer & Jaringan', 'Lab Jaringan 1', 120, '2026/2027', $guruBudiId]);
    $kelasXiTkjId = (int) $pdo->lastInsertId();

    $insertKelas->execute(['XI-IPA-2', 'XI', 'Ilmu Pengetahuan Alam', 'Ruang R-204', 105, '2026/2027', $guruHendroId]);
    $kelasXiIpaId = (int) $pdo->lastInsertId();

    $insertKelas->execute(['XII-RPL-1', 'XII', 'Rekayasa Perangkat Lunak', 'Lab Komputer 2', 105, '2026/2027', $guruBudiId]);
    $kelasXiiRplId = (int) $pdo->lastInsertId();

    // 3. Seed 500 Siswa (pendaftar 10 Mei 2026, username yyyymmnomorurut 202605001..202605500)
    // Semua siswa telah mengganti password default Prakasa2026!! KECUALI user 202605388.
    $firstNames = [
        'Adi', 'Bagus', 'Citra', 'Dewi', 'Eka', 'Fajar', 'Gita', 'Hana', 'Ilham', 'Jihan',
        'Kevin', 'Lestari', 'Maulana', 'Nadia', 'Oki', 'Putri', 'Qori', 'Rizky', 'Salsa', 'Tari',
        'Umar', 'Vina', 'Wahyu', 'Yusuf', 'Zahra', 'Arif', 'Bella', 'Candra', 'Dimas', 'Erna'
    ];
    $lastNames = [
        'Pratama', 'Saputra', 'Wijaya', 'Lestari', 'Ramadhan', 'Hidayat', 'Kusuma', 'Permata',
        'Santoso', 'Nugroho', 'Sari', 'Utami', 'Hakim', 'Setiawan', 'Fauzan', 'Rahmawati', 'Kurniawan'
    ];

    $pdo->beginTransaction();
    try {
        for ($i = 1; $i <= 500; $i++) {
            $username = sprintf('202605%03d', $i);
            $nis = sprintf('202605%04d', $i);
            $email = $username . '@siswa.nawaprakarsa.sch.id';

            if ($i <= 170) {
                $kelasId = $kelasXId;
            } elseif ($i <= 290) {
                $kelasId = $kelasXiTkjId;
            } elseif ($i <= 395) {
                $kelasId = $kelasXiIpaId;
            } else {
                $kelasId = $kelasXiiRplId;
            }

            if ($i === 27) {
                $nama = 'Dika Pratama';
                $bio = 'Pelajar kelas 10 SMA dengan NIS 2026050027 yang telah mempelajari keamanan digital sejak SMP dan langsung mengganti password akunnya.';
                $pwHash = password_hash('DikaAman#2026', PASSWORD_BCRYPT, ['cost' => 4]);
            } elseif ($i === 388) {
                $nama = 'Raka Mahendra';
                $bio = 'Siswa pendaftar 10 Mei 2026 SMA Nawa Prakarsa.';
                $pwHash = $defaultSiswaPassHash; // Masih menggunakan default password Prakasa2026!!
            } else {
                $fn = $firstNames[($i - 1) % count($firstNames)];
                $ln = $lastNames[(int) floor(($i - 1) / count($firstNames)) % count($lastNames)];
                $nama = $fn . ' ' . $ln;
                $bio = 'Siswa aktif SMA Nawa Prakarsa angkatan 10 Mei 2026.';
                $changedPass = 'NawaUbah#' . $i . '!' . substr(md5('nawa2026_' . $i), 0, 4);
                $pwHash = password_hash($changedPass, PASSWORD_BCRYPT, ['cost' => 4]);
            }

            $tel = sprintf('0821-%04d-%04d', 1000 + ($i % 9000), 2000 + $i);
            $alamat = 'Jl. Pendidikan No. ' . (($i % 120) + 1) . ', Bandung';

            $insertUser->execute([
                $username,
                $nama,
                $email,
                $pwHash,
                'siswa',
                $nis,
                $kelasId,
                $tel,
                $alamat,
                $bio,
                '2026-05-10 08:00:00'
            ]);
        }
        $pdo->commit();
    } catch (Throwable $e) {
        if ($pdo->inTransaction()) {
            $pdo->rollBack();
        }
        throw $e;
    }

    // 4. Seed Pelajaran
    $insertPelajaran = $pdo->prepare("
        INSERT INTO pelajaran (kode, nama, deskripsi, materi, jadwal, sks, kelas_id, guru_id)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
    ");

    $pelajaranList = [
        [
            'TKJ-301',
            'Keamanan Jaringan',
            'Dasar keamanan jaringan, analisis paket TCP/IP, firewall, serta mitigasi SQL Injection dan XSS.',
            'Modul 1: Ancaman Lapisan Aplikasi; Modul 2: Packet Sniffing dengan Wireshark; Modul 3: Pengamanan Query SQL.',
            'Senin, 07:30 - 09:00',
            4,
            $kelasXiTkjId,
            $guruBudiId,
        ],
        [
            'TKJ-302',
            'Administrasi Sistem dan Server',
            'Konfigurasi layanan Linux, DNS, web server Nginx/Apache, dan otomasi pencadangan server sekolah.',
            'Modul 1: Manajemen Proses & Layanan; Modul 2: Virtual Host & TLS; Modul 3: Monitoring Log.',
            'Rabu, 10:00 - 11:30',
            4,
            $kelasXiTkjId,
            $guruBudiId,
        ],
        [
            'RPL-401',
            'Pemrograman Web PHP dan SQL',
            'Membangun aplikasi web dinamis berbasis PHP 8, autentikasi sesi, dan integrasi API REST.',
            'Modul 1: Routing & Controller PHP; Modul 2: Manajemen Sesi Aman; Modul 3: Validasi Input Server-Side.',
            'Selasa, 08:00 - 10:00',
            4,
            $kelasXiiRplId,
            $guruBudiId,
        ],
        [
            'RPL-402',
            'Basis Data Relasional',
            'Perancangan skema tabel ternormalisasi, relasi kunci asing, indeks, dan optimasi kueri.',
            'Modul 1: ERD & Normalisasi 3NF; Modul 2: Join & Agregasi; Modul 3: Backup & Restore Database.',
            'Kamis, 13:00 - 14:30',
            3,
            $kelasXiiRplId,
            $guruBudiId,
        ],
        [
            'MAT-201',
            'Matematika Lanjut',
            'Kalkulus diferensial, matriks transformasi, dan kombinatorika untuk pemodelan sains.',
            'Modul 1: Limit & Turunan; Modul 2: Aljabar Matriks; Modul 3: Peluang Diskrit.',
            'Senin, 09:30 - 11:00',
            4,
            $kelasXId,
            $guruSitiId,
        ],
        [
            'FIS-202',
            'Fisika Terapan',
            'Mekanika fluida, gelombang elektromagnetik, dan prinsip dasar rangkaian listrik arus searah.',
            'Modul 1: Hukum Kirchhoff; Modul 2: Spektrum Gelombang; Modul 3: Praktikum Osiloskop.',
            'Selasa, 10:00 - 11:30',
            3,
            $kelasXiIpaId,
            $guruSitiId,
        ],
        [
            'IND-101',
            'Bahasa Indonesia Akademik',
            'Penulisan karya ilmiah, penyusunan laporan praktikum, serta penyuntingan paragraf efektif.',
            'Modul 1: Struktur Teks Eksposisi; Modul 2: Sitasi & Daftar Pustaka; Modul 3: Presentasi Ilmiah.',
            'Rabu, 07:30 - 09:00',
            3,
            $kelasXId,
            $guruHendroId,
        ],
        [
            'PKN-102',
            'Etika Digital dan Kewarganegaraan',
            'Etika penggunaan jaringan publik, perlindungan data pribadi, dan regulasi keamanan siber nasional.',
            'Modul 1: Privasi Data Siswa; Modul 2: Etika Pengungkapan Kerentanan; Modul 3: Hukum Informasi Digital.',
            'Jumat, 08:00 - 09:30',
            2,
            $kelasXiIpaId,
            $guruHendroId,
        ],
    ];

    foreach ($pelajaranList as $item) {
        $insertPelajaran->execute($item);
    }

    $pdo->prepare("INSERT INTO audit_logs (actor_id, actor_role, action, detail) VALUES (NULL, 'system', 'seed_database', ?)")
        ->execute(['Inisialisasi basis data SMA Nawa Prakarsa selesai (1 admin, 3 guru, 500 siswa angkatan 10 Mei 2026, 4 kelas, 8 pelajaran).']);
}
