<?php
declare(strict_types=1);

/**
 * Layanan Pencarian Pelajaran.
 *
 * CATATAN LAB KEAMANAN JARINGAN:
 * Fungsi searchPelajaranUnsanitized() sengaja tidak menggunakan prepared statement
 * maupun sanitasi input pada parameter $query untuk mensimulasikan celah SQL Injection.
 */
function searchPelajaranUnsanitized(PDO $pdo, string $query): array
{
    $sql = "SELECT p.id, p.kode, p.nama, p.deskripsi, p.materi, p.jadwal, p.sks, k.nama AS nama_kelas, u.nama_lengkap AS nama_guru FROM pelajaran p LEFT JOIN kelas k ON p.kelas_id = k.id LEFT JOIN users u ON p.guru_id = u.id WHERE p.nama LIKE '%$query%' OR p.kode LIKE '%$query%' OR p.deskripsi LIKE '%$query%' OR k.nama LIKE '%$query%' ORDER BY p.id ASC";

    $stmt = $pdo->query($sql);
    return $stmt ? $stmt->fetchAll(PDO::FETCH_ASSOC) : [];
}
