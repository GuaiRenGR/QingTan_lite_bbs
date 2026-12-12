import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hjyz_bbs/core/api/api_client.dart';
import 'package:hjyz_bbs/core/api/api_result.dart';
import 'package:hjyz_bbs/features/admin/admin_files_page.dart';
import 'package:hjyz_bbs/features/message/group_info_page.dart';

class _Client extends Fake implements ApiClient {
  final String role;
  final calls = <Map<String, dynamic>>[];
  final files = [1, 2, 3];

  _Client({this.role = 'owner'});

  @override
  Future<ApiResult<dynamic>> get(
    String route, {
    Map<String, dynamic>? query,
  }) async {
    return ApiResult.ok(switch (route) {
      'admin/files' => {
        'folders': [
          {'id': 7, 'name': '归档'},
        ],
        'files': [
          for (final id in files) {'id': id, 'name': '$id.pdf'},
        ],
      },
      'groups/info' => {
        'role': role,
        'group_no': '12345678',
        'join_mode': 'approval',
        'requests': [
          {'user_id': 9, 'nickname': '申请人'},
        ],
      },
      'groups/members' => {
        'list': [
          {'user_id': 1, 'nickname': '小林', 'role': 'owner'},
          {'user_id': 2, 'nickname': '小李', 'role': 'admin'},
          {
            'user_id': 3,
            'nickname': '小王',
            'role': 'member',
            'muted_until': '2099-01-01',
          },
        ],
      },
      _ => throw StateError(route),
    });
  }

  @override
  Future<ApiResult<dynamic>> post(
    String route, {
    Map<String, dynamic>? query,
    Map<String, dynamic>? data,
    FormData? formData,
  }) async {
    calls.add({'route': route, ...?data});
    if (route.startsWith('admin/files/')) {
      if (data!['id'] == 2) return ApiResult.fail('操作失败', code: 500);
      files.remove(data['id']);
    }
    return ApiResult.ok(null);
  }
}

void main() {
  testWidgets('批量移动保留失败项，取消删除不会发请求', (tester) async {
    final api = _Client();
    await tester.pumpWidget(MaterialApp(home: AdminFilesPage(client: api)));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('1.pdf'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1'), findsOneWidget);
    await tester.tap(find.text('全选'));
    await tester.pump();
    expect(find.text('已选 3'), findsOneWidget);
    await tester.tap(find.text('批量删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(api.calls, isEmpty);
    await tester.tap(find.text('批量移动'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('归档'));
    await tester.pumpAndSettle();
    expect(api.calls, [
      for (final id in [1, 2, 3])
        {'route': 'admin/files/move', 'id': id, 'folder_id': 7},
    ]);
    expect(find.text('已选 1'), findsOneWidget);
    expect(find.text('2.pdf'), findsOneWidget);
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, true);
  });

  testWidgets('多选删除只提交已勾选的 ID', (tester) async {
    final api = _Client();
    await tester.pumpWidget(MaterialApp(home: AdminFilesPage(client: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('多选'));
    await tester.pump();
    await tester.tap(find.text('1.pdf'));
    await tester.tap(find.text('3.pdf'));
    await tester.pump();
    await tester.tap(find.text('批量删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(api.calls, [
      for (final id in [1, 3]) {'route': 'admin/files/delete', 'id': id},
    ]);
    expect(find.byType(Checkbox), findsNothing);
  });

  for (final role in ['owner', 'admin', 'member']) {
    testWidgets('$role 群管理权限与成员筛选', (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = _Client(role: role);
      await tester.pumpWidget(
        MaterialApp(
          home: GroupInfoPage(groupId: 5, initialName: '测试群', client: api),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('管理小林'), findsNothing);
      expect(
        find.byTooltip('管理小李'),
        role == 'owner' ? findsOneWidget : findsNothing,
      );
      expect(
        find.byTooltip('管理小王'),
        role == 'member' ? findsNothing : findsOneWidget,
      );
      expect(
        find.text('全员禁言'),
        role == 'member' ? findsNothing : findsOneWidget,
      );
      if (role != 'member') {
        await tester.tap(find.text('入群申请 (1)'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('同意入群'));
        await tester.pumpAndSettle();
        expect(api.calls.single, {
          'route': 'groups/review',
          'group_id': 5,
          'user_id': 9,
          'decision': 'approve',
        });
      }
      await tester.tap(find.text('禁言中'));
      await tester.pumpAndSettle();
      expect(find.text('小王'), findsOneWidget);
      expect(find.text('小李'), findsNothing);
      await tester.enterText(find.byType(TextField), '不存在');
      await tester.pumpAndSettle();
      expect(find.text('没有匹配的成员'), findsOneWidget);
    });
  }
}
