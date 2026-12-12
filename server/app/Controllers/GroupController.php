<?php

namespace App\Controllers;

class GroupController
{
    private static function user()
    {
        return \Auth::requireLogin();
    }

    private static function tables()
    {
        return [
            'groups' => \Database::table('chat_groups'),
            'members' => \Database::table('chat_group_members'),
            'requests' => \Database::table('chat_group_requests'),
            'conversations' => \Database::table('conversations'),
            'messages' => \Database::table('messages'),
            'users' => \Database::table('users'),
        ];
    }

    public static function list()
    {
        $user = self::user();
        $t = self::tables();
        \Database::execute("DELETE FROM {$t['messages']} WHERE conversation_id IN (SELECT id FROM {$t['conversations']} WHERE group_id IS NOT NULL) AND created_at < ?", [date('Y-m-d H:i:s', time() - 30 * 86400)]);
        $rows = \Database::fetchAll(
            "SELECT g.id, g.group_no, g.name, g.owner_id, g.created_at,
                    c.id AS conversation_id, c.last_message_at, c.last_message_preview,
                    (SELECT COUNT(*) FROM {$t['members']} gm2 WHERE gm2.group_id = g.id) AS member_count,
                    (SELECT COUNT(*) FROM {$t['messages']} m WHERE m.conversation_id = c.id AND m.sender_id != ? AND m.is_read = 0) AS unread_count
             FROM {$t['groups']} g
             INNER JOIN {$t['members']} gm ON gm.group_id = g.id AND gm.user_id = ?
             INNER JOIN {$t['conversations']} c ON c.group_id = g.id
             ORDER BY c.last_message_at DESC, g.id DESC",
            [(int)$user['id'], (int)$user['id']]
        );
        foreach ($rows as &$row) {
            $row['id'] = (int)$row['id'];
            $row['conversation_id'] = (int)$row['conversation_id'];
            $row['member_count'] = (int)$row['member_count'];
            $row['unread_count'] = (int)$row['unread_count'];
            $row['is_group'] = true;
        }
        \Response::success(['list' => $rows]);
    }

    public static function create()
    {
        $user = self::user();
        $name = trim(\Request::str('name'));
        if ($name === '' || mb_strlen($name) > 80) {
            \Response::json(422, '群名称不能为空且不能超过 80 个字符');
        }
        $t = self::tables();
        for ($attempt = 0; $attempt < 12; $attempt++) {
            $number = str_pad((string)random_int(10000000, 99999999), 8, '0', STR_PAD_LEFT);
            if (\Database::fetch("SELECT id FROM {$t['groups']} WHERE group_no = ? LIMIT 1", [$number])) continue;
            \Database::begin();
            try {
                \Database::execute("INSERT INTO {$t['groups']} (group_no, name, owner_id, created_at) VALUES (?, ?, ?, ?)", [$number, $name, (int)$user['id'], now()]);
                $groupId = (int)\Database::lastInsertId();
                \Database::execute("INSERT INTO {$t['conversations']} (user_a_id, user_b_id, group_id, last_message_at, last_message_preview, created_at) VALUES (0, 0, ?, NULL, NULL, ?)", [$groupId, now()]);
                $conversationId = (int)\Database::lastInsertId();
                \Database::execute("INSERT INTO {$t['members']} (group_id, user_id, role, joined_at) VALUES (?, ?, 'owner', ?)", [$groupId, (int)$user['id'], now()]);
                \Database::commit();
                \Response::success(['id' => $groupId, 'group_no' => $number, 'name' => $name, 'conversation_id' => $conversationId], '群聊创建成功');
            } catch (\Throwable $e) {
                \Database::rollback();
                throw $e;
            }
        }
        \Response::json(500, '群号生成失败，请重试', null, 500);
    }

