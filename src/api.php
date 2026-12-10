<?php
declare(strict_types=1);

require_once __DIR__ . '/db.php';
require_once __DIR__ . '/auth.php';
require_once __DIR__ . '/pelajaran_service.php';
require_once __DIR__ . '/mailer.php';

header('Content-Type: application/json; charset=utf-8');

function jsonResponse(array $payload, int $status = 200): never
{
    http_response_code($status);
    echo json_encode($payload, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    exit;
}

function getJsonBody(): array
{
    $raw = file_get_contents('php://input');
    if ($raw === false || trim($raw) === '') {
        return $_POST ?: [];
    }
    $decoded = json_decode($raw, true);
    if (is_array($decoded)) {
        return $decoded;
    }
    return $_POST ?: [];
}

function requireAuth(PDO $pdo): array
{
    $user = currentUser($pdo);
    if (!$user) {
        jsonResponse(['ok' => false, 'error' => 'Sesi tidak valid atau belum login.'], 401);
    }
    return $user;
}

function requireRole(PDO $pdo, array $roles): array
{
    $user = requireAuth($pdo);
    if (!in_array($user['role'], $roles, true)) {
        jsonResponse(['ok' => false, 'error' => 'Akses ditolak untuk peran ' . $user['role'] . '.'], 403);
    }
    return $user;
}

try {
    $pdo = getDb();
} catch (Throwable $e) {
    jsonResponse(['ok' => false, 'error' => $e->getMessage()], 500);
}

$method = strtoupper($_SERVER['REQUEST_METHOD'] ?? 'GET');
$uriPath = parse_url($_SERVER['REQUEST_URI'] ?? '/', PHP_URL_PATH) ?: '/';
$path = preg_replace('#^/api#', '', $uriPath);
$path = '/' . trim((string) $path, '/');

// =========================================================================
// 1. AUTHENTICATION & STUDENT PASSWORD RESET
// =========================================================================

if ($path === '/auth/login' && $method === 'POST') {
    $body = getJsonBody();
    $identifier = trim((string) ($body['username'] ?? $body['email'] ?? ''));
    $password = (string) ($body['password'] ?? '');

    if ($identifier === '' || $password === '') {
        jsonResponse(['ok' => false, 'error' => 'Username/email dan password wajib diisi.'], 400);
    }

    $stmt = $pdo->prepare("SELECT * FROM users WHERE username = ? OR email = ? OR nomor_induk = ? LIMIT 1");
    $stmt->execute([$identifier, $identifier, $identifier]);
    $user = $stmt->fetch(PDO::FETCH_ASSOC);

    if (!$user || !password_verify($password, $user['password_hash'])) {
        logAudit($pdo, null, 'guest', 'login_failed', "Percobaan login gagal untuk: {$identifier}");
        jsonResponse(['ok' => false, 'error' => 'Username, email, atau password salah.'], 401);
    }

    $token = bin2hex(random_bytes(32));
    $expires = date('Y-m-d H:i:s', time() + 86400 * 3);
    $pdo->prepare("INSERT INTO sessions (token, user_id, expires_at) VALUES (?, ?, ?)")
        ->execute([$token, $user['id'], $expires]);

    setcookie('school_session', $token, [
        'expires' => time() + 86400 * 3,
        'path' => '/',
        'httponly' => true,
        'samesite' => 'Lax',
    ]);

    logAudit($pdo, (int) $user['id'], $user['role'], 'login_success', "Login berhasil ({$user['username']}).");

    $safeUser = currentUser($pdo);
    if (!$safeUser) {
        $stmt2 = $pdo->prepare("
            SELECT u.id, u.username, u.nama_lengkap, u.email, u.role, u.nomor_induk,
                   u.kelas_id, u.telepon, u.alamat, u.bio, u.created_at,
                   k.nama AS nama_kelas, k.tingkat, k.jurusan, k.ruang
            FROM users u
            LEFT JOIN kelas k ON u.kelas_id = k.id
            WHERE u.id = ?
        ");
        $stmt2->execute([$user['id']]);
        $safeUser = $stmt2->fetch(PDO::FETCH_ASSOC);
    }

    jsonResponse(['ok' => true, 'token' => $token, 'user' => $safeUser]);
}

if ($path === '/auth/logout' && $method === 'POST') {
    $token = getSessionToken();
    $user = currentUser($pdo);
    if ($token) {
        $pdo->prepare("DELETE FROM sessions WHERE token = ?")->execute([$token]);
    }
    setcookie('school_session', '', [
        'expires' => time() - 3600,
        'path' => '/',
        'httponly' => true,
        'samesite' => 'Lax',
    ]);
    if ($user) {
        logAudit($pdo, (int) $user['id'], $user['role'], 'logout', "Logout akun {$user['username']}.");
    }
    jsonResponse(['ok' => true]);
}

if ($path === '/auth/me' && $method === 'GET') {
    $user = currentUser($pdo);
    if (!$user) {
        jsonResponse(['ok' => false, 'authenticated' => false, 'user' => null], 200);
    }
    jsonResponse(['ok' => true, 'authenticated' => true, 'user' => $user]);
}

if ($path === '/auth/forgot-password' && $method === 'POST') {
    $body = getJsonBody();
    $email = trim((string) ($body['email'] ?? ''));

    if ($email === '' || !filter_var($email, FILTER_VALIDATE_EMAIL)) {
        jsonResponse(['ok' => false, 'error' => 'Masukkan alamat email siswa yang valid.'], 400);
    }

    $stmt = $pdo->prepare("SELECT * FROM users WHERE email = ? LIMIT 1");
    $stmt->execute([$email]);
    $user = $stmt->fetch(PDO::FETCH_ASSOC);

    if (!$user) {
        jsonResponse(['ok' => false, 'error' => 'Email siswa tidak terdaftar dalam sistem sekolah.'], 404);
    }

    if ($user['role'] !== 'siswa') {
        jsonResponse(['ok' => false, 'error' => 'Fitur reset password mandiri via email ini khusus untuk akun siswa.'], 403);
    }

    $resetToken = bin2hex(random_bytes(16));
    $resetExpires = date('Y-m-d H:i:s', time() + 1800);

    $pdo->prepare("UPDATE users SET reset_token = ?, reset_expires = ? WHERE id = ?")
        ->execute([$resetToken, $resetExpires, $user['id']]);

    $mailResult = sendStudentResetEmail($pdo, $user, $resetToken);
    logAudit($pdo, (int) $user['id'], 'siswa', 'password_reset_requested', "Permintaan reset password dikirim ke {$email} ({$mailResult['status']}).");

    jsonResponse([
        'ok' => true,
        'message' => "Tautan reset password telah dikirim ke email {$email}.",
        'delivery' => [
            'mode' => $mailResult['transport_mode'],
            'status' => $mailResult['status'],
            'outbox_id' => $mailResult['outbox_id'],
            'smtp_error' => $mailResult['smtp_error'],
        ],
    ]);
}

if ($path === '/auth/reset-password' && $method === 'POST') {
    $body = getJsonBody();
    $token = trim((string) ($body['token'] ?? ''));
    $newPassword = (string) ($body['new_password'] ?? '');

    if ($token === '' || strlen($newPassword) < 6) {
        jsonResponse(['ok' => false, 'error' => 'Token reset dan password baru (minimal 6 karakter) wajib diisi.'], 400);
    }

    $now = date('Y-m-d H:i:s');
    $stmt = $pdo->prepare("SELECT * FROM users WHERE reset_token = ? AND role = 'siswa' LIMIT 1");
    $stmt->execute([$token]);
    $user = $stmt->fetch(PDO::FETCH_ASSOC);

    if (!$user) {
        jsonResponse(['ok' => false, 'error' => 'Token reset password tidak ditemukan atau tidak valid.'], 400);
    }

    if (empty($user['reset_expires']) || $user['reset_expires'] < $now) {
        jsonResponse(['ok' => false, 'error' => 'Token reset password sudah kedaluwarsa. Silakan ajukan ulang.'], 400);
    }

    $hash = password_hash($newPassword, PASSWORD_BCRYPT);
    $pdo->prepare("UPDATE users SET password_hash = ?, reset_token = NULL, reset_expires = NULL WHERE id = ?")
        ->execute([$hash, $user['id']]);

    logAudit($pdo, (int) $user['id'], 'siswa', 'password_reset_completed', "Password siswa {$user['username']} berhasil diatur ulang.");

    jsonResponse(['ok' => true, 'message' => 'Password baru berhasil disimpan. Silakan login kembali.']);
}

if ($path === '/lab/mailbox' && $method === 'GET') {
    $rows = $pdo->query("SELECT id, recipient_email, subject, body_text, body_html, reset_token, transport_mode, status, created_at FROM email_outbox ORDER BY id DESC LIMIT 30")
        ->fetchAll(PDO::FETCH_ASSOC);
    jsonResponse(['ok' => true, 'emails' => $rows]);
}

// =========================================================================
// 2. PUBLIC CLASS & SUBJECT INFORMATION + DELIBERATE UNSANITIZED SEARCH
// =========================================================================

if ($path === '/public/overview' && $method === 'GET') {
    $kelas = $pdo->query("
        SELECT k.*, u.nama_lengkap AS wali_kelas_nama,
               (SELECT COUNT(*) FROM users s WHERE s.kelas_id = k.id AND s.role = 'siswa') AS jumlah_siswa,
               (SELECT COUNT(*) FROM pelajaran p WHERE p.kelas_id = k.id) AS jumlah_pelajaran
        FROM kelas k
        LEFT JOIN users u ON k.wali_kelas_id = u.id
        ORDER BY k.tingkat ASC, k.nama ASC
    ")->fetchAll(PDO::FETCH_ASSOC);

    $pelajaran = $pdo->query("
        SELECT p.id, p.kode, p.nama, p.deskripsi, p.materi, p.jadwal, p.sks,
               p.kelas_id, p.guru_id,
               k.nama AS nama_kelas, u.nama_lengkap AS nama_guru
        FROM pelajaran p
        LEFT JOIN kelas k ON p.kelas_id = k.id
        LEFT JOIN users u ON p.guru_id = u.id
        ORDER BY p.id ASC
    ")->fetchAll(PDO::FETCH_ASSOC);

    $siteLogo = '';
    try {
        $logoVal = $pdo->query("SELECT setting_value FROM settings WHERE setting_key = 'site_logo' LIMIT 1")->fetchColumn();
        if ($logoVal !== false) {
            $siteLogo = (string) $logoVal;
        }
    } catch (Throwable $e) {
        $siteLogo = '';
    }

    $stats = [
        'kelas' => count($kelas),
        'pelajaran' => count($pelajaran),
        'guru' => (int) $pdo->query("SELECT COUNT(*) FROM users WHERE role = 'guru'")->fetchColumn(),
        'siswa' => (int) $pdo->query("SELECT COUNT(*) FROM users WHERE role = 'siswa'")->fetchColumn(),
    ];

    jsonResponse(['ok' => true, 'site_logo' => $siteLogo, 'stats' => $stats, 'kelas' => $kelas, 'pelajaran' => $pelajaran]);
}

if ($path === '/public/settings' && $method === 'GET') {
    $siteLogo = '';
    try {
        $logoVal = $pdo->query("SELECT setting_value FROM settings WHERE setting_key = 'site_logo' LIMIT 1")->fetchColumn();
        if ($logoVal !== false) {
            $siteLogo = (string) $logoVal;
        }
    } catch (Throwable $e) {
        $siteLogo = '';
    }
    jsonResponse(['ok' => true, 'site_logo' => $siteLogo]);
}

if ($path === '/kelas' && $method === 'GET') {
    $rows = $pdo->query("
        SELECT k.*, u.nama_lengkap AS wali_kelas_nama,
               (SELECT COUNT(*) FROM users s WHERE s.kelas_id = k.id AND s.role = 'siswa') AS jumlah_siswa,
               (SELECT COUNT(*) FROM pelajaran p WHERE p.kelas_id = k.id) AS jumlah_pelajaran
        FROM kelas k
        LEFT JOIN users u ON k.wali_kelas_id = u.id
        ORDER BY k.tingkat ASC, k.nama ASC
    ")->fetchAll(PDO::FETCH_ASSOC);
    jsonResponse(['ok' => true, 'kelas' => $rows]);
}

if ($path === '/pelajaran' && $method === 'GET') {
    $rows = $pdo->query("
        SELECT p.id, p.kode, p.nama, p.deskripsi, p.materi, p.jadwal, p.sks,
               p.kelas_id, p.guru_id,
               k.nama AS nama_kelas, u.nama_lengkap AS nama_guru
        FROM pelajaran p
        LEFT JOIN kelas k ON p.kelas_id = k.id
        LEFT JOIN users u ON p.guru_id = u.id
        ORDER BY p.id ASC
    ")->fetchAll(PDO::FETCH_ASSOC);
    jsonResponse(['ok' => true, 'pelajaran' => $rows]);
}

// DELIBERATE VULNERABILITY: Unsanitized SQL query function in search pelajaran endpoint
// Hanya dapat diakses setelah login dengan minimal role siswa
if ($path === '/pelajaran/search' && $method === 'GET') {
    requireRole($pdo, ['siswa', 'guru', 'admin']);
    $q = (string) ($_GET['q'] ?? '');
    try {
        $results = searchPelajaranUnsanitized($pdo, $q);
        jsonResponse([
            'ok' => true,
            'query' => $q,
            'count' => count($results),
            'results' => $results,
        ]);
    } catch (Throwable $e) {
        jsonResponse([
            'ok' => false,
            'query' => $q,
            'error' => $e->getMessage(),
        ], 500);
    }
}

// =========================================================================
// 3. PROFILE EDIT FOR EVERY ROLE (ADMIN, GURU, SISWA)
// =========================================================================

if ($path === '/profile' && ($method === 'PUT' || $method === 'POST')) {
    $user = requireAuth($pdo);
    $body = getJsonBody();

    $nama = trim((string) ($body['nama_lengkap'] ?? $user['nama_lengkap']));
    $email = trim((string) ($body['email'] ?? $user['email']));
    $telepon = trim((string) ($body['telepon'] ?? $user['telepon']));
    $alamat = trim((string) ($body['alamat'] ?? $user['alamat']));
    $bio = trim((string) ($body['bio'] ?? $user['bio']));
    $currentPass = (string) ($body['current_password'] ?? '');
    $newPass = (string) ($body['new_password'] ?? '');

    if ($nama === '' || !filter_var($email, FILTER_VALIDATE_EMAIL)) {
        jsonResponse(['ok' => false, 'error' => 'Nama lengkap dan email valid wajib diisi.'], 400);
    }

    // Check email uniqueness
    $dup = $pdo->prepare("SELECT id FROM users WHERE email = ? AND id != ? LIMIT 1");
    $dup->execute([$email, $user['id']]);
    if ($dup->fetch()) {
        jsonResponse(['ok' => false, 'error' => 'Email sudah dipakai oleh pengguna lain.'], 409);
    }

    if ($newPass !== '') {
        if (strlen($newPass) < 6) {
            jsonResponse(['ok' => false, 'error' => 'Password baru minimal 6 karakter.'], 400);
        }
        $row = $pdo->prepare("SELECT password_hash FROM users WHERE id = ?");
        $row->execute([$user['id']]);
        $hashRow = $row->fetch(PDO::FETCH_ASSOC);
        if (!$hashRow || !password_verify($currentPass, $hashRow['password_hash'])) {
            jsonResponse(['ok' => false, 'error' => 'Password saat ini tidak cocok.'], 400);
        }
        $newHash = password_hash($newPass, PASSWORD_BCRYPT);
        $pdo->prepare("
            UPDATE users
            SET nama_lengkap = ?, email = ?, telepon = ?, alamat = ?, bio = ?, password_hash = ?
            WHERE id = ?
        ")->execute([$nama, $email, $telepon, $alamat, $bio, $newHash, $user['id']]);
    } else {
        $pdo->prepare("
            UPDATE users
            SET nama_lengkap = ?, email = ?, telepon = ?, alamat = ?, bio = ?
            WHERE id = ?
        ")->execute([$nama, $email, $telepon, $alamat, $bio, $user['id']]);
    }

    logAudit($pdo, (int) $user['id'], $user['role'], 'update_profile', "Memperbarui profil {$user['username']}.");
    jsonResponse(['ok' => true, 'message' => 'Profil berhasil diperbarui.', 'user' => currentUser($pdo)]);
}

// =========================================================================
// 4. SISWA OVERVIEW & GURU CRUD PELAJARAN
// =========================================================================

if ($path === '/siswa/overview' && $method === 'GET') {
    $user = requireRole($pdo, ['siswa']);
    $kelasInfo = null;
    $kelasPelajaran = [];
    if (!empty($user['kelas_id'])) {
        $stmt = $pdo->prepare("
            SELECT k.*, u.nama_lengkap AS wali_kelas_nama,
                   (SELECT COUNT(*) FROM users s WHERE s.kelas_id = k.id AND s.role = 'siswa') AS jumlah_siswa
            FROM kelas k
            LEFT JOIN users u ON k.wali_kelas_id = u.id
            WHERE k.id = ?
        ");
        $stmt->execute([$user['kelas_id']]);
        $kelasInfo = $stmt->fetch(PDO::FETCH_ASSOC) ?: null;

        $stmt2 = $pdo->prepare("
            SELECT p.*, u.nama_lengkap AS nama_guru
            FROM pelajaran p
            LEFT JOIN users u ON p.guru_id = u.id
            WHERE p.kelas_id = ?
            ORDER BY p.id ASC
        ");
        $stmt2->execute([$user['kelas_id']]);
        $kelasPelajaran = $stmt2->fetchAll(PDO::FETCH_ASSOC);
    }
    jsonResponse(['ok' => true, 'kelas' => $kelasInfo, 'pelajaran_kelas' => $kelasPelajaran]);
}

if ($path === '/guru/pelajaran' && $method === 'GET') {
    $user = requireRole($pdo, ['guru']);
    $stmt = $pdo->prepare("
        SELECT p.*, k.nama AS nama_kelas, u.nama_lengkap AS nama_guru
        FROM pelajaran p
        LEFT JOIN kelas k ON p.kelas_id = k.id
        LEFT JOIN users u ON p.guru_id = u.id
        WHERE p.guru_id = ?
        ORDER BY p.id DESC
    ");
    $stmt->execute([$user['id']]);
    $rows = $stmt->fetchAll(PDO::FETCH_ASSOC);
    jsonResponse(['ok' => true, 'pelajaran' => $rows]);
}

if ($path === '/guru/pelajaran' && $method === 'POST') {
    $user = requireRole($pdo, ['guru']);
    $body = getJsonBody();

    $kode = strtoupper(trim((string) ($body['kode'] ?? '')));
    $nama = trim((string) ($body['nama'] ?? ''));
    $deskripsi = trim((string) ($body['deskripsi'] ?? ''));
    $materi = trim((string) ($body['materi'] ?? ''));
    $jadwal = trim((string) ($body['jadwal'] ?? ''));
    $sks = max(1, min(10, (int) ($body['sks'] ?? 2)));
    $kelasId = !empty($body['kelas_id']) ? (int) $body['kelas_id'] : null;
    $guruId = ($user['role'] === 'admin' && !empty($body['guru_id'])) ? (int) $body['guru_id'] : (int) $user['id'];

    if ($kode === '' || $nama === '') {
        jsonResponse(['ok' => false, 'error' => 'Kode dan nama pelajaran wajib diisi.'], 400);
    }

    try {
        $stmt = $pdo->prepare("
            INSERT INTO pelajaran (kode, nama, deskripsi, materi, jadwal, sks, kelas_id, guru_id)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ");
        $stmt->execute([$kode, $nama, $deskripsi, $materi, $jadwal, $sks, $kelasId, $guruId]);
        $newId = (int) $pdo->lastInsertId();
        logAudit($pdo, (int) $user['id'], $user['role'], 'guru_create_pelajaran', "Menambahkan pelajaran {$kode} - {$nama}");
        jsonResponse(['ok' => true, 'id' => $newId, 'message' => 'Pelajaran berhasil ditambahkan.'], 201);
    } catch (Throwable $e) {
        jsonResponse(['ok' => false, 'error' => 'Gagal menambah pelajaran (pastikan kode unik): ' . $e->getMessage()], 400);
    }
}

if (preg_match('#^/guru/pelajaran/(\d+)$#', $path, $m)) {
    $id = (int) $m[1];
    $user = requireRole($pdo, ['guru']);

    $check = $pdo->prepare("SELECT * FROM pelajaran WHERE id = ?");
    $check->execute([$id]);
    $existing = $check->fetch(PDO::FETCH_ASSOC);
    if (!$existing) {
        jsonResponse(['ok' => false, 'error' => 'Pelajaran tidak ditemukan.'], 404);
    }
    if ($user['role'] === 'guru' && (int) $existing['guru_id'] !== (int) $user['id']) {
        jsonResponse(['ok' => false, 'error' => 'Anda hanya dapat mengubah atau menghapus pelajaran yang Anda ampu.'], 403);
    }

    if ($method === 'PUT' || $method === 'POST') {
        $body = getJsonBody();
        $kode = strtoupper(trim((string) ($body['kode'] ?? $existing['kode'])));
        $nama = trim((string) ($body['nama'] ?? $existing['nama']));
        $deskripsi = trim((string) ($body['deskripsi'] ?? $existing['deskripsi']));
        $materi = trim((string) ($body['materi'] ?? $existing['materi']));
        $jadwal = trim((string) ($body['jadwal'] ?? $existing['jadwal']));
        $sks = max(1, min(10, (int) ($body['sks'] ?? $existing['sks'])));
        $kelasId = array_key_exists('kelas_id', $body)
            ? ($body['kelas_id'] ? (int) $body['kelas_id'] : null)
            : $existing['kelas_id'];

        if ($kode === '' || $nama === '') {
            jsonResponse(['ok' => false, 'error' => 'Kode dan nama pelajaran wajib diisi.'], 400);
        }

        try {
            $pdo->prepare("
                UPDATE pelajaran
                SET kode = ?, nama = ?, deskripsi = ?, materi = ?, jadwal = ?, sks = ?, kelas_id = ?
                WHERE id = ?
            ")->execute([$kode, $nama, $deskripsi, $materi, $jadwal, $sks, $kelasId, $id]);
            logAudit($pdo, (int) $user['id'], $user['role'], 'guru_update_pelajaran', "Memperbarui pelajaran {$kode} - {$nama}");
            jsonResponse(['ok' => true, 'message' => 'Pelajaran berhasil diperbarui.']);
        } catch (Throwable $e) {
            jsonResponse(['ok' => false, 'error' => 'Gagal memperbarui pelajaran: ' . $e->getMessage()], 400);
        }
    }

    if ($method === 'DELETE') {
        $pdo->prepare("DELETE FROM pelajaran WHERE id = ?")->execute([$id]);
        logAudit($pdo, (int) $user['id'], $user['role'], 'guru_delete_pelajaran', "Menghapus pelajaran {$existing['kode']} - {$existing['nama']}");
        jsonResponse(['ok' => true, 'message' => 'Pelajaran berhasil dihapus.']);
    }
}

// =========================================================================
// 5. FULL ADMIN CRUD (USERS, KELAS, PELAJARAN, AUDIT LOGS)
// =========================================================================

// --- Admin Users ---
if ($path === '/admin/users' && $method === 'GET') {
    requireRole($pdo, ['admin']);
    $rows = $pdo->query("
        SELECT u.id, u.username, u.nama_lengkap, u.email, u.role, u.nomor_induk,
               u.kelas_id, u.telepon, u.alamat, u.bio, u.created_at,
               k.nama AS nama_kelas
        FROM users u
        LEFT JOIN kelas k ON u.kelas_id = k.id
        ORDER BY CASE u.role WHEN 'admin' THEN 1 WHEN 'guru' THEN 2 ELSE 3 END, u.id ASC
    ")->fetchAll(PDO::FETCH_ASSOC);
    jsonResponse(['ok' => true, 'users' => $rows]);
}

if ($path === '/admin/users' && $method === 'POST') {
    $admin = requireRole($pdo, ['admin']);
    $body = getJsonBody();

    $username = trim((string) ($body['username'] ?? ''));
    $nama = trim((string) ($body['nama_lengkap'] ?? ''));
    $email = trim((string) ($body['email'] ?? ''));
    $password = (string) ($body['password'] ?? 'sekolah123');
    $role = trim((string) ($body['role'] ?? 'siswa'));
    $nomorInduk = trim((string) ($body['nomor_induk'] ?? ''));
    $kelasId = ($role === 'siswa' && !empty($body['kelas_id'])) ? (int) $body['kelas_id'] : null;
    $telepon = trim((string) ($body['telepon'] ?? ''));
    $alamat = trim((string) ($body['alamat'] ?? ''));
    $bio = trim((string) ($body['bio'] ?? ''));

    if ($username === '' || $nama === '' || !filter_var($email, FILTER_VALIDATE_EMAIL)) {
        jsonResponse(['ok' => false, 'error' => 'Username, nama lengkap, dan email valid wajib diisi.'], 400);
    }
    if (!in_array($role, ['admin', 'guru', 'siswa'], true)) {
        jsonResponse(['ok' => false, 'error' => 'Role harus admin, guru, atau siswa.'], 400);
    }

    try {
        $hash = password_hash($password ?: 'sekolah123', PASSWORD_BCRYPT);
        $pdo->prepare("
            INSERT INTO users (username, nama_lengkap, email, password_hash, role, nomor_induk, kelas_id, telepon, alamat, bio)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ")->execute([$username, $nama, $email, $hash, $role, $nomorInduk, $kelasId, $telepon, $alamat, $bio]);

        $newId = (int) $pdo->lastInsertId();
        logAudit($pdo, (int) $admin['id'], 'admin', 'admin_create_user', "Menambahkan user {$username} ({$role})");
        jsonResponse(['ok' => true, 'id' => $newId, 'message' => 'Pengguna berhasil dibuat.'], 201);
    } catch (Throwable $e) {
        jsonResponse(['ok' => false, 'error' => 'Gagal membuat pengguna (username/email mungkin sudah dipakai): ' . $e->getMessage()], 400);
    }
}

if (preg_match('#^/admin/users/(\d+)$#', $path, $m)) {
    $id = (int) $m[1];
    $admin = requireRole($pdo, ['admin']);

    $check = $pdo->prepare("SELECT * FROM users WHERE id = ?");
    $check->execute([$id]);
    $existing = $check->fetch(PDO::FETCH_ASSOC);
    if (!$existing) {
        jsonResponse(['ok' => false, 'error' => 'Pengguna tidak ditemukan.'], 404);
    }

    if ($method === 'PUT' || $method === 'POST') {
        $body = getJsonBody();
        $username = trim((string) ($body['username'] ?? $existing['username']));
        $nama = trim((string) ($body['nama_lengkap'] ?? $existing['nama_lengkap']));
        $email = trim((string) ($body['email'] ?? $existing['email']));
        $role = trim((string) ($body['role'] ?? $existing['role']));
        $nomorInduk = trim((string) ($body['nomor_induk'] ?? $existing['nomor_induk']));
        $kelasId = ($role === 'siswa')
            ? (array_key_exists('kelas_id', $body) ? ($body['kelas_id'] ? (int) $body['kelas_id'] : null) : $existing['kelas_id'])
            : null;
        $telepon = trim((string) ($body['telepon'] ?? $existing['telepon']));
        $alamat = trim((string) ($body['alamat'] ?? $existing['alamat']));
        $bio = trim((string) ($body['bio'] ?? $existing['bio']));
        $newPass = (string) ($body['password'] ?? '');

        if ($username === '' || $nama === '' || !filter_var($email, FILTER_VALIDATE_EMAIL)) {
            jsonResponse(['ok' => false, 'error' => 'Username, nama lengkap, dan email valid wajib diisi.'], 400);
        }
        if (!in_array($role, ['admin', 'guru', 'siswa'], true)) {
            jsonResponse(['ok' => false, 'error' => 'Role tidak valid.'], 400);
        }

        try {
            if ($newPass !== '') {
                $hash = password_hash($newPass, PASSWORD_BCRYPT);
                $pdo->prepare("
                    UPDATE users
                    SET username = ?, nama_lengkap = ?, email = ?, password_hash = ?, role = ?,
                        nomor_induk = ?, kelas_id = ?, telepon = ?, alamat = ?, bio = ?
                    WHERE id = ?
                ")->execute([$username, $nama, $email, $hash, $role, $nomorInduk, $kelasId, $telepon, $alamat, $bio, $id]);
            } else {
                $pdo->prepare("
                    UPDATE users
                    SET username = ?, nama_lengkap = ?, email = ?, role = ?,
                        nomor_induk = ?, kelas_id = ?, telepon = ?, alamat = ?, bio = ?
                    WHERE id = ?
                ")->execute([$username, $nama, $email, $role, $nomorInduk, $kelasId, $telepon, $alamat, $bio, $id]);
            }
            logAudit($pdo, (int) $admin['id'], 'admin', 'admin_update_user', "Memperbarui user #{$id} ({$username})");
            jsonResponse(['ok' => true, 'message' => 'Data pengguna berhasil diperbarui.']);
        } catch (Throwable $e) {
            jsonResponse(['ok' => false, 'error' => 'Gagal memperbarui pengguna: ' . $e->getMessage()], 400);
        }
    }

    if ($method === 'DELETE') {
        if ((int) $admin['id'] === $id) {
            jsonResponse(['ok' => false, 'error' => 'Tidak dapat menghapus akun admin yang sedang digunakan.'], 400);
        }
        $pdo->prepare("DELETE FROM users WHERE id = ?")->execute([$id]);
        logAudit($pdo, (int) $admin['id'], 'admin', 'admin_delete_user', "Menghapus user #{$id} ({$existing['username']})");
        jsonResponse(['ok' => true, 'message' => 'Pengguna berhasil dihapus.']);
    }
}

// --- Admin Kelas ---
if ($path === '/admin/kelas' && $method === 'GET') {
    requireRole($pdo, ['admin']);
    $rows = $pdo->query("
        SELECT k.*, u.nama_lengkap AS wali_kelas_nama,
               (SELECT COUNT(*) FROM users s WHERE s.kelas_id = k.id AND s.role = 'siswa') AS jumlah_siswa,
               (SELECT COUNT(*) FROM pelajaran p WHERE p.kelas_id = k.id) AS jumlah_pelajaran
        FROM kelas k
        LEFT JOIN users u ON k.wali_kelas_id = u.id
        ORDER BY k.tingkat ASC, k.nama ASC
    ")->fetchAll(PDO::FETCH_ASSOC);
    jsonResponse(['ok' => true, 'kelas' => $rows]);
}

if ($path === '/admin/kelas' && $method === 'POST') {
    $admin = requireRole($pdo, ['admin']);
    $body = getJsonBody();

    $nama = trim((string) ($body['nama'] ?? ''));
    $tingkat = trim((string) ($body['tingkat'] ?? 'X'));
    $jurusan = trim((string) ($body['jurusan'] ?? ''));
    $ruang = trim((string) ($body['ruang'] ?? ''));
    $kapasitas = max(1, (int) ($body['kapasitas'] ?? 32));
    $tahun = trim((string) ($body['tahun_ajaran'] ?? '2026/2027'));
    $waliId = !empty($body['wali_kelas_id']) ? (int) $body['wali_kelas_id'] : null;

    if ($nama === '' || $jurusan === '' || $ruang === '') {
        jsonResponse(['ok' => false, 'error' => 'Nama kelas, jurusan, dan ruang wajib diisi.'], 400);
    }

    try {
        $pdo->prepare("
            INSERT INTO kelas (nama, tingkat, jurusan, ruang, kapasitas, tahun_ajaran, wali_kelas_id)
            VALUES (?, ?, ?, ?, ?, ?, ?)
        ")->execute([$nama, $tingkat, $jurusan, $ruang, $kapasitas, $tahun, $waliId]);
        $newId = (int) $pdo->lastInsertId();
        logAudit($pdo, (int) $admin['id'], 'admin', 'admin_create_kelas', "Menambahkan kelas {$nama}");
        jsonResponse(['ok' => true, 'id' => $newId, 'message' => 'Kelas berhasil ditambahkan.'], 201);
    } catch (Throwable $e) {
        jsonResponse(['ok' => false, 'error' => 'Gagal menambah kelas: ' . $e->getMessage()], 400);
    }
}

if (preg_match('#^/admin/kelas/(\d+)$#', $path, $m)) {
    $id = (int) $m[1];
    $admin = requireRole($pdo, ['admin']);

    $check = $pdo->prepare("SELECT * FROM kelas WHERE id = ?");
    $check->execute([$id]);
    $existing = $check->fetch(PDO::FETCH_ASSOC);
    if (!$existing) {
        jsonResponse(['ok' => false, 'error' => 'Kelas tidak ditemukan.'], 404);
    }

    if ($method === 'PUT' || $method === 'POST') {
        $body = getJsonBody();
        $nama = trim((string) ($body['nama'] ?? $existing['nama']));
        $tingkat = trim((string) ($body['tingkat'] ?? $existing['tingkat']));
        $jurusan = trim((string) ($body['jurusan'] ?? $existing['jurusan']));
        $ruang = trim((string) ($body['ruang'] ?? $existing['ruang']));
        $kapasitas = max(1, (int) ($body['kapasitas'] ?? $existing['kapasitas']));
        $tahun = trim((string) ($body['tahun_ajaran'] ?? $existing['tahun_ajaran']));
        $waliId = array_key_exists('wali_kelas_id', $body)
            ? ($body['wali_kelas_id'] ? (int) $body['wali_kelas_id'] : null)
            : $existing['wali_kelas_id'];

        try {
            $pdo->prepare("
                UPDATE kelas
                SET nama = ?, tingkat = ?, jurusan = ?, ruang = ?, kapasitas = ?, tahun_ajaran = ?, wali_kelas_id = ?
                WHERE id = ?
            ")->execute([$nama, $tingkat, $jurusan, $ruang, $kapasitas, $tahun, $waliId, $id]);
            logAudit($pdo, (int) $admin['id'], 'admin', 'admin_update_kelas', "Memperbarui kelas #{$id} ({$nama})");
            jsonResponse(['ok' => true, 'message' => 'Data kelas berhasil diperbarui.']);
        } catch (Throwable $e) {
            jsonResponse(['ok' => false, 'error' => 'Gagal memperbarui kelas: ' . $e->getMessage()], 400);
        }
    }

    if ($method === 'DELETE') {
        $pdo->prepare("DELETE FROM kelas WHERE id = ?")->execute([$id]);
        logAudit($pdo, (int) $admin['id'], 'admin', 'admin_delete_kelas', "Menghapus kelas #{$id} ({$existing['nama']})");
        jsonResponse(['ok' => true, 'message' => 'Kelas berhasil dihapus.']);
    }
}

// --- Admin Pelajaran ---
if ($path === '/admin/pelajaran' && $method === 'GET') {
    requireRole($pdo, ['admin']);
    $rows = $pdo->query("
        SELECT p.*, k.nama AS nama_kelas, u.nama_lengkap AS nama_guru
        FROM pelajaran p
        LEFT JOIN kelas k ON p.kelas_id = k.id
        LEFT JOIN users u ON p.guru_id = u.id
        ORDER BY p.id ASC
    ")->fetchAll(PDO::FETCH_ASSOC);
    jsonResponse(['ok' => true, 'pelajaran' => $rows]);
}

if ($path === '/admin/pelajaran' && $method === 'POST') {
    $admin = requireRole($pdo, ['admin']);
    $body = getJsonBody();

    $kode = strtoupper(trim((string) ($body['kode'] ?? '')));
    $nama = trim((string) ($body['nama'] ?? ''));
    $deskripsi = trim((string) ($body['deskripsi'] ?? ''));
    $materi = trim((string) ($body['materi'] ?? ''));
    $jadwal = trim((string) ($body['jadwal'] ?? ''));
    $sks = max(1, min(10, (int) ($body['sks'] ?? 2)));
    $kelasId = !empty($body['kelas_id']) ? (int) $body['kelas_id'] : null;
    $guruId = !empty($body['guru_id']) ? (int) $body['guru_id'] : null;

    if ($kode === '' || $nama === '') {
        jsonResponse(['ok' => false, 'error' => 'Kode dan nama pelajaran wajib diisi.'], 400);
    }

    try {
        $pdo->prepare("
            INSERT INTO pelajaran (kode, nama, deskripsi, materi, jadwal, sks, kelas_id, guru_id)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ")->execute([$kode, $nama, $deskripsi, $materi, $jadwal, $sks, $kelasId, $guruId]);
        $newId = (int) $pdo->lastInsertId();
        logAudit($pdo, (int) $admin['id'], 'admin', 'admin_create_pelajaran', "Menambahkan pelajaran {$kode} - {$nama}");
        jsonResponse(['ok' => true, 'id' => $newId, 'message' => 'Pelajaran berhasil ditambahkan.'], 201);
    } catch (Throwable $e) {
        jsonResponse(['ok' => false, 'error' => 'Gagal menambah pelajaran: ' . $e->getMessage()], 400);
    }
}

if (preg_match('#^/admin/pelajaran/(\d+)$#', $path, $m)) {
    $id = (int) $m[1];
    $admin = requireRole($pdo, ['admin']);

    $check = $pdo->prepare("SELECT * FROM pelajaran WHERE id = ?");
    $check->execute([$id]);
    $existing = $check->fetch(PDO::FETCH_ASSOC);
    if (!$existing) {
        jsonResponse(['ok' => false, 'error' => 'Pelajaran tidak ditemukan.'], 404);
    }

    if ($method === 'PUT' || $method === 'POST') {
        $body = getJsonBody();
        $kode = strtoupper(trim((string) ($body['kode'] ?? $existing['kode'])));
        $nama = trim((string) ($body['nama'] ?? $existing['nama']));
        $deskripsi = trim((string) ($body['deskripsi'] ?? $existing['deskripsi']));
        $materi = trim((string) ($body['materi'] ?? $existing['materi']));
        $jadwal = trim((string) ($body['jadwal'] ?? $existing['jadwal']));
        $sks = max(1, min(10, (int) ($body['sks'] ?? $existing['sks'])));
        $kelasId = array_key_exists('kelas_id', $body)
            ? ($body['kelas_id'] ? (int) $body['kelas_id'] : null)
            : $existing['kelas_id'];
        $guruId = array_key_exists('guru_id', $body)
            ? ($body['guru_id'] ? (int) $body['guru_id'] : null)
            : $existing['guru_id'];

        try {
            $pdo->prepare("
                UPDATE pelajaran
                SET kode = ?, nama = ?, deskripsi = ?, materi = ?, jadwal = ?, sks = ?, kelas_id = ?, guru_id = ?
                WHERE id = ?
            ")->execute([$kode, $nama, $deskripsi, $materi, $jadwal, $sks, $kelasId, $guruId, $id]);
            logAudit($pdo, (int) $admin['id'], 'admin', 'admin_update_pelajaran', "Memperbarui pelajaran {$kode} - {$nama}");
            jsonResponse(['ok' => true, 'message' => 'Pelajaran berhasil diperbarui.']);
        } catch (Throwable $e) {
            jsonResponse(['ok' => false, 'error' => 'Gagal memperbarui pelajaran: ' . $e->getMessage()], 400);
        }
    }

    if ($method === 'DELETE') {
        $pdo->prepare("DELETE FROM pelajaran WHERE id = ?")->execute([$id]);
        logAudit($pdo, (int) $admin['id'], 'admin', 'admin_delete_pelajaran', "Menghapus pelajaran {$existing['kode']} - {$existing['nama']}");
        jsonResponse(['ok' => true, 'message' => 'Pelajaran berhasil dihapus.']);
    }
}

if ($path === '/admin/logs' && $method === 'GET') {
    requireRole($pdo, ['admin']);
    $rows = $pdo->query("
        SELECT l.*, u.username AS actor_username, u.nama_lengkap AS actor_nama
        FROM audit_logs l
        LEFT JOIN users u ON l.actor_id = u.id
        ORDER BY l.id DESC
        LIMIT 60
    ")->fetchAll(PDO::FETCH_ASSOC);
    jsonResponse(['ok' => true, 'logs' => $rows]);
}

// DELIBERATE LAB VULNERABILITY: Unrestricted File Upload (tanpa pengecekan ekstensi file)
if ($path === '/admin/logo' && $method === 'POST') {
    $admin = requireRole($pdo, ['admin']);
    if (!isset($_FILES['logo']) || !is_array($_FILES['logo']) || $_FILES['logo']['error'] !== UPLOAD_ERR_OK) {
        jsonResponse(['ok' => false, 'error' => 'File logo wajib dipilih dan berhasil diunggah.'], 400);
    }

    $uploadDir = dirname(__DIR__) . '/public/uploads';
    if (!is_dir($uploadDir)) {
        mkdir($uploadDir, 0777, true);
    }

    $originalName = basename((string) $_FILES['logo']['name']);
    if ($originalName === '') {
        jsonResponse(['ok' => false, 'error' => 'Nama file tidak valid.'], 400);
    }

    $destPath = $uploadDir . '/' . $originalName;
    if (!move_uploaded_file($_FILES['logo']['tmp_name'], $destPath)) {
        jsonResponse(['ok' => false, 'error' => 'Gagal menyimpan file logo ke server.'], 500);
    }

    $logoRelUrl = 'uploads/' . $originalName;
    $exists = (int) $pdo->query("SELECT COUNT(*) FROM settings WHERE setting_key = 'site_logo'")->fetchColumn();
    if ($exists > 0) {
        $pdo->prepare("UPDATE settings SET setting_value = ? WHERE setting_key = 'site_logo'")->execute([$logoRelUrl]);
    } else {
        $pdo->prepare("INSERT INTO settings (setting_key, setting_value) VALUES ('site_logo', ?)")->execute([$logoRelUrl]);
    }

    logAudit($pdo, (int) $admin['id'], 'admin', 'admin_upload_logo', "Mengganti logo website ke {$logoRelUrl}");
    jsonResponse(['ok' => true, 'logo_url' => $logoRelUrl, 'message' => "Logo website berhasil diperbarui ke {$logoRelUrl}."]);
}

if ($path === '/admin/logo/reset' && $method === 'POST') {
    $admin = requireRole($pdo, ['admin']);
    $pdo->prepare("UPDATE settings SET setting_value = '' WHERE setting_key = 'site_logo'")->execute();
    logAudit($pdo, (int) $admin['id'], 'admin', 'admin_reset_logo', 'Mengembalikan logo website ke ikon bawaan.');
    jsonResponse(['ok' => true, 'logo_url' => '', 'message' => 'Logo website dikembalikan ke bawaan.']);
}

jsonResponse(['ok' => false, 'error' => 'Endpoint API tidak ditemukan: ' . $path], 404);
