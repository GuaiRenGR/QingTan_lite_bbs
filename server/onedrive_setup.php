<?php

ini_set('display_errors', '0');
if (!defined('FX_ROOT')) {
    define('FX_ROOT', __DIR__);
}
require_once FX_ROOT . '/core/helpers.php';
require_once FX_ROOT . '/core/OneDriveService.php';

header('Content-Type: text/html; charset=utf-8');
header('Cache-Control: no-store');
header('Referrer-Policy: no-referrer');
header("Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; form-action 'self' https://login.microsoftonline.com; frame-ancestors 'none'; base-uri 'none'");

function saveOneDriveConnection(array $settings)
{
    $directory = FX_ROOT . '/config';
    $file = $directory . '/onedrive.connection.php';
    $lock = @fopen($directory . '/.od-setup.lock', 'c');
    if (!$lock) {
        throw new RuntimeException('无法保存授权，请检查 PHP 是否可以写入 config 目录。');
    }

    $temp = false;
    try {
        if (!flock($lock, LOCK_EX)) {
            throw new RuntimeException('无法锁定 OneDrive 配置，请重试。');
        }
        clearstatcache(true, $file);
        if (is_file($file)) {
            return;
        }

        $temp = @tempnam($directory, '.od');
        $contents = "<?php\n\nif (!defined('FX_ROOT')) {\n    http_response_code(403);\n    exit;\n}\n\nreturn "
            . var_export($settings, true) . ";\n";
        if (!$temp || realpath(dirname($temp)) !== realpath($directory)
            || @file_put_contents($temp, $contents) !== strlen($contents) || !@rename($temp, $file)) {
            throw new RuntimeException('无法保存授权，请检查 PHP 是否可以写入 config 目录。');
        }
        $temp = false;
    } finally {
        if ($temp) {
            @unlink($temp);
        }
        fclose($lock);
    }
}

function oneDriveSetupInput(array $source, $key)
{
    return isset($source[$key]) && is_string($source[$key]) ? trim($source[$key]) : '';
}

$config = require FX_ROOT . '/config/onedrive.php';
$connected = $config['connected_via_setup'];
$setupKey = $config['setup_key'];
$scriptPath = $_SERVER['SCRIPT_NAME'] ?? '/onedrive_setup.php';
if (!is_string($scriptPath) || $scriptPath === '' || $scriptPath[0] !== '/'
    || preg_match('/[\x00-\x20\x7f]/', $scriptPath) || strpbrk($scriptPath, '?#') !== false) {
    $scriptPath = '/onedrive_setup.php';
}
$pagePath = $scriptPath;
if (basename($scriptPath) === 'index.php' && in_array($_GET['route'] ?? '', ['onedrive/setup', 'storage/connect', 'storage-connect', 'connect'], true)) {
    $pagePath .= '?route=' . rawurlencode($_GET['route']);
}
$origin = request_origin();
$redirectUri = $origin . $pagePath;
$clientId = $config['client_id'];
$tenant = $config['tenant'];
$error = '';
$showForm = false;

