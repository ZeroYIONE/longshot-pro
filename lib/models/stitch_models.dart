/// 数据模型：贯穿 UI 层与原生层的统一数据结构。
/// 所有时间用毫秒整数，避免时区问题。

enum CaptureMode {
  photoStitch,     // 相册选图拼接（双端）
  liveCapture,     // iOS 录屏抽帧
  manualCapture,   // Android 手动拖动折返
  autoScroll,      // Android 自动滚动 + 中途换向
}

enum ScrollDirection { down, up }

extension ScrollDirectionX on ScrollDirection {
  String get channelValue => this == ScrollDirection.down ? 'down' : 'up';
}

/// 一帧图片的记录（用于相册拼接与录屏抽帧）
class FrameItem {
  final String path;
  final int createdAt;
  final int width;
  final int height;
  final double confidence; // 与上一帧的拼接置信度

  const FrameItem({
    required this.path,
    required this.createdAt,
    required this.width,
    required this.height,
    this.confidence = 1.0,
  });

  FrameItem copyWith({double? confidence}) => FrameItem(
        path: path,
        createdAt: createdAt,
        width: width,
        height: height,
        confidence: confidence ?? this.confidence,
      );

  Map<String, dynamic> toMap() => {
        'path': path,
        'createdAt': createdAt,
        'width': width,
        'height': height,
        'confidence': confidence,
      };
}

/// 拼接结果
class StitchResult {
  final String path;
  final int width;
  final int height;
  final int frameCount;
  final List<String> warnings;

  const StitchResult({
    required this.path,
    required this.width,
    required this.height,
    required this.frameCount,
    this.warnings = const [],
  });

  factory StitchResult.fromMap(Map<dynamic, dynamic> m) => StitchResult(
        path: m['path'] as String? ?? '',
        width: (m['width'] as num?)?.toInt() ?? 0,
        height: (m['height'] as num?)?.toInt() ?? 0,
        frameCount: (m['frameCount'] as num?)?.toInt() ?? 0,
        warnings: (m['warnings'] as List?)?.map((e) => e.toString()).toList() ?? [],
      );
}

/// 采集会话状态（手动 / 自动 / 录屏共用）
class CaptureSession {
  final CaptureMode mode;
  final bool running;
  final int frameCount;
  final int canvasHeight;
  final ScrollDirection direction;
  final int startedAt;

  const CaptureSession({
    required this.mode,
    this.running = false,
    this.frameCount = 0,
    this.canvasHeight = 0,
    this.direction = ScrollDirection.down,
    required this.startedAt,
  });

  factory CaptureSession.fromMap(Map<dynamic, dynamic> m) => CaptureSession(
        mode: _modeFromString(m['mode'] as String? ?? ''),
        running: m['running'] as bool? ?? false,
        frameCount: (m['frameCount'] as num?)?.toInt() ?? 0,
        canvasHeight: (m['canvasHeight'] as num?)?.toInt() ?? 0,
        direction: (m['direction'] as String?) == 'up'
            ? ScrollDirection.up
            : ScrollDirection.down,
        startedAt: (m['startedAt'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch,
      );

  static CaptureMode _modeFromString(String s) {
    switch (s) {
      case 'liveCapture':
        return CaptureMode.liveCapture;
      case 'manualCapture':
        return CaptureMode.manualCapture;
      case 'autoScroll':
        return CaptureMode.autoScroll;
      default:
        return CaptureMode.photoStitch;
    }
  }
}
