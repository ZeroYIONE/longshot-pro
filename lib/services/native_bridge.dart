import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../models/stitch_models.dart';

/// 统一平台桥接：Flutter UI 通过这个类和原生采集/拼接内核通信。
/// 所有方法名在 Android(NativeBridge.kt) 与 iOS(NativeBridge.swift) 中保持一致。
class NativeBridge {
  static const MethodChannel _channel = MethodChannel('com.adas.longshot/bridge');
  static const EventChannel _sessionEvents =
      EventChannel('com.adas.longshot/session_events');

  static final NativeBridge _instance = NativeBridge._internal();
  factory NativeBridge() => _instance;
  NativeBridge._internal();

  bool get isAndroid => Platform.isAndroid;
  bool get isIOS => Platform.isIOS;

  /// ------- 相册选图拼接（双端）-------

  /// 打开系统相册多选，返回图片路径列表。
  /// 用 image_picker 插件（双端都稳定），不走原生 MethodChannel，
  /// 避免 iOS PhotosPicker 与 Android 权限回调的额外复杂度。
  Future<Map<String, dynamic>> pickImages({required int maxCount}) async {
    final picker = ImagePicker();
    final picked = await picker.pickMultiImage(
      maxWidth: null,   // 拿原图，不压缩——拼接精度依赖原始像素
      imageQuality: 100,
    );
    final paths = picked.take(maxCount).map((x) => x.path).toList();
    return {'paths': paths};
  }

  /// 读取图片宽高与创建时间（不加载整张图到 Dart 内存）。
  Future<Map<String, dynamic>> inspectImage(String path) async {
    final m = await _channel.invokeMapMethod<String, dynamic>('inspectImage', {
      'path': path,
    });
    return m ?? {};
  }

  /// 传入图片路径列表，原生按重叠拼接，返回结果图路径。
  Future<StitchResult> stitchPhotos({
    required List<String> paths,
    bool autoSort = true,
    int topCut = 0,
    int bottomCut = 0,
  }) async {
    final res = await _channel.invokeMapMethod<String, dynamic>('stitchPhotos', {
      'paths': paths,
      'autoSort': autoSort,
      'topCut': topCut,
      'bottomCut': bottomCut,
    });
    if (res == null) throw const FormatException('拼接返回空结果');
    return StitchResult.fromMap(res);
  }

  /// ------- iOS 录屏抽帧 -------

  /// 启动本地回环 TCP 服务，等待广播扩展送帧。
  Future<bool> startLoopbackServer() async {
    final r = await _channel.invokeMethod<bool>('startLoopbackServer');
    return r ?? false;
  }

  Future<CaptureSession> getSessionStatus() async {
    final m = await _channel.invokeMapMethod<String, dynamic>('getSessionStatus');
    return CaptureSession.fromMap(m ?? {});
  }

  /// 录屏结束后，把收到的帧拼成一张长图
  Future<StitchResult> exportLiveFrames() async {
    final m = await _channel.invokeMapMethod<String, dynamic>('exportLiveFrames');
    if (m == null) throw const FormatException('没有收到录屏帧');
    return StitchResult.fromMap(m);
  }

  Future<void> stopLoopbackServer() =>
      _channel.invokeMethod<void>('stopLoopbackServer');

  /// ------- Android 手动 / 自动采集 -------

  Future<bool> requestCapturePermission() async {
    final r = await _channel.invokeMethod<bool>('requestCapturePermission');
    return r ?? false;
  }

  Future<bool> hasOverlayPermission() async {
    final r = await _channel.invokeMethod<bool>('hasOverlayPermission');
    return r ?? false;
  }

  Future<void> openOverlaySettings() =>
      _channel.invokeMethod<void>('openOverlaySettings');

  Future<bool> isAccessibilityEnabled() async {
    final r = await _channel.invokeMethod<bool>('isAccessibilityEnabled');
    return r ?? false;
  }

  Future<void> openAccessibilitySettings() =>
      _channel.invokeMethod<void>('openAccessibilitySettings');

  Future<bool> startCapture(CaptureMode mode) =>
      _channel.invokeMethod<bool>('startCapture', {
        'mode': _modeName(mode),
      }).then((v) => v ?? false);

  Future<bool> stopCapture() =>
      _channel.invokeMethod<bool>('stopCapture').then((v) => v ?? false);

  /// 自动滚动中途换向：发一个指令给无障碍服务，立即翻转滚动方向。
  Future<bool> reverseDirection() =>
      _channel.invokeMethod<bool>('reverseDirection').then((v) => v ?? false);

  /// 采集过程中的状态流（帧数、画布高度、方向）
  Stream<CaptureSession> watchSession() => _sessionEvents
      .receiveBroadcastStream()
      .map((e) => CaptureSession.fromMap(Map<dynamic, dynamic>.from(e as Map)));

  /// ------- 导出 -------

  /// 把结果保存到系统相册，返回保存后的路径。
  Future<String> saveToGallery(String imagePath) async {
    final r = await _channel.invokeMethod<String>('saveToGallery', {
      'path': imagePath,
    });
    return r ?? imagePath;
  }

  /// 裁剪长图：传入原图路径与上下裁掉的像素行数。
  Future<String> cropLongImage(String path, int top, int bottom) async {
    final r = await _channel.invokeMethod<String>('cropLongImage', {
      'path': path,
      'top': top,
      'bottom': bottom,
    });
    return r ?? path;
  }

  /// 取 App 私有临时目录（用于中间帧落盘）
  Future<Directory> tempDir() async {
    final dir = await getTemporaryDirectory();
    final sub = Directory('${dir.path}/longshot');
    if (!await sub.exists()) await sub.create(recursive: true);
    return sub;
  }

  static String _modeName(CaptureMode mode) {
    switch (mode) {
      case CaptureMode.liveCapture:
        return 'liveCapture';
      case CaptureMode.manualCapture:
        return 'manualCapture';
      case CaptureMode.autoScroll:
        return 'autoScroll';
      default:
        return 'photoStitch';
    }
  }
}