    public static function join()
    {
        $user = self::user();
        $number = trim(\Request::str('group_no'));
        if (!preg_match('/^\d{8}$/', $number)) \Response::json(422, '群聊编号必须是 8 位数字');
        $t = self::tables();
        \Database::begin();
        $group = \Database::fetch("SELECT g.*, c.id AS conversation_id FROM {$t['groups']} g INNER JOIN {$t['conversations']} c ON c.group_id = g.id WHERE g.group_no = ? LIMIT 1 FOR UPDATE", [$number]);
        if (!$group) self::reject(404, '群聊不存在');
        $pair = [(int)$group['id'], (int)$user['id']];
        if (!\Database::fetch("SELECT id FROM {$t['members']} WHERE group_id = ? AND user_id = ?", $pair)) {
            if ($group['join_mode'] === 'closed') self::reject(403, '该群已暂停加入');
            if ($group['join_mode'] === 'approval') {
                \Database::execute("INSERT IGNORE INTO {$t['requests']} (group_id, user_id, created_at) VALUES (?, ?, ?)", array_merge($pair, [now()]));
                \Database::commit();
                \Response::success(['pending' => true], '已提交申请，请等待群管理员审核');
            }
            \Database::execute("INSERT INTO {$t['members']} (group_id, user_id, role, joined_at) VALUES (?, ?, 'member', ?)", array_merge($pair, [now()]));
            \Database::execute("DELETE FROM {$t['requests']} WHERE group_id = ? AND user_id = ?", $pair);
        }
        \Database::commit();
        \Response::success(['id' => (int)$group['id'], 'group_no' => $group['group_no'], 'name' => $group['name'], 'conversation_id' => (int)$group['conversation_id']], '已加入群聊');
    }

    public static function info()
    {
        $user = self::user();
        $groupId = \Request::int('group_id');
        $t = self::tables();
        $group = \Database::fetch("SELECT * FROM {$t['groups']} WHERE id = ? LIMIT 1", [$groupId]);
        if (!$group) \Response::json(404, '群聊不存在', null, 404);
        $member = \Database::fetch("SELECT role FROM {$t['members']} WHERE group_id = ? AND user_id = ? LIMIT 1", [$groupId, (int)$user['id']]);
        if (!$member) \Response::json(403, '你不是群成员', null, 403);
        $group['id'] = (int)$group['id'];
        $group['owner_id'] = (int)$group['owner_id'];
        $group['member_count'] = (int)(\Database::fetch("SELECT COUNT(*) AS cnt FROM {$t['members']} WHERE group_id = ?", [$groupId])['cnt'] ?? 0);
        $group['role'] = $member['role'];
        $group['is_owner'] = (int)$group['owner_id'] === (int)$user['id'];
        $group['mute_all'] = (bool)$group['mute_all'];
        if (in_array($member['role'], ['owner', 'admin'], true)) {
            $group['requests'] = \Database::fetchAll(
                "SELECT r.user_id, u.nickname, u.username, r.created_at FROM {$t['requests']} r
                 INNER JOIN {$t['users']} u ON u.id = r.user_id WHERE r.group_id = ? ORDER BY r.created_at",
                [$groupId]
            );
        }
        \Response::success($group);
    }

    public static function members()
    {
        $user = self::user();
        $groupId = \Request::int('group_id');
        $t = self::tables();
        $member = \Database::fetch("SELECT role FROM {$t['members']} WHERE group_id = ? AND user_id = ? LIMIT 1", [$groupId, (int)$user['id']]);
        if (!$member) \Response::json(403, '你不是群成员', null, 403);
        $rows = \Database::fetchAll(
            "SELECT gm.user_id, gm.role, gm.muted_until, gm.joined_at, u.nickname, u.username, u.avatar
             FROM {$t['members']} gm INNER JOIN {$t['users']} u ON u.id = gm.user_id
             WHERE gm.group_id = ? ORDER BY FIELD(gm.role, 'owner', 'admin', 'member'), gm.joined_at ASC",
            [$groupId]
        );
        foreach ($rows as &$row) {
            $row['user_id'] = (int)$row['user_id'];
            if (empty($row['muted_until']) || strtotime($row['muted_until']) <= time()) {
                $row['muted_until'] = null;
            }
        }
        \Response::success(['list' => $rows]);
    }

    private static function reject($code, $message)
    {
        \Database::rollback();
        \Response::json($code, $message);
    }

