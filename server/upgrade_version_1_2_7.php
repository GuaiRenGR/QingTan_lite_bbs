<?php

if (PHP_SAPI !== 'cli') {
    http_response_code(404);
    exit;
}

define('FX_ROOT', __DIR__);
require_once FX_ROOT . '/core/helpers.php';
require_once FX_ROOT . '/core/Database.php';

try {
    $groups = Database::table('chat_groups');
    $members = Database::table('chat_group_members');
    $requests = Database::table('chat_group_requests');
    $versions = Database::table('app_versions');
    foreach ([
        [$groups, 'announcement', 'TEXT NULL'],
        [$groups, 'join_mode', "VARCHAR(16) NOT NULL DEFAULT 'open'"],
        [$groups, 'mute_all', 'TINYINT NOT NULL DEFAULT 0'],
        [$members, 'muted_until', 'DATETIME NULL'],
    ] as [$table, $column, $definition]) {
        if (!Database::fetch("SHOW COLUMNS FROM {$table} WHERE Field = ?", [$column])) {
            Database::execute("ALTER TABLE {$table} ADD COLUMN `{$column}` {$definition}");
        }
    }
    Database::execute("CREATE TABLE IF NOT EXISTS {$requests} (
        `group_id` BIGINT UNSIGNED NOT NULL,
        `user_id` BIGINT UNSIGNED NOT NULL,
        `created_at` DATETIME NOT NULL,
        PRIMARY KEY (`group_id`, `user_id`)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
    if (!Database::fetch("SELECT id FROM {$versions} WHERE version = ? AND build_number = ?", ['1.2.7', 33])) {
        Database::execute("INSERT INTO {$versions} (platform, version, build_number, title, content, created_at)
            VALUES ('all', '1.2.7', 33, '版本 1.2.7', ?, ?)", [
            '文件管理支持多选移动、删除；群聊加入进群审核、全员禁言、群主转让和成员筛选。', now(),
        ]);
    }
    echo "轻坛 1.2.7 升级完成。\n";
} catch (Throwable $error) {
    fwrite(STDERR, "升级失败，请检查数据库连接以及群聊基础表是否已安装：" . $error->getMessage() . "\n");
    exit(1);
}
