import 'dart:io';

import 'package:flutter/material.dart';

import '../models/stitch_models.dart';
import '../services/native_bridge.dart';

/// 预览页：缩放查看长图、上下裁剪（支持撤销/重做）、保存相册、系统分享。
class PreviewPage extends StatefulWidget {
  const PreviewPage({super.key, required this.result});

  final StitchResult result;

  @override
  State<PreviewPage> createState() => _PreviewPageState();
}

class _PreviewPageState extends State<PreviewPage> {
  final _bridge = NativeBridge();
  final _controller = TransformationController();

  late String _currentPath;
  int _topCut = 0;
  int _bottomCut = 0;
  final List<_CropEdit> _undo = [];
  final List<_CropEdit> _redo = [];
  bool _saving = false;
  String? _message;

  int get _visibleHeight =>
      widget.result.height - _topCut - _bottomCut;

  @override
  void initState() {
    super.initState();
    _currentPath = widget.result.path;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('预览'),
        actions: [
          IconButton(
            icon: const Icon(Icons.undo),
            tooltip: '撤销',
            onPressed: _undo.isEmpty ? null : _undoCrop,
          ),
          IconButton(
            icon: const Icon(Icons.redo),
            tooltip: '重做',
            onPressed: _redo.isEmpty ? null : _redoCrop,
          ),
        ],
      ),
      body: Column(
        children: [
          _buildInfoBar(),
          Expanded(child: _buildPreview()),
          if (_message != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Text(_message!,
                  style: const TextStyle(fontSize: 12, color: Colors.green)),
            ),
          _buildCropSlider(),
          _buildActions(),
        ],
      ),
    );
  }

  Widget _buildInfoBar() => Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: Row(
          children: [
            Text(
              '${widget.result.width} × $_visibleHeight px',
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(width: 12),
            Text('${widget.result.frameCount} 帧',
                style: const TextStyle(fontSize: 12, color: Colors.grey)),
            const Spacer(),
            if (widget.result.warnings.isNotEmpty)
              Tooltip(
                message: widget.result.warnings.join('\n'),
                child: const Row(
                  children: [
                    Icon(Icons.warning_amber, color: Colors.orange, size: 16),
                    SizedBox(width: 4),
                    Text('需复核', style: TextStyle(fontSize: 12, color: Colors.orange)),
                  ],
                ),
              ),
          ],
        ),
      );

  Widget _buildPreview() => InteractiveViewer(
        transformationController: _controller,
        minScale: 0.2,
        maxScale: 4.0,
        child: Center(
          child: Image.file(
            File(_currentPath),
            errorBuilder: (_, __, ___) => const Icon(Icons.broken_image, size: 64),
          ),
        ),
      );

  Widget _buildCropSlider() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          children: [
            Row(
              children: [
                const Text('顶部裁切', style: TextStyle(fontSize: 12)),
                Expanded(
                  child: Slider(
                    value: _topCut.toDouble(),
                    min: 0,
                    max: (widget.result.height ~/ 2).toDouble(),
                    onChanged: (v) => setState(() => _topCut = v.round()),
                    onChangeEnd: (v) => _pushCrop(top: v.round(), bottom: _bottomCut),
                  ),
                ),
                Text('$_topCut', style: const TextStyle(fontSize: 12)),
              ],
            ),
            Row(
              children: [
                const Text('底部裁切', style: TextStyle(fontSize: 12)),
                Expanded(
                  child: Slider(
                    value: _bottomCut.toDouble(),
                    min: 0,
                    max: (widget.result.height ~/ 2).toDouble(),
                    onChanged: (v) => setState(() => _bottomCut = v.round()),
                    onChangeEnd: (v) => _pushCrop(top: _topCut, bottom: v.round()),
                  ),
                ),
                Text('$_bottomCut', style: const TextStyle(fontSize: 12)),
              ],
            ),
          ],
        ),
      );

  Widget _buildActions() => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _applyCrop,
                  icon: const Icon(Icons.crop),
                  label: const Text('应用裁剪'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _saving ? null : _save,
                  icon: _saving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.save_alt),
                  label: const Text('保存到相册'),
                ),
              ),
            ],
          ),
        ),
      );

  void _pushCrop({required int top, required int bottom}) {
    _undo.add(_CropEdit(_topCut, _bottomCut));
    _redo.clear();
    setState(() {
      _topCut = top;
      _bottomCut = bottom;
    });
  }

  void _undoCrop() {
    if (_undo.isEmpty) return;
    final e = _undo.removeLast();
    _redo.add(_CropEdit(_topCut, _bottomCut));
    setState(() {
      _topCut = e.top;
      _bottomCut = e.bottom;
    });
  }

  void _redoCrop() {
    if (_redo.isEmpty) return;
    final e = _redo.removeLast();
    _undo.add(_CropEdit(_topCut, _bottomCut));
    setState(() {
      _topCut = e.top;
      _bottomCut = e.bottom;
    });
  }

  Future<void> _applyCrop() async {
    if (_topCut == 0 && _bottomCut == 0) {
      setState(() => _message = '没有需要裁剪的部分');
      return;
    }
    try {
      final p = await _bridge.cropLongImage(_currentPath, _topCut, _bottomCut);
      setState(() {
        _currentPath = p;
        _topCut = 0;
        _bottomCut = 0;
        _undo.clear();
        _redo.clear();
        _message = '裁剪完成';
      });
    } catch (e) {
      setState(() => _message = '裁剪失败：$e');
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      if (_topCut > 0 || _bottomCut > 0) await _applyCrop();
      final saved = await _bridge.saveToGallery(_currentPath);
      setState(() => _message = '已保存到 $saved');
    } catch (e) {
      setState(() => _message = '保存失败：$e');
    } finally {
      setState(() => _saving = false);
    }
  }
}

class _CropEdit {
  const _CropEdit(this.top, this.bottom);
  final int top;
  final int bottom;
}
