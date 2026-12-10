<?php
declare(strict_types=1);

require_once __DIR__ . '/db.php';

function getSessionToken(): ?string
{
    if (!empty($_COOKIE['school_session'])) {
        return (string) $_COOKIE['school_session'];
    }
    $auth = $_SERVER['HTTP_AUTHORIZATION'] ?? '';
    if (str_starts_with($auth, 'Bearer ')) {
        return trim(substr($auth, 7));
    }
    return null;
}

function currentUser(PDO $pdo): ?array
{
    $token = getSessionToken();
    if (!$token) {
        return null;
    }

    $now = date('Y-m-d H:i:s');
    $stmt = $pdo->prepare("
        SELECT u.id, u.username, u.nama_lengkap, u.email, u.role, u.nomor_induk,
               u.kelas_id, u.telepon, u.alamat, u.bio, u.created_at,
               k.nama AS nama_kelas, k.tingkat, k.jurusan, k.ruang
        FROM sessions s
        JOIN users u ON s.user_id = u.id
        LEFT JOIN kelas k ON u.kelas_id = k.id
        WHERE s.token = ? AND s.expires_at > ?
        LIMIT 1
    ");
    $stmt->execute([$token, $now]);
    $user = $stmt->fetch(PDO::FETCH_ASSOC);
    return $user ?: null;
}

function logAudit(PDO $pdo, ?int $actorId, string $actorRole, string $action, string $detail): void
{
    try {
        $stmt = $pdo->prepare("INSERT INTO audit_logs (actor_id, actor_role, action, detail) VALUES (?, ?, ?, ?)");
        $stmt->execute([$actorId, $actorRole, $action, $detail]);
    } catch (Throwable $e) {
        // Ignore audit failure
    }
}
