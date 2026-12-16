import 'dart:io';

import 'package:flutter/material.dart';

import '../models/stitch_models.dart';
import '../services/native_bridge.dart';
import 'preview_page.dart';

/// 相册选图拼接页：双端共用。选图走原生（iOS PhotosPicker / Android 系统相册），
/// 因为需要拿到原图真实路径并保证不压缩。
class PhotoStitchPage extends StatefulWidget {
  const PhotoStitchPage({super.key});

  @override
  State<PhotoStitchPage> createState() => _PhotoStitchPageState();
}

class _PhotoStitchPageState extends State<PhotoStitchPage> {
  final _bridge = NativeBridge();
  List<FrameItem> _frames = [];
  bool _stitching = false;
  bool _autoSort = true;
  String? _error;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('相册选图拼接')),
      body: SafeArea(
        child: Column(
          children: [
            _buildToolbar(),
            const Divider(height: 1),
            Expanded(
              child: _frames.isEmpty ? _buildEmpty() : _buildList(),
            ),
            _buildBottomBar(),
          ],
        ),
      ),
    );
  }

  Widget _buildToolbar() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Row(
          children: [
            FilledButton.icon(
              onPressed: _pickImages,
              icon: const Icon(Icons.add_photo_alternate),
              label: const Text('选择截图'),
            ),
            const SizedBox(width: 12),
            FilterChip(
              label: const Text('自动排序'),
              selected: _autoSort,
              onSelected: (v) => setState(() => _autoSort = v),
            ),
            const Spacer(),
            Text('${_frames.length}/20', style: const TextStyle(color: Colors.grey)),
          ],
        ),
      );

  Widget _buildEmpty() => Center(
        child: Padding(
          padding: const EdgeInsets.all(40),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.photo_library_outlined, size: 64, color: Colors.grey.shade400),
              const SizedBox(height: 16),
              const Text('还没有选择截图',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
              const SizedBox(height: 8),
              const Text(
                '先在系统里把长内容截成几张有重叠的图，'
                '再在这里选中。重叠越多拼接越准。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: Colors.grey),
              ),
              if (_error != null) ...[
                const SizedBox(height: 16),
                Text(_error!, style: const TextStyle(color: Colors.red, fontSize: 12)),
              ],
            ],
          ),
        ),
      );

  Widget _buildList() => ReorderableListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: _frames.length,
        onReorder: (oldIndex, newIndex) {
          setState(() {
            if (newIndex > oldIndex) newIndex -= 1;
            final item = _frames.removeAt(oldIndex);
            _frames.insert(newIndex, item);
          });
        },
        itemBuilder: (context, index) {
          final f = _frames[index];
          return Card(
            key: ValueKey(f.path + index.toString()),
            child: ListTile(
              leading: SizedBox(
                width: 52,
                height: 72,
                child: Image.file(
                  File(f.path),
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) =>
                      const Icon(Icons.broken_image, color: Colors.grey),
                ),
              ),
              title: Text('第 ${index + 1} 张'),
              subtitle: Text(
                '${f.width}×${f.height} · 置信度 ${(f.confidence * 100).toStringAsFixed(0)}%',
                style: const TextStyle(fontSize: 12),
              ),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: () => setState(() => _frames.removeAt(index)),
              ),
            ),
          );
        },
      );

  Widget _buildBottomBar() => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton(
              onPressed: (_frames.length < 2 || _stitching) ? null : _doStitch,
              child: _stitching
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('开始拼接'),
            ),
          ),
        ),
      );

  Future<void> _pickImages() async {
    try {
      final res = await _bridge.pickImages(maxCount: 20 - _frames.length);
      final List<dynamic> paths = res['paths'] as List<dynamic>? ?? [];
      final added = <FrameItem>[];
      for (final p in paths) {
        final info = await _bridge.inspectImage(p.toString());
        added.add(FrameItem(
          path: p.toString(),
          createdAt: DateTime.now().millisecondsSinceEpoch,
          width: info['width'] as int? ?? 0,
          height: info['height'] as int? ?? 0,
        ));
      }
      if (added.isNotEmpty) setState(() => _frames.addAll(added));
    } catch (e) {
      setState(() => _error = '选图失败：$e');
    }
  }

  Future<void> _doStitch() async {
    setState(() {
      _stitching = true;
      _error = null;
    });
    try {
      final result = await _bridge.stitchPhotos(
        paths: _frames.map((f) => f.path).toList(),
        autoSort: _autoSort,
      );
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => PreviewPage(result: result)),
      );
    } catch (e) {
      setState(() => _error = '拼接失败：$e');
    } finally {
      if (mounted) setState(() => _stitching = false);
    }
  }
}