    private static function lockGroup($groupId, $userId, $roles = ['owner', 'admin'])
    {
        $t = self::tables();
        \Database::begin();
        $group = \Database::fetch("SELECT * FROM {$t['groups']} WHERE id = ? FOR UPDATE", [$groupId]);
        $operator = \Database::fetch("SELECT role FROM {$t['members']} WHERE group_id = ? AND user_id = ? FOR UPDATE", [$groupId, $userId]);
        if (!$group || !$operator || !in_array($operator['role'], $roles, true)) {
            self::reject(403, '没有操作权限');
        }
        $group['role'] = $operator['role'];
        return $group;
    }

    public static function review()
    {
        $user = self::user();
        $groupId = \Request::int('group_id');
        $targetId = \Request::int('user_id');
        $decision = \Request::str('decision');
        if (!in_array($decision, ['approve', 'reject'], true)) \Response::json(422, '请选择同意或拒绝');
        $t = self::tables();
        $group = self::lockGroup($groupId, $user['id']);
        $pair = [$groupId, $targetId];
        if (!\Database::fetch("SELECT user_id FROM {$t['requests']} WHERE group_id = ? AND user_id = ? FOR UPDATE", $pair)) {
            self::reject(409, '申请已处理，请刷新');
        }
        if ($decision === 'approve') {
            if ($group['join_mode'] === 'closed') self::reject(403, '请先恢复入群');
            if (!\Database::fetch("SELECT id FROM {$t['users']} WHERE id = ? AND status = 1", [$targetId])) {
                self::reject(422, '用户已不可用');
            }
            \Database::execute("INSERT INTO {$t['members']} (group_id, user_id, role, joined_at) VALUES (?, ?, 'member', ?)", [$groupId, $targetId, now()]);
        }
        \Database::execute("DELETE FROM {$t['requests']} WHERE group_id = ? AND user_id = ?", $pair);
        \Database::commit();
        \Response::success(null, $decision === 'approve' ? '已同意入群' : '已拒绝申请');
    }

