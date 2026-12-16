# LongShot Pro · 长截图工具

自用型长截图 App：**相册选图拼接** + **录屏抽帧** + **手动拖动折返** + **自动滚动中途换向**。
一套 Flutter UI，双端原生采集与拼接内核。

- Android：MediaProjection 帧流 + AccessibilityService 自动滚动，APK 可直接安装。
- iOS 17.0.1+：PhotosPicker 选图拼接 + ReplayKit 录屏抽帧；**只能免费 Apple ID 自签侧载**（不依赖 App Group，走本地回环 TCP）。

> 本项目仅用于个人自用，不含账号、后端、广告、统计、网络上传。所有图像处理在本机完成。

## 目录结构

```
LongShotPro/
├── lib/                              # Flutter UI 层
│   ├── main.dart                     # 入口
│   ├── models/
│   │   └── stitch_models.dart        # 数据模型（帧、会话、结果、方向）
│   ├── services/
│   │   └── native_bridge.dart        # Platform Channel 统一封装
│   ├── pages/
│   │   ├── home_page.dart            # 首页：四种入口
│   │   ├── manual_capture_page.dart  # 手动拖动折返采集（安卓为主）
│   │   ├── auto_capture_page.dart    # 自动滚动 + 中途换向
│   │   ├── photo_stitch_page.dart    # 相册选图拼接（双端）
│   │   ├── live_capture_page.dart    # iOS 录屏抽帧
│   │   └── preview_page.dart         # 预览 / 裁剪 / 保存 / 分享
│   └── widgets/
│       └── controls.dart             # 悬浮控制条复用组件
├── android/app/src/main/
│   ├── AndroidManifest.xml
│   ├── res/xml/accessibility_service_config.xml
│   ├── res/values/strings.xml
│   └── kotlin/com/adas/longshot/
│       ├── MainActivity.kt            # 桥接入口 + 权限申请
│       ├── bridge/NativeBridge.kt     # MethodChannel 实现
│       ├── stitch/RowHashStitcher.kt  # 拼接内核：行哈希精确匹配
│       ├── stitch/FrameStore.kt       # 帧落盘 / 增量瓦片 / 内存预算
│       ├── capture/ManualCaptureService.kt  # MediaProjection 手动采帧
│       ├── capture/ScrollCaptureService.kt  # 无障碍自动滚动 + 换向
│       └── capture/CaptureOverlay.kt  # 悬浮控制条
├── ios/
│   ├── Podfile
│   ├── Runner/
│   │   ├── AppDelegate.swift
│   │   ├── Info.plist
│   │   ├── Bridge/NativeBridge.swift
│   │   ├── Stitch/RowHashStitcher.swift    # 拼接内核（Swift 版）
│   │   ├── Stitch/PhotoStitcher.swift      # 相册选图拼接
│   │   └── Capture/LoopbackServer.swift    # 本地回环 TCP 收帧
│   └── BroadcastExtension/
│       ├── Info.plist
│       ├── SampleHandler.swift              # ReplayKit 抽帧
│       └── FrameBridgeClient.swift          # TCP 发帧
├── docs/
│   ├── BUILD_ANDROID.md     # APK 打包与安装
│   ├── BUILD_IOS.md         # 云编译 + SideStore 自签（免费 Apple ID）
│   └── TROUBLESHOOT.md      # 高频报错排查
└── SPEC.md                  # 完整需求规格说明书
```

## 关键实现说明（大白话）

1. **拼接为什么不用"滑动了多少像素"来算**：列表会有惯性、回弹，滚动距离根本不准。本项目用的是"在上一张图里找下一张图的重复行"——截图是无损像素，重叠区域逐行完全一致，哈希命中几百行，错位的假命中几乎为 0。
2. **来回滚动 / 折返**：维护一个二维"画布"（不是简单的竖直拼接）。每帧先算出它在画布上的偏移，若落在已采集区域就直接丢弃（去重）；若部分重叠只拼新增条带。向上、向下、折返都走同一套匹配逻辑。
3. **自动滚动中途换向**：无障碍服务注入慢速拖动 + "先停再抬手"（防止惯性），点悬浮条「反向」时立即把滚动方向翻转，已经采过的区域不重复拼。
4. **iOS 为什么不能用 App Group**：免费 Apple ID 侧载下 App Group 容器恒为 nil，所以录屏扩展和主 App 之间走 `127.0.0.1` 回环 TCP + 静音保活。
5. **iOS 录屏仍需你手指匀速滑**：系统不允许第三方 App 自动滚动别的 App。App 负责抽帧、去状态栏、拼接。

## 参考的开源项目（许可证均已核实）

| 项目 | 许可证 | 借鉴点 |
|---|---|---|
| wellorbetter/long-screenshot | Apache-2.0 | 四向拖动折返、回滑去重 |
| offzt/auto-longshot | MIT | 行哈希精确匹配、固定栏裁除、内存预算 |
| garregusev/android-scroll-capture | MIT | 两段式手势防惯性、截图重试、最小化无障碍权限 |
| gxwane/lianye | MIT | 交互流程、裁剪与草稿 |
| postyizhan/PostShot | AGPL-3.0 | **仅参考思路，未复制代码**：回环 TCP 传帧、NCC 重叠检测、50MB 内存红线 |

> 本项目自用不分发，未引入 AGPL 代码。若日后要分发，请自行复核依赖许可证。

## 快速开始

见 `docs/BUILD_ANDROID.md` 与 `docs/BUILD_IOS.md`。
