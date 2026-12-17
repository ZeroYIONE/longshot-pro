# Android APK 打包与安装指南（自用）

> 目标：在你自己的 Windows 电脑上编译出 APK，直接装到安卓手机。不需要应用商店，不需要正式签名。

## 一、安装环境（一次性）

1. **JDK 17**：下载 Temurin JDK 17（https://adoptium.net），装完确认：
   ```
   java -version
   ```
   看到 `17.x` 即可。
2. **Android Studio**：https://developer.android.com/studio 下载安装。
   - 打开 Android Studio → Settings → SDK Manager → SDK Platforms 勾选 **Android 15 (API 35)** 和 **Android 11 (API 30)**。
   - SDK Tools 勾选 **Android SDK Build-Tools**、**NDK**（可选）、**Platform-Tools**。
   - 记下 SDK 路径（默认 `C:\Users\你的用户名\AppData\Local\Android\Sdk`）。
3. **Flutter SDK**：https://docs.flutter.dev/get-started/install/windows
   - 下载 zip 解压到 `C:\src\flutter`（路径不要有中文和空格）。
   - 把 `C:\src\flutter\bin` 加到系统 PATH。
   - 验证：
     ```
     flutter doctor
     ```
     Android 部分全打勾即可（Visual Studio / Xcode 不用管）。
4. 配置 SDK 路径：
   ```
   flutter config --android-sdk "C:\Users\你的用户名\AppData\Local\Android\Sdk"
   ```

## 二、编译 APK

打开 PowerShell，进入项目目录：

```powershell
cd D:\Output\LongShotPro
flutter pub get
flutter build apk --release
```

产物位置：
```
build\app\outputs\flutter-apk\app-release.apk
```

> 本项目 release 用 debug 签名（`signingConfig signingConfigs.debug`），自用直接装没问题。
> 若以后要正式签名，自行生成 keystore 并改 `android/app/build.gradle`。

## 三、安装到手机

方式 A（推荐）：
```
adb install -r build\app\outputs\flutter-apk\app-release.apk
```

方式 B：把 APK 传到手机（微信/数据线），在手机上点开安装，系统提示"允许安装未知来源"时选允许。

## 四、首次使用要开的权限

1. 首页进「手动拖动截图」→ 点「去开启」打开**悬浮窗权限**。
2. 点「开始截图」→ 系统弹「录制屏幕」授权 → 点**立即开始**。
3. 自动滚动模式还需要：设置 → 无障碍 → 找到「长截图自动滚动服务」→ 打开。

## 五、版本要求

- 手动拖动模式：Android 8.0（API 26）及以上。
- 自动滚动模式：Android 14（API 34）及以上（新版 `takeScreenshot` 接口限制）。
- 部分国产 ROM 会限制无障碍服务，需要在「设置 → 应用 → 权限 → 允许受限制的设置」里放行。

## 六、常见问题

- **`flutter doctor` 报 Android license 未接受**：运行 `flutter doctor --android-licenses`，一路 y。
- **Gradle 下载慢**：穿代理，或把 `android/gradle/wrapper/gradle-wrapper.properties` 的 distributionUrl 换成本地/镜像地址。
- **编译报 `Could not resolve com.android.tools.build:gradle`**：确认 Android Studio 的 SDK Manager 里装了对应版本，且能访问 google() 仓库。
- **安装报「应用未安装」**：旧版本签名冲突，先 `adb uninstall com.adas.longshot` 再装。
