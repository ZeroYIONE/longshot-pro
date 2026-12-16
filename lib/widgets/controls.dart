import 'package:flutter/material.dart';

/// 悬浮控制条样式常量：原生悬浮窗与之保持一致（深色半透明、仅一个主按钮）。
class ControlBarStyle {
  static const int backgroundArgb = 0xE6222222; // 约 90% 不透明深灰
  static const int accentArgb = 0xFF2E6FE8;
  static const double height = 56;
}

/// 采集状态指示小组件，供各页面复用。
class CaptureStatusBadge extends StatelessWidget {
  const CaptureStatusBadge({
    super.key,
    required this.label,
    required this.active,
  });

  final String label;
  final bool active;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: active ? Colors.green.shade100 : Colors.grey.shade200,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(active ? Icons.circle : Icons.circle_outlined,
                size: 10, color: active ? Colors.green : Colors.grey),
            const SizedBox(width: 6),
            Text(label, style: const TextStyle(fontSize: 12)),
          ],
        ),
      );
}
