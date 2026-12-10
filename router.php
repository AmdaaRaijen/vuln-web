<?php
declare(strict_types=1);

/**
 * Router untuk PHP built-in development server dengan otorisasi peran server-side:
 * php -d extension=pdo_sqlite -d extension=sqlite3 -S 127.0.0.1:8000 -t public router.php
 */
$uriPath = parse_url($_SERVER['REQUEST_URI'] ?? '/', PHP_URL_PATH) ?: '/';
$publicDir = __DIR__ . '/public';

if (str_starts_with($uriPath, '/api/') || $uriPath === '/api') {
    require __DIR__ . '/src/api.php';
    return true;
}

// Halaman yang memerlukan otorisasi peran ketat
$roleProtected = [
    '/siswa' => ['role' => 'siswa', 'file' => '/siswa.html'],
    '/siswa.html' => ['role' => 'siswa', 'file' => '/siswa.html'],
    '/guru' => ['role' => 'guru', 'file' => '/guru.html'],
    '/guru.html' => ['role' => 'guru', 'file' => '/guru.html'],
    '/admin' => ['role' => 'admin', 'file' => '/admin.html'],
    '/admin.html' => ['role' => 'admin', 'file' => '/admin.html'],
];

if ($uriPath === '/dashboard' || $uriPath === '/dashboard.html') {
    require_once __DIR__ . '/src/auth.php';
    $user = currentUser(getDb());
    if (!$user) {
        header('Location: /login');
        exit;
    }
    header('Location: /' . $user['role']);
    exit;
}

if (isset($roleProtected[$uriPath])) {
    require_once __DIR__ . '/src/auth.php';
    $user = currentUser(getDb());
    if (!$user) {
        header('Location: /login');
        exit;
    }
    $requiredRole = $roleProtected[$uriPath]['role'];
    if ($user['role'] !== $requiredRole) {
        http_response_code(403);
        header('Content-Type: text/html; charset=utf-8');
        $forbidden = $publicDir . '/403.html';
        if (is_file($forbidden)) {
            $html = file_get_contents($forbidden);
            $html = str_replace('{{CURRENT_ROLE}}', htmlspecialchars($user['role'], ENT_QUOTES, 'UTF-8'), (string) $html);
            $html = str_replace('{{REQUIRED_ROLE}}', htmlspecialchars($requiredRole, ENT_QUOTES, 'UTF-8'), $html);
            $html = str_replace('{{HOME_URL}}', '/' . htmlspecialchars($user['role'], ENT_QUOTES, 'UTF-8'), $html);
            echo $html;
        } else {
            echo "<h1>403 - Akses Ditolak</h1><p>Halaman ini khusus untuk peran {$requiredRole}.</p>";
        }
        return true;
    }
    $target = $publicDir . $roleProtected[$uriPath]['file'];
    if (is_file($target)) {
        header('Content-Type: text/html; charset=utf-8');
        readfile($target);
        return true;
    }
}

$cleanRoutes = [
    '/' => '/index.html',
    '/index.html' => '/index.html',
    '/login' => '/login.html',
    '/reset-password' => '/reset-password.html',
    '/lab-mailbox' => '/lab-mailbox.html',
    '/privacy' => '/privacy.html',
    '/terms' => '/terms.html',
    '/credits' => '/credits.html',
];

if (isset($cleanRoutes[$uriPath])) {
    $target = $publicDir . $cleanRoutes[$uriPath];
    if (is_file($target)) {
        header('Content-Type: text/html; charset=utf-8');
        if ($cleanRoutes[$uriPath] === '/index.html') {
            $html = file_get_contents($target);
            echo str_replace('</head>', "<script>window.__PHP_API__=true;</script>\n</head>", (string) $html);
        } else {
            readfile($target);
        }
        return true;
    }
}

$filePath = realpath($publicDir . $uriPath);
if (PHP_SAPI === 'cli-server' && $filePath && str_starts_with($filePath, realpath($publicDir)) && is_file($filePath)) {
    return false;
}

http_response_code(404);
header('Content-Type: text/html; charset=utf-8');
echo "<h1>404 - Halaman tidak ditemukan</h1><p><a href='/'>Kembali ke beranda SMA Nawa Prakarsa</a></p>";
return true;
