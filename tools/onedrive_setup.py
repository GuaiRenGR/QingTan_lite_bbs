import argparse
import json
import os
import re
import sys
import time
import webbrowser
from pathlib import Path
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import Request, urlopen


OUTPUT = Path(__file__).resolve().with_name('onedrive.connection.php')
SCOPE = 'offline_access Files.ReadWrite'
LOGIN_URL = 'https://www.microsoft.com/devicelogin'


def microsoft_request(url, form=None, access_token=None):
    body = urlencode(form).encode('ascii') if form else None
    headers = {'Authorization': 'Bearer ' + access_token} if access_token else {}
    try:
        with urlopen(Request(url, data=body, headers=headers), timeout=30) as response:
            return json.load(response)
    except HTTPError as error:
        if access_token:
            raise RuntimeError(f'无法访问 OneDrive（HTTP {error.code}），请检查账号和文件权限。') from None
        details = json.load(error)
        reason = details.get('error')
        if reason in ('authorization_pending', 'slow_down'):
            return {'error': reason}
        if reason in ('authorization_declined', 'access_denied', 'expired_token'):
            raise RuntimeError('授权被拒绝或已过期，请重新运行。') from None
        code = re.search(r'\bAADSTS\d+\b', details.get('error_description', ''))
        hint = code.group() if code else f'HTTP {error.code}'
        raise RuntimeError(f'微软授权失败（{hint}），请检查应用 ID、租户和“允许公共客户端流”。') from None


def authorize(client_id, tenant):
    endpoint = f'https://login.microsoftonline.com/{tenant}/oauth2/v2.0/'
    device = microsoft_request(endpoint + 'devicecode', {'client_id': client_id, 'scope': SCOPE})
    deadline = time.monotonic() + int(device['expires_in'])
    interval = max(1, int(device.get('interval', 5)))
    print(f"请在 {LOGIN_URL} 输入一次性代码：{device['user_code']}")
    print('请核对应用名称，用存放论坛附件的账号登录。不要分享代码，授权完成前请勿关闭窗口。')
    try:
        webbrowser.open(LOGIN_URL)
    except webbrowser.Error:
        print('请手动打开上方登录地址。')
    while time.monotonic() + interval < deadline:
        time.sleep(interval)
        tokens = microsoft_request(endpoint + 'token', {
            'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
            'client_id': client_id,
            'device_code': device['device_code'],
        })
        if tokens.get('error') == 'slow_down':
            interval += 5
            continue
        if tokens.get('error') == 'authorization_pending':
            continue
        if not tokens.get('refresh_token') or not tokens.get('access_token'):
            raise RuntimeError('未获得可续期的授权，请确认已同意 offline_access 权限。')
        permissions = {scope.rsplit('/', 1)[-1] for scope in tokens.get('scope', '').lower().split()}
        if not {'files.readwrite', 'files.readwrite.all'}.intersection(permissions):
            raise RuntimeError('未获得文件读写权限，请检查 Microsoft Graph 委托权限。')
        root = microsoft_request(
            'https://graph.microsoft.com/v1.0/me/drive/root?$select=id',
            access_token=tokens['access_token'],
        )
        if not root.get('id'):
            raise RuntimeError('未找到 OneDrive 根目录，请确认账号已开通 OneDrive。')
        return tokens['refresh_token']
    raise RuntimeError('登录超时，请重新运行。')


def save_connection(settings):
    lines = ["""<?php

if (!defined('FX_ROOT')) {
    http_response_code(403);
    exit;
}

return ["""]
    for key, value in settings.items():
        escaped = value.replace('\\', '\\\\').replace("'", "\\'")
        lines.append(f"    '{key}' => '{escaped}',")
    lines.append('];')
    content = '\n'.join(lines) + '\n'
    with open(OUTPUT, 'x', encoding='utf-8', opener=lambda path, flags: os.open(path, flags, 0o600)) as config:
        config.write(content)


def main():
    parser = argparse.ArgumentParser(description='轻坛 OneDrive 本地配置生成器')
    parser.add_argument('--tenant', default='common', help='单租户应用填写目录（租户）ID')
    args = parser.parse_args()
    if OUTPUT.exists():
        raise RuntimeError(f'不会覆盖已有配置，请先将它移至安全位置：{OUTPUT}')
    if not re.fullmatch(r'[a-zA-Z0-9][a-zA-Z0-9.-]{0,252}', args.tenant):
        raise RuntimeError('租户格式不正确。')
    print('轻坛 · OneDrive 本地配置生成器')
    print('首次使用：在 https://entra.microsoft.com 注册应用，开启“允许公共客户端流”，')
    print('添加 Microsoft Graph 委托权限 Files.ReadWrite。无需客户端密钥或回调地址。')
    client_id = input('应用程序（客户端）ID：').strip()
    if not re.fullmatch(r'[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}', client_id, re.I):
        raise RuntimeError('应用 ID 格式不正确，请从应用注册的“概述”页复制。')
    refresh_token = authorize(client_id, args.tenant)
    save_connection({
        'client_id': client_id,
        'client_secret': '',
        'tenant': args.tenant,
        'scope': SCOPE,
        'refresh_token': refresh_token,
    })
    print(f'OneDrive 验证通过，已生成：{OUTPUT}')
    print('请安全上传至服务端 config/onedrive.connection.php，确认生效后移走本地副本。')
    print('该文件包含长期授权，请勿分享或提交到 Git。')


if __name__ == '__main__':
    try:
        main()
    except (KeyboardInterrupt, EOFError):
        sys.exit('已取消。')
    except RuntimeError as error:
        sys.exit(str(error))
    except (OSError, ValueError, KeyError, TypeError):
        sys.exit('生成失败，请检查网络、微软服务响应及输出目录写入权限。')
