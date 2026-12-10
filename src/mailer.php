<?php
declare(strict_types=1);

require_once dirname(__DIR__) . '/vendor/autoload.php';
require_once dirname(__DIR__) . '/config/env.php';

use PHPMailer\PHPMailer\PHPMailer;
use PHPMailer\PHPMailer\Exception as MailerException;

/**
 * Mengirimkan email reset password siswa menggunakan PHPMailer.
 * - Jika SMTP_ENABLED=true di .env: mengirim ke server SMTP (MailHog/Mailpit/Gmail/Postfix).
 * - Selalu mencatat salinan ke tabel email_outbox untuk inspeksi lab lokal.
 */
function sendStudentResetEmail(PDO $pdo, array $student, string $token): array
{
    $appName = envValue('APP_NAME', 'SMA Nawa Prakarsa');
    $appUrl = rtrim(envValue('APP_URL', 'http://127.0.0.1:8000'), '/');
    $resetLink = $appUrl . '/reset-password.html?token=' . urlencode($token);

    $recipientEmail = $student['email'];
    $recipientName = $student['nama_lengkap'];
    $subject = "[$appName] Reset Password Akun Siswa";

    $bodyText = "Halo {$recipientName},\n\n"
        . "Kami menerima permintaan reset password untuk akun siswa Anda ({$student['username']}).\n"
        . "Gunakan tautan atau token berikut dalam 30 menit ke depan:\n\n"
        . "Tautan Reset: {$resetLink}\n"
        . "Kode Token  : {$token}\n\n"
        . "Jika Anda tidak meminta reset password, abaikan email ini.\n"
        . "Salam,\nTim Akademik {$appName}\n";

    $safeName = htmlspecialchars($recipientName, ENT_QUOTES, 'UTF-8');
    $safeUser = htmlspecialchars($student['username'], ENT_QUOTES, 'UTF-8');
    $safeLink = htmlspecialchars($resetLink, ENT_QUOTES, 'UTF-8');
    $safeToken = htmlspecialchars($token, ENT_QUOTES, 'UTF-8');

    $bodyHtml = "<!doctype html><html lang='id'><body style='font-family:sans-serif;color:#1f3038;background:#f7f9fa;padding:24px;'>"
        . "<div style='max-width:560px;margin:0 auto;background:#ffffff;border:1px solid #d7e0e4;border-radius:12px;padding:28px;'>"
        . "<p style='margin:0 0 8px;font-size:13px;color:#5d6b72;'>Portal Akademik {$appName}</p>"
        . "<h2 style='margin:0 0 16px;font-size:22px;color:#1f3038;'>Reset Password Siswa</h2>"
        . "<p style='line-height:1.6;'>Halo <strong>{$safeName}</strong> (username: <code>{$safeUser}</code>),</p>"
        . "<p style='line-height:1.6;'>Klik tombol di bawah ini untuk mengatur password baru akun siswa Anda. Tautan berlaku selama 30 menit.</p>"
        . "<p style='margin:24px 0;'><a href='{$safeLink}' style='display:inline-block;background:#0d7480;color:#ffffff;text-decoration:none;padding:12px 20px;border-radius:8px;font-weight:600;'>Atur Password Baru</a></p>"
        . "<p style='font-size:14px;color:#5d6b72;'>Atau salin token reset ini:<br><code style='display:inline-block;margin-top:6px;padding:8px 12px;background:#ecf0f2;border-radius:6px;font-size:14px;color:#1f3038;'>{$safeToken}</code></p>"
        . "<hr style='border:0;border-top:1px solid #ecf0f2;margin:24px 0;'>"
        . "<p style='font-size:12px;color:#5d6b72;'>Jika Anda tidak meminta reset password, abaikan pesan ini.</p>"
        . "</div></body></html>";

    $smtpEnabled = strtolower(envValue('SMTP_ENABLED', 'false')) === 'true';
    $transportMode = $smtpEnabled ? 'smtp' : 'lab_outbox';
    $status = 'sent_to_outbox';
    $errorMsg = null;

    if ($smtpEnabled) {
        $mail = new PHPMailer(true);
        try {
            $mail->isSMTP();
            $mail->Host = envValue('SMTP_HOST', '127.0.0.1');
            $mail->Port = (int) envValue('SMTP_PORT', '1025');
            $smtpUser = envValue('SMTP_USER', '');
            $smtpPass = envValue('SMTP_PASS', '');
            if ($smtpUser !== '') {
                $mail->SMTPAuth = true;
                $mail->Username = $smtpUser;
                $mail->Password = $smtpPass;
            } else {
                $mail->SMTPAuth = false;
            }

            $secure = strtolower(envValue('SMTP_SECURE', 'none'));
            if ($secure === 'tls' || $secure === 'starttls') {
                $mail->SMTPSecure = PHPMailer::ENCRYPTION_STARTTLS;
            } elseif ($secure === 'ssl' || $secure === 'smtps') {
                $mail->SMTPSecure = PHPMailer::ENCRYPTION_SMTPS;
            } else {
                $mail->SMTPAutoTLS = false;
                $mail->SMTPSecure = '';
            }

            $mail->CharSet = 'UTF-8';
            $mail->setFrom(
                envValue('SMTP_FROM_EMAIL', 'noreply@nawaprakarsa.sch.id'),
                envValue('SMTP_FROM_NAME', "Portal Akademik {$appName}")
            );
            $mail->addAddress($recipientEmail, $recipientName);
            $mail->isHTML(true);
            $mail->Subject = $subject;
            $mail->Body = $bodyHtml;
            $mail->AltBody = $bodyText;
            $mail->send();
            $status = 'sent_via_smtp';
        } catch (MailerException $e) {
            $status = 'smtp_failed_saved_to_outbox';
            $errorMsg = $e->getMessage();
        }
    }

    $stmt = $pdo->prepare("
        INSERT INTO email_outbox (recipient_email, subject, body_text, body_html, reset_token, transport_mode, status)
        VALUES (?, ?, ?, ?, ?, ?, ?)
    ");
    $stmt->execute([
        $recipientEmail,
        $subject,
        $bodyText,
        $bodyHtml,
        $token,
        $transportMode,
        $status,
    ]);

    return [
        'outbox_id' => (int) $pdo->lastInsertId(),
        'transport_mode' => $transportMode,
        'status' => $status,
        'smtp_error' => $errorMsg,
        'reset_link' => $resetLink,
    ];
}
