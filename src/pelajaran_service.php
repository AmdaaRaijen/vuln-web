<?php
declare(strict_types=1);

require_once dirname(__DIR__) . '/config/env.php';

/**
 * Layanan Pencarian Pelajaran.
 *
 * CATATAN LAB:
 * Saat menggunakan PostgreSQL (DB_DRIVER=pgsql), koneksi PDO diaktifkan dengan
 * PDO::PGSQL_ATTR_DISABLE_PREPARES => true agar beralih ke protokol simple query.
 */
function searchPelajaranUnsanitized(PDO $pdo, string $query): array
{
    $driver = strtolower(envValue('DB_DRIVER', 'pgsql'));
    $isPgsql = in_array($driver, ['pgsql', 'postgres', 'postgresql'], true);

    if ($isPgsql) {
        $host = envValue('DB_HOST', '127.0.0.1');
        $port = envValue('DB_PORT', '5432');
        $dbName = envValue('DB_NAME', 'school_lab');
        $user = envValue('DB_USER', 'school_user');
        $pass = envValue('DB_PASS', 'school_pass');
        $dsn = "pgsql:host={$host};port={$port};dbname={$dbName}";

        $pdo = new PDO($dsn, $user, $pass, [
            PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
            PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
            PDO::PGSQL_ATTR_DISABLE_PREPARES => true, // Beralih ke protokol simple query
        ]);
    }

    $likeOperator = $isPgsql ? 'ILIKE' : 'LIKE';
    $sql = "SELECT p.id, p.kode, p.nama, p.deskripsi, p.materi, p.jadwal, p.sks, k.nama AS nama_kelas, u.nama_lengkap AS nama_guru FROM pelajaran p LEFT JOIN kelas k ON p.kelas_id = k.id LEFT JOIN users u ON p.guru_id = u.id WHERE p.nama {$likeOperator} '%$query%' OR p.kode {$likeOperator} '%$query%' OR p.deskripsi {$likeOperator} '%$query%' OR k.nama {$likeOperator} '%$query%' ORDER BY p.id ASC";

    $stmt = $pdo->query($sql);
    if (!$stmt || $stmt->columnCount() === 0) {
        return [];
    }

    return $stmt->fetchAll(PDO::FETCH_ASSOC);
}
