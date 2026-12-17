import 'dart:async';

import 'package:flutter/material.dart';

import '../models/stitch_models.dart' show CaptureMode, CaptureSession;
import '../services/native_bridge.dart';
import 'preview_page.dart';

/// iOS 录屏抽帧页。
/// 系统不允许第三方 App 自动滚动别的 App，所以流程是：
/// 用户点开始 → 去控制中心开录屏 → 自己匀速滑 → 停录 → 回到 App 拼接。
class LiveCapturePage extends StatefulWidget {
  const LiveCapturePage({super.key});

  @override
  State<LiveCapturePage> createState() => _LiveCapturePageState();
}

class _LiveCapturePageState extends State<LiveCapturePage> {
  final _bridge = NativeBridge();
  StreamSubscription<CaptureSession>? _sub;

  bool _listening = false;
  CaptureSession _session = CaptureSession(
    mode: CaptureMode.liveCapture,
    startedAt: DateTime.now().millisecondsSinceEpoch,
  );

  @override
  void initState() {
    super.initState();
    _sub = _bridge.watchSession().listen((s) {
      if (!mounted) return;
      setState(() => _session = s);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('录屏抽帧')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: const [
                      Text('操作步骤',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                      SizedBox(height: 12),
                      _Step(number: '1', text: '点下面的「开始监听」'),
                      _Step(number: '2', text: '打开控制中心，开始屏幕录制'),
                      _Step(number: '3', text: '打开要截的页面，用手指匀速滑动'),
                      _Step(number: '4', text: '滑完后停止录屏，回到这个 App'),
                      _Step(number: '5', text: '点「完成拼接」，检查并保存'),
                      SizedBox(height: 12),
                      Text(
                        '注意：iOS 不允许 App 替你自动滚动别的页面，'
                        '所以这一步要你自己滑。App 会自动抽帧、去掉状态栏并拼接。',
                        style: TextStyle(fontSize: 12, color: Colors.orange),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (_listening)
                Card(
                  color: Theme.of(context).colorScheme.primaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.radio_button_checked, color: Colors.red),
                            const SizedBox(width: 8),
                            const Text('正在等待录屏帧',
                                style: TextStyle(fontWeight: FontWeight.bold)),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('已收 ${_session.frameCount} 帧'),
                            Text('${_session.canvasHeight} px'),
                          ],
                        ),
                        const LinearProgressIndicator(),
                      ],
                    ),
                  ),
                ),
              const Spacer(),
              if (!_listening)
                SizedBox(
                  height: 48,
                  child: FilledButton.icon(
                    onPressed: _start,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('开始监听'),
                  ),
                )
              else
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => setState(() => _listening = false),
                        icon: const Icon(Icons.close),
                        label: const Text('取消'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _finish,
                        icon: const Icon(Icons.auto_awesome),
                        label: const Text('完成拼接'),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _start() async {
    final ok = await _bridge.startLoopbackServer();
    if (!mounted) return;
    setState(() => _listening = ok);
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('启动失败，请确认已打开「本地网络」权限')),
      );
    }
  }

  Future<void> _finish() async {
    setState(() => _listening = false);
    try {
      final result = await _bridge.exportLiveFrames();
      await _bridge.stopLoopbackServer();
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => PreviewPage(result: result)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('拼接失败：$e')),
      );
    }
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.number, required this.text});

  final String number;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(radius: 12, child: Text(number, style: const TextStyle(fontSize: 12))),
            const SizedBox(width: 10),
            Expanded(child: Text(text, style: const TextStyle(fontSize: 13, height: 1.5))),
          ],
        ),
      );
}
