import 'dart:async';

import 'package:flutter/material.dart';

import '../models/stitch_models.dart';
import '../services/native_bridge.dart';
import 'preview_page.dart';

/// Android 自动滚动 + 中途换向页。
/// 无障碍服务注入慢速手势；悬浮条提供「暂停/继续」「反向」「结束」。
class AutoCapturePage extends StatefulWidget {
  const AutoCapturePage({super.key});

  @override
  State<AutoCapturePage> createState() => _AutoCapturePageState();
}

class _AutoCapturePageState extends State<AutoCapturePage> {
  final _bridge = NativeBridge();
  StreamSubscription<CaptureSession>? _sub;

  bool _a11yOk = false;
  bool _overlayOk = false;
  bool _running = false;
  CaptureSession _session = CaptureSession(
    mode: CaptureMode.autoScroll,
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
    final a = await _bridge.isAccessibilityEnabled();
    final o = await _bridge.hasOverlayPermission();
    if (mounted) setState(() {
      _a11yOk = a;
      _overlayOk = o;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ready = _a11yOk && _overlayOk;
    return Scaffold(
      appBar: AppBar(title: const Text('自动滚动截图')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _PermissionRow(
                ok: _a11yOk,
                label: '无障碍服务（自动滚动 + 截图）',
                onOpen: () async {
                  await _bridge.openAccessibilitySettings();
                  await _checkPermissions();
                },
              ),
              _PermissionRow(
                ok: _overlayOk,
                label: '悬浮窗权限（控制条）',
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
                        '1. 开启上面两个权限\n'
                        '2. 点开始，回到想截的页面\n'
                        '3. 程序自动慢速滑动并逐屏拼接\n'
                        '4. 想往回看就点悬浮条「反向」，走过的区域不会重复拼\n'
                        '5. 截够了点「结束」',
                        style: TextStyle(fontSize: 13, color: Colors.grey, height: 1.6),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (_running) _buildRunningCard(),
              const Spacer(),
              if (!_running)
                SizedBox(
                  height: 48,
                  child: FilledButton.icon(
                    onPressed: ready ? _start : null,
                    icon: const Icon(Icons.play_arrow),
                    label: Text(ready ? '开始自动截图' : '请先开启权限'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRunningCard() => Card(
        color: Theme.of(context).colorScheme.primaryContainer,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('自动采集中',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  Text('${_session.frameCount} 帧'),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Chip(
                    avatar: Icon(
                      _session.direction == ScrollDirection.down
                          ? Icons.arrow_downward
                          : Icons.arrow_upward,
                      size: 16,
                    ),
                    label: Text(_session.direction == ScrollDirection.down
                        ? '正在向下'
                        : '正在向上（折返）'),
                  ),
                  const SizedBox(width: 8),
                  Text('${_session.canvasHeight} px',
                      style: const TextStyle(fontSize: 12)),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _bridge.reverseDirection(),
                      icon: const Icon(Icons.swap_vert),
                      label: const Text('反向'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => _bridge.stopCapture(),
                      icon: const Icon(Icons.stop),
                      label: const Text('结束'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );

  Future<void> _start() async {
    _startedOnce = true;
    await _bridge.startCapture(CaptureMode.autoScroll);
  }

  Future<void> _openPreview() async {
    _startedOnce = false;
    final dir = await _bridge.tempDir();
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => PreviewPage(
          result: StitchResult(
            path: '${dir.path}/auto_result.png',
            width: 1080,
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
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            Icon(ok ? Icons.check_circle : Icons.error_outline,
                color: ok ? Colors.green : Colors.orange),
            const SizedBox(width: 8),
            Expanded(child: Text(label, style: const TextStyle(fontSize: 13))),
            if (!ok)
              TextButton(onPressed: onOpen, child: const Text('去开启')),
          ],
        ),
      );
}
