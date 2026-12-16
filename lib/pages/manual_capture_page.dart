import 'dart:async';

import 'package:flutter/material.dart';

import '../models/stitch_models.dart';
import '../services/native_bridge.dart';
import 'preview_page.dart';

/// Android 手动拖动折返采集页。
/// 交互：授权 → 最小化到桌面 → 悬浮控制条 → 用户上下拖动 → 结束 → 拼接预览。
class ManualCapturePage extends StatefulWidget {
  const ManualCapturePage({super.key});

  @override
  State<ManualCapturePage> createState() => _ManualCapturePageState();
}

class _ManualCapturePageState extends State<ManualCapturePage> {
  final _bridge = NativeBridge();
  StreamSubscription<CaptureSession>? _sub;

  bool _overlayOk = false;
  bool _running = false;
  CaptureSession _session = CaptureSession(
    mode: CaptureMode.manualCapture,
    startedAt: DateTime.now().millisecondsSinceEpoch,
  );

  @override
  void initState() {
    super.initState();
    _checkPermissions();
    _sub = _bridge.watchSession().listen((s) {
      if (!mounted) return;
      setState(() {
        _session = s;
        _running = s.running;
      });
      if (!s.running && s.frameCount > 0 && _startedOnce) _openPreview();
    });
  }

  bool _startedOnce = false;

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _checkPermissions() async {
    final ok = await _bridge.hasOverlayPermission();
    if (mounted) setState(() => _overlayOk = ok);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('手动拖动截图')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _PermissionRow(
                ok: _overlayOk,
                label: '悬浮窗权限（显示控制条）',
                onOpen: () async {
                  await _bridge.openOverlaySettings();
                  await _checkPermissions();
                },
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: const [
                      Text('怎么用', style: TextStyle(fontWeight: FontWeight.bold)),
                      SizedBox(height: 8),
                      Text(
                        '1. 确保上面权限已开启\n'
                        '2. 点「开始截图」，授权录屏后自动回到桌面\n'
                        '3. 打开你想截的页面，用手指上下滑动\n'
                        '4. 往回滑不会重复拼入，滑够了点悬浮条「结束」',
                        style: TextStyle(fontSize: 13, color: Colors.grey, height: 1.6),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (_running)
                Card(
                  color: Theme.of(context).colorScheme.primaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('采集中',
                                style: TextStyle(fontWeight: FontWeight.bold)),
                            Text('${_session.frameCount} 帧'),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text('画布高度 ${_session.canvasHeight} px · 方向 ${_directionText}'),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: () => _bridge.stopCapture(),
                          icon: const Icon(Icons.stop),
                          label: const Text('结束并拼接'),
                        ),
                      ],
                    ),
                  ),
                ),
              const Spacer(),
              if (!_running)
                SizedBox(
                  height: 48,
                  child: FilledButton.icon(
                    onPressed: _overlayOk ? _start : null,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('开始截图'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String get _directionText =>
      _session.direction == ScrollDirection.down ? '向下' : '向上（折返）';

  Future<void> _start() async {
    final granted = await _bridge.requestCapturePermission();
    if (!granted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('未获得录屏授权，无法开始')),
        );
      }
      return;
    }
    _startedOnce = true;
    await _bridge.startCapture(CaptureMode.manualCapture);
  }

  Future<void> _openPreview() async {
    _startedOnce = false;
    final dir = await _bridge.tempDir();
    final resultPath = '${dir.path}/manual_result.png';
    // 原生 stopCapture 时已把结果写到该路径
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => PreviewPage(
          result: StitchResult(
            path: resultPath,
            width: _session.frameCount > 0 ? 1080 : 0,
            height: _session.canvasHeight,
            frameCount: _session.frameCount,
          ),
        ),
      ),
    );
  }
}

class _PermissionRow extends StatelessWidget {
  const _PermissionRow({
    required this.ok,
    required this.label,
    required this.onOpen,
  });

  final bool ok;
  final String label;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Icon(ok ? Icons.check_circle : Icons.error_outline,
              color: ok ? Colors.green : Colors.orange),
          const SizedBox(width: 8),
          Expanded(child: Text(label, style: const TextStyle(fontSize: 13))),
          if (!ok)
            TextButton(onPressed: onOpen, child: const Text('去开启')),
        ],
      );
}