if (!$connected && strlen($setupKey) < 32) {
    http_response_code(404);
    $error = '在线接入尚未启用。可在本地运行 onedrive_setup.cmd 并将生成的配置放入服务端 config/ 目录，或在服务器设置至少 32 个字符的随机接入密钥 ONEDRIVE_SETUP_KEY。';
} elseif (!$connected) {
    if (!filter_var($redirectUri, FILTER_VALIDATE_URL) || parse_url($redirectUri, PHP_URL_SCHEME) !== 'https'
        || parse_url($redirectUri, PHP_URL_USER) !== null || strpbrk($origin, '?#') !== false
        || preg_match('/[\x00-\x20\x7f]/', $redirectUri)) {
        http_response_code(400);
        $error = '请通过站点的 HTTPS 地址打开此页面。';
    } elseif (!extension_loaded('curl')) {
        http_response_code(503);
        $error = '请在服务器上启用 PHP cURL 扩展。';
    } elseif (!session_start([
        'name' => 'QingTanOneDriveSetup',
        'use_strict_mode' => true,
        'use_only_cookies' => true,
        'cookie_secure' => true,
        'cookie_httponly' => true,
        'cookie_samesite' => 'Lax',
    ])) {
        http_response_code(503);
        $error = '无法启动会话，请检查 PHP 会话配置。';
    } else {
        $showForm = true;
        $error = $_SESSION['error'] ?? '';
        unset($_SESSION['error']);
        $csrf = $_SESSION['csrf'] ?? bin2hex(random_bytes(32));
        $_SESSION['csrf'] = $csrf;
        $isCallback = isset($_GET['state']) || isset($_GET['code']) || isset($_GET['error']);

        try {
            if ($isCallback) {
                $flow = $_SESSION['flow'] ?? null;
                if (!$flow || !hash_equals($flow['state'], oneDriveSetupInput($_GET, 'state'))) {
                    throw new RuntimeException('授权回调校验失败，请从接入页面重新发起授权。');
                }
                unset($_SESSION['flow']);
                if ($flow['expires_at'] <= time() || !hash_equals($flow['setup_key_hash'], hash('sha256', $setupKey))) {
                    throw new RuntimeException('授权请求已失效，请重新发起授权。');
                }
                $code = oneDriveSetupInput($_GET, 'code');
                if ($code === '' || isset($_GET['error'])) {
                    throw new RuntimeException('Microsoft 授权未完成，请重新发起授权并同意所需权限。');
                }
                $settings = $flow['settings'];
                $settings['refresh_token'] = (new OneDriveService())->completeAuthorization(
                    $settings, $flow['redirect_uri'], $code, $flow['verifier']
                );
                saveOneDriveConnection($settings);
                $_SESSION = [];
                session_destroy();
            } elseif (($_SERVER['REQUEST_METHOD'] ?? 'GET') === 'POST') {
                if (!hash_equals($csrf, oneDriveSetupInput($_POST, 'csrf'))
                    || !hash_equals($setupKey, oneDriveSetupInput($_POST, 'setup_key'))) {
                    http_response_code(403);
                    throw new RuntimeException('接入密钥错误或页面已过期，请刷新后重试。');
                }

                $clientId = oneDriveSetupInput($_POST, 'client_id');
                $tenant = oneDriveSetupInput($_POST, 'tenant') ?: 'common';
                $secret = oneDriveSetupInput($_POST, 'client_secret');
                if ($secret === '' && strcasecmp($clientId, $config['client_id']) === 0) {
                    $secret = $config['client_secret'];
                }
                if (!preg_match('/^[a-f\d]{8}(?:-[a-f\d]{4}){3}-[a-f\d]{12}$/iD', $clientId)
                    || !preg_match('/^[a-z\d][a-z\d.-]{0,252}$/iD', $tenant) || $secret === '') {
                    throw new RuntimeException('请填写有效的应用程序 ID、客户端密钥值和租户。');
                }

                $scope = $config['scope'];
                if (!in_array('offline_access', preg_split('/\s+/', strtolower(trim($scope))), true)) {
                    $scope = 'offline_access ' . $scope;
                }
                $settings = ['client_id' => $clientId, 'client_secret' => $secret, 'tenant' => $tenant, 'scope' => $scope];
                session_regenerate_id(true);
                $state = bin2hex(random_bytes(32));
                $verifier = bin2hex(random_bytes(32));
                $_SESSION['flow'] = [
                    'state' => $state,
                    'verifier' => $verifier,
                    'redirect_uri' => $redirectUri,
                    'expires_at' => time() + 600,
                    'setup_key_hash' => hash('sha256', $setupKey),
                    'settings' => $settings,
                ];
                $url = (new OneDriveService())->authorizeUrl($settings, $redirectUri, $state, $verifier);
                session_write_close();
                header('Location: ' . $url, true, 303);
                exit;
            }
        } catch (RuntimeException $e) {
            $error = $e->getMessage();
        } catch (Throwable $e) {
            log_error('OneDrive 在线接入：' . $e->getMessage());
            $error = '接入失败，请检查服务器与 Microsoft 的连接并查看 PHP 日志。';
        }

        if ($isCallback) {
            if ($error !== '' && session_status() === PHP_SESSION_ACTIVE) {
                $_SESSION['error'] = $error;
            }
            header('Location: ' . $pagePath, true, 303);
            exit;
        }
    }
}
?>
<!doctype html>
<html lang="zh-CN">
<head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <title>OneDrive 接入 · 轻坛</title>
    <style>
        * { box-sizing: border-box; }
        body { margin: 0; background: #f3f6fb; color: #17243a; font: 16px/1.6 system-ui, sans-serif; }
        main { max-width: 600px; margin: clamp(18px, 7vh, 72px) auto; padding: 0 16px; }
        article { padding: clamp(20px, 5vw, 36px); background: #fff; border: 1px solid #dce5ef; border-radius: 16px; }
        h1 { margin: 0 0 12px; font-size: 1.75rem; line-height: 1.2; }
        p { margin: 0 0 16px; }
        p:last-child { margin-bottom: 0; }
        code { overflow-wrap: anywhere; }
        .callback { padding: 12px 14px; background: #edf4ff; border-radius: 8px; }
        label { display: block; margin-top: 14px; font-weight: 600; }
        input { display: block; width: 100%; margin-top: 4px; padding: 9px 10px; color: inherit; font: inherit; border: 1px solid #9bacc2; border-radius: 6px; }
        small { display: block; margin-top: 4px; color: #4c5e77; }
        button { margin-top: 20px; padding: 10px 16px; background: #0759ae; color: #fff; font: inherit; font-weight: 600; border: 0; border-radius: 6px; cursor: pointer; }
        :focus-visible { outline: 3px solid #0759ae; outline-offset: 3px; }
        .error { padding: 12px 14px; background: #fff0ef; color: #842b25; border-radius: 8px; }
    </style>
</head>
<body>
<main>
    <article>
        <h1>OneDrive 接入</h1>
        <?php if ($connected): ?>
            <p>已读取 OneDrive 授权文件，配置入口已关闭。请在论坛上传一张图片，确认服务器能访问 OneDrive。</p>
        <?php else: ?>
            <?php if ($error !== ''): ?>
                <p class="error" role="alert"><?= safe_text($error) ?></p>
            <?php endif; ?>
            <?php if ($showForm): ?>
                <p>在 Microsoft Entra 的应用注册中添加 Web 重定向 URI，然后填写应用信息并使用 OneDrive 存储账号授权。</p>
                <p class="callback"><code><?= safe_text($redirectUri) ?></code></p>
                <form method="post" action="<?= safe_text($pagePath) ?>">
                    <input type="hidden" name="csrf" value="<?= safe_text($csrf) ?>">
                    <label>接入密钥<input type="password" name="setup_key" autocomplete="off" required></label>
                    <label>应用程序（客户端）ID<input name="client_id" value="<?= safe_text($clientId) ?>" autocomplete="off" required></label>
                    <label>客户端密钥值<input type="password" name="client_secret" autocomplete="off"></label>
                    <small>填写 Microsoft Entra 中显示的密钥值。使用服务器中已配置的同一应用时可以留空。</small>
                    <label>租户<input name="tenant" value="<?= safe_text($tenant) ?>" autocomplete="off"></label>
                    <small>个人账号通常使用 common，单租户应用填写目录（租户）ID。</small>
                    <button type="submit">前往 Microsoft 授权</button>
                </form>
            <?php endif; ?>
        <?php endif; ?>
    </article>
</main>
</body>
</html>
