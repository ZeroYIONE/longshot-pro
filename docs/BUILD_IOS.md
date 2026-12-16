# iOS 打包与侧载安装指南（iPhone iOS 17.0.1+，免费 Apple ID）

> 你的情况：iOS 17.0.1 及以上、**不买 99 美元开发者账号**、**不商用只自用**。
> 所以唯一可行路线是：**GitHub Actions 云端编译出未签名 IPA → SideStore 用免费 Apple ID 自签安装**。
> 不需要 Mac（编译在云端 macOS 机器上跑）。

## 一、先决条件

1. 一个 GitHub 账号（免费）。
2. 一个**专门用来签名的小号 Apple ID**（不要用你的主力账号；开启双重认证）。
3. iPhone 已开启：**设置 → 隐私与安全性 → 开发者模式**（必须，否则装不上自签 App）。
4. 电脑：Windows 即可（只用来传 IPA 文件；签名在手机上做）。

## 二、云端编译 IPA

1. 把 `D:\Output\LongShotPro` 整个文件夹作为一个新仓库推到你的 GitHub。
   - 在 GitHub 网页新建一个空仓库（例如 `longshot-pro`）。
   - 本地执行：
     ```
     cd D:\Output\LongShotPro
     git init
     git add .
     git commit -m "init"
     git branch -M main
     git remote add origin https://github.com/你的用户名/longshot-pro.git
     git push -u origin main
     ```
2. 进入 GitHub 仓库 → **Actions** 标签 → 允许启用 Actions。
3. 找到 **Build Unsigned IPA** 工作流 → 点 **Run workflow**。
4. 等几分钟跑完，点进这次运行 → 页面底部 **Artifacts** 下载 `LongShotPro-ipa`（是个 zip，解压得到 `LongShotPro.ipa`）。
5. **包名冲突处理**：若签名时报 `com.adas.longshot 已被其他团队占用`，改 `ios/Config/Base.xcconfig` 的 `APP_BUNDLE_ID` 为你自己的唯一名字（如 `com.yourname.longshot`），重新 trigger 工作流。

## 三、手机端安装 SideStore

⚠️ **重要现状（2026 年 10 月后）**：SideStore 官方已把 `0.6.4` 标为 **DO NOT USE**（登录功能损坏），苹果改了服务端校验。请按下面的方式装：

1. 用电脑装 **iLoader**（https://iloader.app/），数据线连 iPhone，把最新版 SideStore（Nightly）装到手机。
   - 或参考 B 站教程「LiveContainer+SideStore 二合一」（BV1XKnHznEfX）。
2. 装 **LocalDevVPN**（App Store 搜得到），保持连接。
3. 打开 SideStore → 设置 → User Customizations：
   - 关闭 **On-Device Anisette**，重启 SideStore
   - Anisette Servers 选 **SideStore (New)**，关闭 **Enable Auto Rotation**
   - Anisette Client Configuration → **Fetch** → **Save as Overrides**
   - **Reset adi.pb**
4. 登录你的签名小号 Apple ID，遇到验证码填 6 位码。
   - 若报 `-80045` / `-80046`：重复第 3 步，或换 Jkcoxson 服务器。这是苹果服务端变化导致的，社区有持续更新。
5. 登录成功后显示 **Free Developer Account** 即成功。

## 四、用 SideStore 安装 IPA

1. 把第二步得到的 `LongShotPro.ipa` 传到 iPhone（AirDrop / 微信文件 / 文件 App）。
2. 在「文件」App 里长按 IPA → 共享 → 用 SideStore 打开。
3. SideStore 里点安装，等待签名完成。
4. 首次启动前：设置 → 通用 → VPN 与设备管理 → 点你的开发者证书 → **信任**。
5. 打开 App。

## 五、7 天续签（必须知道）

免费 Apple ID 签的 App **7 天过期**，到期前必须续签。SideStore 可自动续：

- 保持 **LocalDevVPN 连接** + 手机偶尔联网 + 每隔几天打开一次 SideStore。
- 手动续：SideStore → My Apps → 点应用旁边天数 → Refresh；或 Refresh All。
- 自动化：加「LiveContainer 自动续签」快捷指令，建每天定时的自动化（社区方案）。

## 六、开启录屏功能（iOS 端特有）

1. App 首页进「录屏抽帧」→ 点「开始监听」。
2. 上滑打开控制中心 → 长按录屏按钮 → 选 **LongShot Pro** 作为广播扩展 → 开始录制。
3. 打开目标页面匀速滑动 → 滑完停录 → 回 App 点「完成拼接」。
4. 若控制中心里找不到扩展：设置 → 通用 → iPhone 储存空间 → 找到 App → 重新安装扩展；或删除 App 重装。

## 七、高频报错排查

| 报错 | 原因 | 解决 |
|---|---|---|
| `-80045` / `-80046` 登录失败 | 苹果服务端校验变化 | 按第三节第 3 步换 Anisette 服务器 + Reset adi.pb |
| `无法验证 App` / 打不开 | 7 天到期 | SideStore 里 Refresh |
| 控制中心没有录屏扩展 | 扩展没被系统识别 | 删 App 重装；确认云编译时 BroadcastExtension target 被打进 IPA |
| IPA 安装报「无法安装」 | Bundle ID 冲突 | 改 `APP_BUNDLE_ID` 重新编译 |
| 录制时 App 里的帧数一直是 0 | 回环 TCP 没连上 / 后台 socket 挂了 | 确认本地网络权限；保持静音保活；录屏时别锁屏 |

## 八、边界说明

- 本指南只做**本地打包 + 自签安装**，不涉及 App Store 上架、审核、资质。
- iOS 不允许第三方 App 自动滚动别的 App 界面，录屏模式需要你手指匀速滑。
- 苹果可能随时调整侧载校验规则，SideStore 的 workaround 需要跟着社区更新。
