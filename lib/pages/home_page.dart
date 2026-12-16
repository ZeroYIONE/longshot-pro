import 'package:flutter/material.dart';

import '../services/native_bridge.dart';
import 'photo_stitch_page.dart';
import 'manual_capture_page.dart';
import 'auto_capture_page.dart';
import 'live_capture_page.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final bridge = NativeBridge();
    return Scaffold(
      appBar: AppBar(
        title: const Text('长截图'),
        actions: [
          IconButton(
            icon: const Icon(Icons.info_outline),
            tooltip: '使用说明',
            onPressed: () => _showHelp(context),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              '把长内容拼成一张图',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            const Text(
              '聊天记录 · 长文章 · 订单 · 教程',
              style: TextStyle(color: Colors.grey),
            ),
            const SizedBox(height: 20),

            // 相册选图：双端可用
            _EntryCard(
              icon: Icons.photo_library_outlined,
              title: '相册选图拼接',
              subtitle: '已有截图，自动找到重叠并接起来（最多 20 张）',
              color: const Color(0xFF2E6FE8),
              onTap: () => _go(context, const PhotoStitchPage()),
            ),

            // iOS 录屏抽帧
            if (bridge.isIOS)
              _EntryCard(
                icon: Icons.screen_record_outlined,
                title: '录屏抽帧',
                subtitle: '开启系统录屏，自己匀速滑，App 自动抽帧拼接',
                color: const Color(0xFFE06A2E),
                onTap: () => _go(context, const LiveCapturePage()),
              ),

            // Android 手动拖动折返
            if (bridge.isAndroid)
              _EntryCard(
                icon: Icons.swipe_vertical,
                title: '手动拖动截图',
                subtitle: '悬浮球开始，上下拖动；折返回滑不重复拼入',
                color: const Color(0xFF1E9E6A),
                onTap: () => _go(context, const ManualCapturePage()),
              ),

            // Android 自动滚动 + 中途换向
            if (bridge.isAndroid)
              _EntryCard(
                icon: Icons.autorenew,
                title: '自动滚动截图',
                subtitle: '程序帮你滑，随时点「反向」中途换向',
                color: const Color(0xFF8B5CF6),
                onTap: () => _go(context, const AutoCapturePage()),
              ),

            const SizedBox(height: 12),
            const Card(
              child: Padding(
                padding: EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('小提示', style: TextStyle(fontWeight: FontWeight.bold)),
                    SizedBox(height: 6),
                    Text(
                      '截图是无损像素，重叠区域逐行完全一致。本项目用行哈希精确匹配，'
                      '比"看颜色差不多就接"稳得多。遇到重复卡片或动画，结果页会高亮提示复核。',
                      style: TextStyle(fontSize: 13, color: Colors.grey),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _go(BuildContext context, Widget page) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  }

  void _showHelp(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('使用说明'),
        content: const SingleChildScrollView(
          child: Text(
            '1. 相册选图：先把长内容截成几张有重叠的图，再在这里选中，'
            'App 会自动按重叠接起来。\n\n'
            '2. 手动拖动（Android）：点开始后回到目标页面，用手指上下滑动，'
            '滑到哪拼到哪；往回滑不会重复拼。\n\n'
            '3. 自动滚动（Android）：开启无障碍后程序自动滑，'
            '悬浮条上点「反向」可中途换向。\n\n'
            '4. 录屏抽帧（iOS）：点开始后去控制中心开录屏，'
            '自己匀速滑，滑完停录，回到 App 拼接。\n\n'
            '所有处理都在本机完成，图片不上传。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }
}

class _EntryCard extends StatelessWidget {
  const _EntryCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: color.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: color),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text(subtitle,
                        style: const TextStyle(fontSize: 12, color: Colors.grey)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: Colors.grey),
            ],
          ),
        ),
      ),
    );
  }
}