    public static function transfer()
    {
        $user = self::user();
        $groupId = \Request::int('group_id');
        $targetId = \Request::int('user_id');
        $t = self::tables();
        $group = self::lockGroup($groupId, $user['id'], ['owner']);
        if ((int)$group['owner_id'] !== (int)$user['id'] || $targetId === (int)$user['id']) {
            self::reject(403, '只能由群主转让给其他成员');
        }
        $target = \Database::fetch("SELECT gm.role FROM {$t['members']} gm INNER JOIN {$t['users']} u ON u.id = gm.user_id
            WHERE gm.group_id = ? AND gm.user_id = ? AND u.status = 1 FOR UPDATE", [$groupId, $targetId]);
        if (!$target) self::reject(422, '请选择有效群成员');
        \Database::execute("UPDATE {$t['members']} SET role = 'member' WHERE group_id = ? AND user_id = ?", [$groupId, $user['id']]);
        \Database::execute("UPDATE {$t['members']} SET role = 'owner', muted_until = NULL WHERE group_id = ? AND user_id = ?", [$groupId, $targetId]);
        \Database::execute("UPDATE {$t['groups']} SET owner_id = ? WHERE id = ?", [$targetId, $groupId]);
        \Database::commit();
        \Response::success(null, '已转让群主');
    }

    public static function update()
    {
        $user = self::user();
        $groupId = \Request::int('group_id');
        $t = self::tables();
        $fields = [];
        $params = [];
        if (\Request::input('join_mode') !== null) {
            $mode = \Request::str('join_mode');
            if (!in_array($mode, ['open', 'approval', 'closed'], true)) \Response::json(422, '入群方式无效');
            $fields[] = 'join_mode = ?';
            $params[] = $mode;
        }
        if (\Request::input('mute_all') !== null) {
            $mute = \Request::input('mute_all');
            if (!in_array($mute, [0, 1, '0', '1', false, true], true)) \Response::json(422, '禁言设置无效');
            $fields[] = 'mute_all = ?';
            $params[] = (int)$mute;
        }
        if (\Request::input('name') !== null) {
            $name = trim(\Request::str('name'));
            if ($name === '' || mb_strlen($name) > 80) \Response::json(422, '群名称长度无效');
            $fields[] = 'name = ?'; $params[] = $name;
        }
        if (\Request::input('announcement') !== null) {
            $announcement = trim(\Request::str('announcement'));
            if (mb_strlen($announcement) > 2000) \Response::json(422, '群公告不能超过 2000 字');
            $fields[] = 'announcement = ?'; $params[] = $announcement;
        }
        if (!$fields) \Response::json(422, '没有需要更新的内容');
        self::lockGroup($groupId, $user['id']);
        $params[] = $groupId;
        \Database::execute("UPDATE {$t['groups']} SET " . implode(', ', $fields) . " WHERE id = ?", $params);
        \Database::commit();
        \Response::success(null, '群资料已更新');
    }

    public static function leave()
    {
        $user = self::user(); $groupId = \Request::int('group_id'); $t = self::tables();
        $member = self::lockGroup($groupId, $user['id'], ['owner', 'admin', 'member']);
        if ($member['role'] === 'owner') self::reject(422, '群主不能直接退出，请先转让群主或解散群聊');
        \Database::execute("DELETE FROM {$t['members']} WHERE group_id = ? AND user_id = ?", [$groupId, (int)$user['id']]);
        \Database::commit();
        \Response::success(null, '已退出群聊');
    }

    public static function dismiss()
    {
        $user = self::user(); $groupId = \Request::int('group_id'); $t = self::tables();
        $group = self::lockGroup($groupId, $user['id'], ['owner']);
        if ((int)$group['owner_id'] !== (int)$user['id']) self::reject(403, '只有群主可以解散群聊');
        try {
            $conversation = \Database::fetch("SELECT id FROM {$t['conversations']} WHERE group_id = ? LIMIT 1", [$groupId]);
            if ($conversation) \Database::execute("DELETE FROM {$t['messages']} WHERE conversation_id = ?", [(int)$conversation['id']]);
            \Database::execute("DELETE FROM {$t['requests']} WHERE group_id = ?", [$groupId]);
            \Database::execute("DELETE FROM {$t['members']} WHERE group_id = ?", [$groupId]);
            \Database::execute("DELETE FROM {$t['conversations']} WHERE group_id = ?", [$groupId]);
            \Database::execute("DELETE FROM {$t['groups']} WHERE id = ?", [$groupId]);
            \Database::commit();
        } catch (\Throwable $e) { \Database::rollback(); throw $e; }
        \Response::success(null, '群聊已解散');
    }

    private static function lockTarget($groupId, $userId, $targetId, $ownerOnly = false)
    {
        $operator = self::lockGroup($groupId, $userId, $ownerOnly ? ['owner'] : ['owner', 'admin']);
        $members = \Database::table('chat_group_members');
        $target = \Database::fetch("SELECT role FROM {$members} WHERE group_id = ? AND user_id = ? FOR UPDATE", [$groupId, $targetId]);
        if (!$target || $target['role'] === 'owner' || ($target['role'] === 'admin' && $operator['role'] !== 'owner')) {
            self::reject(403, '不能操作该成员');
        }
    }

    public static function removeMember()
    {
        $user = self::user(); $groupId = \Request::int('group_id'); $targetId = \Request::int('user_id'); $t = self::tables();
        self::lockTarget($groupId, $user['id'], $targetId);
        \Database::execute("DELETE FROM {$t['members']} WHERE group_id = ? AND user_id = ?", [$groupId, $targetId]);
        \Database::commit();
        \Response::success(null, '成员已移出群聊');
    }

    public static function muteMember()
    {
        $user = self::user(); $groupId = \Request::int('group_id'); $targetId = \Request::int('user_id'); $minutes = max(0, min(10080, \Request::int('minutes'))); $t = self::tables();
        self::lockTarget($groupId, $user['id'], $targetId);
        $until = $minutes > 0 ? date('Y-m-d H:i:s', time() + $minutes * 60) : null;
        \Database::execute("UPDATE {$t['members']} SET muted_until = ? WHERE group_id = ? AND user_id = ?", [$until, $groupId, $targetId]);
        \Database::commit();
        \Response::success(['muted_until' => $until], $until ? '已禁言' : '已解除禁言');
    }

    public static function setRole()
    {
        $user = self::user(); $groupId = \Request::int('group_id'); $targetId = \Request::int('user_id'); $role = \Request::str('role', 'member'); $t = self::tables();
        if (!in_array($role, ['admin', 'member'], true)) \Response::json(422, '成员角色无效');
        self::lockTarget($groupId, $user['id'], $targetId, true);
        \Database::execute("UPDATE {$t['members']} SET role = ? WHERE group_id = ? AND user_id = ?", [$role, $groupId, $targetId]);
        \Database::commit();
        \Response::success(null, $role === 'admin' ? '已设为管理员' : '已取消管理员');
    }

    private static function member($userId, $conversationId)
    {
        $t = self::tables();
        $conversation = \Database::fetch("SELECT * FROM {$t['conversations']} WHERE id = ? AND group_id IS NOT NULL LIMIT 1", [$conversationId]);
        if (!$conversation) return [null, null];
        $member = \Database::fetch("SELECT gm.*, g.mute_all, g.name AS group_name FROM {$t['members']} gm JOIN {$t['groups']} g ON g.id = gm.group_id WHERE gm.group_id = ? AND gm.user_id = ? LIMIT 1", [(int)$conversation['group_id'], $userId]);
        return [$conversation, $member];
    }

    public static function messages()
    {
        $user = self::user();
        $conversationId = \Request::int('conversation_id');
        [$conversation, $member] = self::member((int)$user['id'], $conversationId);
        if (!$conversation || !$member) \Response::json(404, '群聊不存在或你不是群成员', null, 404);
        $t = self::tables();
        \Database::execute("DELETE FROM {$t['messages']} WHERE conversation_id = ? AND created_at < ?", [$conversationId, date('Y-m-d H:i:s', time() - 30 * 86400)]);
        $page = max(1, \Request::int('page', 1));
        $size = min(max(1, \Request::int('page_size', 30)), 100);
        $offset = ($page - 1) * $size;
        $rows = \Database::fetchAll("SELECT m.*, u.nickname AS sender_nickname, u.avatar AS sender_avatar FROM {$t['messages']} m LEFT JOIN {$t['users']} u ON u.id = m.sender_id WHERE m.conversation_id = ? ORDER BY m.created_at DESC LIMIT {$offset}, {$size}", [$conversationId]);
        foreach ($rows as &$row) {
            $row['is_mine'] = (int)$row['sender_id'] === (int)$user['id'];
            $row['sender'] = ['id' => (int)$row['sender_id'], 'nickname' => $row['sender_nickname'] ?? '', 'avatar' => $row['sender_avatar'] ?? ''];
            $row['reply_to'] = self::reply($row, $t['messages'], $t['users']);
        }
        \Response::success([
            'list' => $rows, 'page' => $page, 'page_size' => $size, 'has_more' => count($rows) >= $size,
            'group_name' => $member['group_name'],
            'mute_all' => (bool)$member['mute_all'],
        ]);
    }

    public static function send()
    {
        $user = self::user();
        $conversationId = \Request::int('conversation_id');
        [$conversation, $member] = self::member((int)$user['id'], $conversationId);
        if (!$conversation || !$member) \Response::json(404, '群聊不存在或你不是群成员', null, 404);
        if ($member['role'] === 'member' && !empty($member['mute_all'])) {
            \Response::json(403, '全员禁言中，仅群主和管理员可以发言');
        }
        if (!empty($member['muted_until']) && strtotime($member['muted_until']) > time()) {
            \Response::json(403, '你已被禁言至 ' . $member['muted_until'], null, 403);
        }
        $type = \Request::str('message_type', 'text');
        $content = \Request::str('content');
        $image = \Request::str('image_url');
        $reply = \Request::int('reply_to_id');
        if (!in_array($type, ['text', 'image'], true)) \Response::json(422, '消息类型无效');
        if (($type === 'text' && $content === '') || ($type === 'image' && $image === '')) \Response::json(422, '消息内容不能为空');
        if (mb_strlen($content) > 2000) \Response::json(422, '消息内容过长');
        $t = self::tables();
        \Database::execute("INSERT INTO {$t['messages']} (conversation_id, sender_id, message_type, content, image_url, reply_to_id, is_read, created_at) VALUES (?, ?, ?, ?, ?, ?, 0, ?)", [$conversationId, (int)$user['id'], $type, $content, $image ?: null, $reply > 0 ? $reply : null, now()]);
        $id = (int)\Database::lastInsertId();
        \Database::execute("UPDATE {$t['conversations']} SET last_message_at = ?, last_message_preview = ? WHERE id = ?", [now(), $type === 'image' ? '图片' : mb_substr($content, 0, 100), $conversationId]);
        if ($type === 'text' && preg_match_all('/@([\\p{L}\\p{N}_-]{1,32})/u', $content, $matches)) {
            $notifications = \Database::table('notifications');
            $seen = [];
            foreach (array_unique($matches[1]) as $nickname) {
                $mentioned = \Database::fetch("SELECT id FROM {$t['users']} WHERE nickname = ? AND status = 1 LIMIT 1", [$nickname]);
                $mentionedId = (int)($mentioned['id'] ?? 0);
                if ($mentionedId <= 0 || $mentionedId === (int)$user['id'] || isset($seen[$mentionedId])) continue;
                $seen[$mentionedId] = true;
                \Database::execute(
                    "INSERT INTO {$notifications} (user_id, type, title, content, data, is_read, created_at) VALUES (?, 'mention', ?, ?, ?, 0, ?)",
                    [$mentionedId, '群聊中有人提到你', mb_substr($content, 0, 100), json_encode(['conversation_id' => $conversationId, 'message_id' => $id], JSON_UNESCAPED_UNICODE), now()]
                );
            }
        }
        \Response::success(['id' => $id, 'conversation_id' => $conversationId, 'message_type' => $type, 'content' => $content, 'image_url' => $image, 'reply_to_id' => $reply > 0 ? $reply : null, 'reply_to' => self::reply(['reply_to_id' => $reply], $t['messages'], $t['users']), 'created_at' => now()]);
    }

    public static function read()
    {
        $user = self::user();
        $conversationId = \Request::int('conversation_id');
        [$conversation, $member] = self::member((int)$user['id'], $conversationId);
        if (!$conversation || !$member) \Response::json(404, '群聊不存在', null, 404);
        $messages = \Database::table('messages');
        \Database::execute("UPDATE {$messages} SET is_read = 1 WHERE conversation_id = ? AND sender_id != ?", [$conversationId, (int)$user['id']]);
        \Response::success(null, '已读');
    }

    public static function recall()
    {
        $user = self::user();
        $conversationId = \Request::int('conversation_id');
        $messageId = \Request::int('message_id');
        [$conversation, $member] = self::member((int)$user['id'], $conversationId);
        if (!$conversation || !$member) \Response::json(404, '群聊不存在', null, 404);
        $t = self::tables();
        $message = \Database::fetch("SELECT id, sender_id, created_at FROM {$t['messages']} WHERE id = ? AND conversation_id = ? LIMIT 1", [$messageId, $conversationId]);
        if (!$message || (int)$message['sender_id'] !== (int)$user['id']) \Response::json(403, '只能撤回自己发送的消息', null, 403);
        if (strtotime($message['created_at']) < time() - 120) \Response::json(422, '消息发送超过 2 分钟，无法撤回');
        \Database::execute("UPDATE {$t['messages']} SET message_type = 'recalled', content = '', image_url = NULL WHERE id = ?", [$messageId]);
        \Response::success(null, '消息已撤回');
    }

    private static function reply(array $row, string $messages, string $users)
    {
        $replyId = (int)($row['reply_to_id'] ?? 0);
        if ($replyId <= 0) return null;
        $reply = \Database::fetch("SELECT id, sender_id, message_type, content, image_url, created_at FROM {$messages} WHERE id = ? LIMIT 1", [$replyId]);
        if (!$reply) return null;
        $sender = \Database::fetch("SELECT id, nickname, avatar FROM {$users} WHERE id = ? LIMIT 1", [(int)$reply['sender_id']]);
        $reply['sender'] = $sender ?: null;
        return $reply;
    }
}
