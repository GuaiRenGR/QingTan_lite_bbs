import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';
import '../services/api_cache_service.dart';
import '../services/connectivity_service.dart';
import '../services/upload_manager.dart';
import '../storage/token_storage.dart';
import '../utils/app_logger.dart';
import '../utils/device_helper.dart';
import '../utils/url_helper.dart';
import 'api_result.dart';
import 'server_manager.dart';
import 'write_queue.dart';

class ApiClient {
  ApiClient._();

  static final ApiClient instance = ApiClient._();

  final Map<String, Dio> _dioInstances = {};
  Dio? _fallbackDio;

  Dio _getDio() {
    final server = ServerManager.instance.currentServer;
    if (server == null) {
      return _getFallbackDio();
    }
    return _getDioForServer(server.id, server.url);
  }

  Dio _getDioForServer(int serverId, String baseUrl) {
    final key = '$serverId|$baseUrl';
    if (!_dioInstances.containsKey(key)) {
      _dioInstances[key] = _createDio(baseUrl);
    }
    return _dioInstances[key]!;
  }

  Dio _getFallbackDio() {
    _fallbackDio ??= _createDio(AppConfig.apiEntry);
    return _fallbackDio!;
  }

  Dio _createDio(String baseUrl) {
    final dio = Dio(
      BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 10),
        sendTimeout: const Duration(seconds: 10),
        responseType: ResponseType.json,
        headers: {
          'Accept': 'application/json',
          'X-Client': 'flutter',
        },
        validateStatus: (status) {
          return status != null && status < 600;
        },
      ),
    );

    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          options.baseUrl = UrlHelper.fix(options.baseUrl);
          final token = await TokenStorage.instance.getToken();
          if (token != null && token.isNotEmpty) {
            options.headers['Authorization'] = 'Bearer $token';
          }
          try {
            final deviceName = await DeviceHelper.getDeviceName();
            options.headers['X-Device-Name'] = deviceName;
          } catch (_) {}
          handler.next(options);
        },
        onError: (error, handler) {
          handler.next(error);
        },
      ),
    );

    return dio;
  }

  Dio get dio => _getDio();

  String resolveUrl(String url) {
    final value = UrlHelper.fix(url.trim());
    if (value.isEmpty) return value;

    final uri = Uri.tryParse(value);
    if (uri != null && uri.hasScheme) return value;

    final base = Uri.tryParse(UrlHelper.fix(_getDio().options.baseUrl));
    return base?.resolve(value).toString() ?? value;
  }

  Future<Response<List<int>>> rawGet(
    String url, {
    Map<String, String>? headers,
  }) async {
    return _getDio().get<List<int>>(
      resolveUrl(url),
      options: Options(
        responseType: ResponseType.bytes,
        headers: headers,
        receiveTimeout: const Duration(seconds: 30),
      ),
    );
  }

  Future<ApiResult<dynamic>> get(
    String route, {
    Map<String, dynamic>? query,
  }) async {
    final allowCache = !const {'groups/info', 'groups/members', 'admin/files'}.contains(route);
    final servers = ServerManager.instance.requestServers;
    await AppLogger.log('ApiClient', 'get start: route=$route servers=${servers.length}');
    DioException? lastError;
    ApiResult<dynamic>? lastResponse;

    for (final server in servers) {
      try {
        final dio = _getDioForServer(server.id, server.url);
        final response = await dio.get(
          '',
          queryParameters: {
            'route': route,
            ...?query,
          },
        );
        ConnectivityService.instance.markOnline();
        ServerManager.instance.reportSuccess(server.id);
        final result = _handleResponse(response);
        await AppLogger.log('ApiClient', 'get OK: route=$route serverId=${server.id} code=${response.statusCode}');
        if (result.success) {
          if (allowCache) await ApiCacheService.instance.write(route, query, result.data);
          return result;
        }
        if (result.code == 401 || result.code == 403) return result;
        lastResponse = result;
      } on DioException catch (e) {
        lastError = e;
        ServerManager.instance.reportFailure(server.id);
        await AppLogger.log('ApiClient', 'get FAIL: route=$route serverId=${server.id} error=${e.type} ${e.message}');
        continue;
      } catch (e) {
        await AppLogger.log('ApiClient', 'get ERROR: route=$route error=$e');
        continue;
      }
    }

    await AppLogger.log('ApiClient', 'get ALL_FAILED: route=$route');
    if (lastError != null || lastResponse == null) {
      ConnectivityService.instance.markOffline();
    }
    final cached = allowCache ? await ApiCacheService.instance.read(route, query) : null;
    if (cached != null) {
      return ApiResult.ok(cached, message: '当前为离线模式，已加载本地缓存');
    }
    if (lastResponse != null) return lastResponse;
    return ApiResult.fail(
      lastError == null ? '当前无可用网络' : _dioErrorMessage(lastError),
      code: -1,
    );
  }

  Future<ApiResult<dynamic>> post(
    String route, {
    Map<String, dynamic>? query,
    Map<String, dynamic>? data,
    FormData? formData,
  }) async {
    final servers = ServerManager.instance.requestServers;
    await AppLogger.log('ApiClient', 'post start: route=$route servers=${servers.length}');

    for (final server in servers) {
      try {
        final dio = _getDioForServer(server.id, server.url);
        final response = await dio.post(
          '',
          queryParameters: {
            'route': route,
            ...?query,
          },
          data: formData ?? data,
        );
        ConnectivityService.instance.markOnline();
        ServerManager.instance.reportSuccess(server.id);
        final result = _handleResponse(response);
        await AppLogger.log('ApiClient', 'post OK: route=$route serverId=${server.id} code=${response.statusCode}');
        return result;
      } on DioException catch (e) {
        ServerManager.instance.reportFailure(server.id);
        await AppLogger.log('ApiClient', 'post FAIL: route=$route serverId=${server.id} error=${e.type} ${e.message}');
        continue;
      } catch (e) {
        await AppLogger.log('ApiClient', 'post ERROR: route=$route error=$e');
        continue;
      }
    }

    await AppLogger.log('ApiClient', 'post ALL_FAILED: route=$route');
    ConnectivityService.instance.markOffline();
    final canQueue = !route.startsWith('auth/') &&
        !route.startsWith('admin/files/') &&
        (!route.startsWith('groups/') || route == 'groups/send' || route == 'groups/read');
    if (canQueue) {
      await WriteQueue.instance.enqueue(route, data: data);
    }

    return ApiResult.fail(
      canQueue ? '所有服务器均不可用，请求已加入重试队列' : '当前网络不可用',
      code: -1,
    );
  }

  Future<ApiResult<String>> downloadAdminBackup({
    required String savePath,
    ProgressCallback? onReceiveProgress,
  }) async {
    final servers = ServerManager.instance.activeServers;
    final partialFile = File('$savePath.part');
    DioException? lastError;

    for (final server in servers) {
      try {
        await _deleteIfExists(partialFile);

        final dio = _getDioForServer(server.id, server.url);
        final response = await dio.download(
          '',
          partialFile.path,
          queryParameters: const {'route': 'admin/backup/download'},
          data: const <String, dynamic>{},
          options: Options(
            method: 'POST',
            headers: const {'Accept': 'application/sql'},
            receiveTimeout: const Duration(minutes: 10),
          ),
          onReceiveProgress: onReceiveProgress,
          deleteOnError: false,
        );

        final statusCode = response.statusCode ?? 0;
        final isBackup =
            statusCode == 200 && await _hasBackupSignature(partialFile);
        if (isBackup) {
          final target = File(savePath);
          await _deleteIfExists(target);
          await partialFile.rename(savePath);
          ServerManager.instance.reportSuccess(server.id);
          return ApiResult.ok(savePath, message: '备份下载完成');
        }

        final message = await _readDownloadError(partialFile, statusCode);
        await _deleteIfExists(partialFile);

        if (statusCode == 200 || (statusCode >= 400 && statusCode < 500)) {
          return ApiResult.fail(message, code: statusCode);
        }
        ServerManager.instance.reportFailure(server.id);
      } on DioException catch (e) {
        lastError = e;
        await _deleteIfExists(partialFile);
        ServerManager.instance.reportFailure(server.id);
      } catch (e) {
        await _deleteIfExists(partialFile);
        await AppLogger.log(
          'ApiClient',
          'backup download ERROR: serverId=${server.id} error=$e',
        );
      }
    }

    return ApiResult.fail(
      lastError != null ? _dioErrorMessage(lastError) : '备份下载失败，请稍后重试',
    );
  }

  Future<ApiResult<String>> downloadMultiServerPackage({
    required String savePath,
    required Map<String, dynamic> data,
    ProgressCallback? onReceiveProgress,
  }) async {
    // Database credentials are sent only to the selected server, never to
    // every failover endpoint.
    final server = ServerManager.instance.currentServer;
    if (server == null) return ApiResult.fail('当前没有可用服务器');
    final partialFile = File('$savePath.part');
    try {
      await _deleteIfExists(partialFile);
      final response = await _getDioForServer(server.id, server.url).download(
        '',
        partialFile.path,
        queryParameters: const {'route': 'admin/multi-server/package'},
        data: data,
        options: Options(
          method: 'POST',
          headers: const {'Accept': 'application/zip'},
          receiveTimeout: const Duration(minutes: 20),
        ),
        onReceiveProgress: onReceiveProgress,
        deleteOnError: false,
      );
      final bytes = await partialFile.exists()
          ? await partialFile.openRead(0, 4).fold<List<int>>(<int>[], (b, c) => b..addAll(c))
          : const <int>[];
      if (response.statusCode == 200 && bytes.length >= 2 && bytes[0] == 0x50 && bytes[1] == 0x4b) {
        final target = File(savePath);
        await _deleteIfExists(target);
        await partialFile.rename(savePath);
        ServerManager.instance.reportSuccess(server.id);
        return ApiResult.ok(savePath, message: '多服务器部署包已下载');
      }
      final message = await _readDownloadError(partialFile, response.statusCode ?? 0);
      await _deleteIfExists(partialFile);
      return ApiResult.fail(message, code: response.statusCode ?? -1);
    } on DioException catch (e) {
      await _deleteIfExists(partialFile);
      return ApiResult.fail(_dioErrorMessage(e));
    } catch (e) {
      await _deleteIfExists(partialFile);
      return ApiResult.fail(e.toString());
    }
  }

  Future<bool> _hasBackupSignature(File file) async {
    if (!await file.exists() || await file.length() == 0) return false;

    final bytes = await file
        .openRead(0, 64)
        .fold<List<int>>(<int>[], (buffer, chunk) => buffer..addAll(chunk));
    return utf8.decode(bytes, allowMalformed: true).startsWith('-- 轻坛数据库备份');
  }

  Future<String> _readDownloadError(File file, int statusCode) async {
    try {
      if (await file.exists() && await file.length() <= 64 * 1024) {
        final body = jsonDecode(await file.readAsString());
        if (body is Map && body['message'] != null) {
          return body['message'].toString();
        }
      }
    } catch (_) {}

    return statusCode > 0 ? '备份下载失败（HTTP $statusCode）' : '备份下载失败';
  }

  Future<void> _deleteIfExists(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  ApiResult<dynamic> _handleResponse(Response response) {
    try {
      final statusCode = response.statusCode ?? 0;

      if (statusCode >= 500) {
        AppLogger.log('ApiClient', 'handleResponse: 500 status=$statusCode');
        return ApiResult.fail('服务器开小差了，请稍后再试', code: statusCode);
      }

      if (statusCode == 404) {
        AppLogger.log('ApiClient', 'handleResponse: 404');
        return ApiResult.fail('接口不存在', code: 404);
      }

      dynamic body = response.data;

      if (body is String) {
        try {
          body = jsonDecode(body);
        } catch (_) {
          AppLogger.log('ApiClient', 'handleResponse: jsonDecode failed, body=$body');
          return ApiResult.fail('服务器返回格式异常');
        }
      }

      if (body is! Map<String, dynamic>) {
        AppLogger.log('ApiClient', 'handleResponse: not Map, type=${body.runtimeType}');
        return ApiResult.fail('服务器返回数据异常');
      }

      final int code = _safeInt(body['code'], defaultValue: -1);
      final String message = body['message']?.toString() ?? '';

      AppLogger.log('ApiClient', 'handleResponse: code=$code dataType=${body['data']?.runtimeType}');

      if (code != 0) {
        return ApiResult.fail(
          message.isNotEmpty ? message : '请求失败',
          code: code,
        );
      }

      return ApiResult.ok(
        body['data'],
        message: message.isNotEmpty ? message : 'success',
      );
    } catch (e) {
      AppLogger.log('ApiClient', 'handleResponse: exception=$e');
      return ApiResult.fail('数据解析失败');
    }
  }

  int _safeInt(dynamic value, {int defaultValue = 0}) {
    if (value is int) return value;
    if (value is String) return int.tryParse(value) ?? defaultValue;
    return defaultValue;
  }

  Future<ApiResult<dynamic>> uploadFile(
    String route, {
    required File file,
    Map<String, String>? fields,
    String? taskName,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('admin_direct_upload') == true && fields?['type'] != null) {
      final directResult = await UploadManager.instance.enqueue<ApiResult<dynamic>>(
        name: taskName ?? file.path.split(RegExp(r'[/\\]')).last,
        run: (token, progress) => uploadFileDirectToOneDrive(
          file: file,
          type: fields!['type']!,
          fields: fields,
          cancelToken: token,
          onProgress: progress,
        ),
      );
      if (directResult.success) return directResult;
    }
    return UploadManager.instance.enqueue<ApiResult<dynamic>>(
      name: taskName ?? file.path.split(RegExp(r'[/\\]')).last,
      run: (token, progress) => _uploadFileDirect(
        route,
        file: file,
        fields: fields,
        cancelToken: token,
        onProgress: progress,
      ),
    );
  }

  Future<ApiResult<dynamic>> uploadFileDirectToOneDrive({
    required File file,
    required String type,
    String? mime,
    Map<String, String>? fields,
    CancelToken? cancelToken,
    ProgressCallback? onProgress,
  }) async {
    final name = file.path.split(RegExp(r'[/\\]')).last;
    final size = await file.length();
    final session = await post('upload/session', data: {
      'name': name,
      'size': size,
      'type': type,
      'mime': mime ?? 'application/octet-stream',
    });
    if (!session.success || session.data is! Map) return session;
    final data = Map<String, dynamic>.from(session.data as Map);
    final uploadUrl = data['upload_url']?.toString() ?? '';
    if (uploadUrl.isEmpty) return ApiResult.fail('OneDrive上传地址为空');
    final dio = Dio();
    const chunkSize = 10 * 1024 * 1024;
    final handle = await file.open();
    Map<String, dynamic>? item;
    try {
      for (var offset = 0; offset < size; offset += chunkSize) {
        final end = (offset + chunkSize > size ? size : offset + chunkSize) - 1;
        final chunk = await handle.read(end - offset + 1);
        final response = await dio.put<dynamic>(
          uploadUrl,
          data: Stream.fromIterable([chunk]),
          options: Options(headers: {
            'Content-Length': chunk.length,
            'Content-Range': 'bytes $offset-$end/$size',
            'Content-Type': mime ?? 'application/octet-stream',
          }, responseType: ResponseType.json),
          cancelToken: cancelToken,
          onSendProgress: (sent, _) => onProgress?.call(offset + sent, size),
        );
        if (response.data is Map && response.data['id'] != null) {
          item = Map<String, dynamic>.from(response.data as Map);
        }
      }
    } finally {
      await handle.close();
    }
    final itemId = item?['id']?.toString() ?? '';
    if (itemId.isEmpty) return ApiResult.fail('OneDrive上传未完成');
    return post('upload/complete', data: {
      'item_id': itemId,
      'name': name,
      'size': size,
      'type': type,
      'mime': mime ?? 'application/octet-stream',
      ...?fields,
    });
  }

  Future<ApiResult<dynamic>> _uploadFileDirect(
    String route, {
    required File file,
    Map<String, String>? fields,
    CancelToken? cancelToken,
    ProgressCallback? onProgress,
  }) async {
    final servers = ServerManager.instance.requestServers;
    DioException? lastError;

    for (final server in servers) {
      try {
        final formData = FormData.fromMap({
          ...?fields,
          'file': await MultipartFile.fromFile(file.path),
        });

        final dio = _getDioForServer(server.id, server.url);
        final response = await dio.post(
          '',
          queryParameters: {
            'route': route,
          },
          data: formData,
          cancelToken: cancelToken,
          onSendProgress: onProgress,
          options: Options(
            sendTimeout: const Duration(seconds: 300),
            receiveTimeout: const Duration(seconds: 60),
          ),
        );
        ConnectivityService.instance.markOnline();
        ServerManager.instance.reportSuccess(server.id);
        return _handleResponse(response);
      } on DioException catch (e) {
        lastError = e;
        ServerManager.instance.reportFailure(server.id);
        continue;
      } catch (_) {
        continue;
      }
    }

    ConnectivityService.instance.markOffline();
    return ApiResult.fail(lastError != null
        ? _dioErrorMessage(lastError)
        : '上传失败，请稍后重试');
  }

  String _dioErrorMessage(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
        return '连接超时，请检查网络';
      case DioExceptionType.sendTimeout:
        return '发送超时，请稍后重试';
      case DioExceptionType.receiveTimeout:
        return '服务器响应超时';
      case DioExceptionType.badCertificate:
        return '证书异常，无法安全连接';
      case DioExceptionType.connectionError:
        return '网络连接失败';
      case DioExceptionType.cancel:
        return '请求已取消';
      case DioExceptionType.badResponse:
        return '服务器响应异常';
      case DioExceptionType.unknown:
        return '网络异常，请稍后重试';
    }
  }
}
