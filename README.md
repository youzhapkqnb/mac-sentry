<div align="center">

<sub>YOUR MAC. A LIVE VIEW.</sub>

# Mac Sentry

### 让 Mac 的摄像头，出现在你的手机上。

手机浏览器扫码连接，实时查看画面、收听声音。<br>
在自己的网络里，看看家中的此刻。

<p>
  <kbd>macOS 14+</kbd>&nbsp;
  <kbd>Apple Silicon</kbd>&nbsp;
  <kbd>720p · 30 fps</kbd>&nbsp;
  <kbd>Swift + SwiftUI</kbd>
</p>

[下载预览版](https://github.com/youzhapkqnb/mac-sentry/releases/tag/v1.1.0) · [开始监看](#开始监看) · [性能实测](#性能实测) · [从源码构建](#从源码构建)

</div>

---

## 把手机拿起来，就能看见

Mac Sentry 是一个轻量的 macOS 菜单栏应用。Mac 提供摄像头画面，手机通过 Safari 或 Chrome 接收；同一 Wi-Fi 下扫码即可连接，在外则可通过自己配置的私人 VPN 访问。

| 扫码即看 | 流畅的实时画面 | 按需听声音 |
| :--- | :--- | :--- |
| 手机浏览器直接打开，配对码在 Mac 窗口中显示。 | 标准模式目标 720p / 30 fps，网络较慢时可切低带宽模式。 | 选择 Mac 麦克风后即可收听，也可以切到「只听声音」。 |

音视频只用于实时传输。当前版本不做人体检测，不录制或保存音视频；配对和传输无需注册云端账号。

## 下载安装

前往本仓库的 [**Releases**](https://github.com/youzhapkqnb/mac-sentry/releases)，下载：

[**Mac-Sentry-v1.1.0-macOS-arm64.zip**](https://github.com/youzhapkqnb/mac-sentry/releases/download/v1.1.0/Mac-Sentry-v1.1.0-macOS-arm64.zip)

解压后，将 **Mac Sentry.app** 放到「应用程序」文件夹，双击打开。发布包适用于 **Apple 芯片 Mac，macOS 14 或更新版本**；手机无需安装 App。

> **预览版说明**<br>
> 当前应用使用本地临时签名，尚未经过 Apple Developer ID 签名和公证。下载后 macOS 可能阻止首次打开。确认下载来源后，可在「系统设置 → 隐私与安全性」中按系统提示允许打开；也可以从源码自行构建。此版本尚未完成真实手机端的兼容性与端到端延迟测试。

发布包同时提供 [SHA256SUMS.txt](https://github.com/youzhapkqnb/mac-sentry/releases/download/v1.1.0/SHA256SUMS.txt)，可在下载目录中校验：

```bash
shasum -a 256 -c SHA256SUMS.txt
```

## 开始监看

1. **连接网络。** 让 Mac 和手机接入同一个可信 Wi-Fi。在 Mac Sentry 中选择手机能够访问的网络地址。
2. **开启摄像头。** 点击「开启监看」，按系统提示允许摄像头及本地网络权限。如需收听，先打开「收录声音」并选择麦克风，应用优先选择内置麦克风。
3. **手机扫码。** 用手机相机扫描 Mac 窗口里的配对码，在 Safari 或 Chrome 打开页面。
4. **按需切换。** 默认查看标准画面；网络较慢时开启「低带宽模式」。点击「开启声音」开始收听，「只听声音」会关闭视频传输。

| 你想做的事 | 操作 |
| :--- | :--- |
| 收起 Mac 窗口，继续监看 | 关闭窗口即可，菜单栏摄像头图标可重新打开控制台 |
| 手机暂时离开页面 | 切到后台会暂停音视频；返回后自动恢复画面，声音需再次点开 |
| 只让当前手机退出 | 在手机页面点击「断开连接」 |
| 关闭全部监看 | 在 Mac 点击「停止监看」，关闭摄像头与麦克风并断开连接 |
| 再次开启 | 重新扫码；每次开启都会生成新的配对凭据 |

使用内置摄像头时，请让 Mac 保持开盖、联网。监看期间应用会阻止空闲睡眠；合盖、手动睡眠或关机会中断连接。

## 性能实测

新版采用持续推流，移除了逐帧请求后的固定等待，Mac 本地预览也直接使用原生摄像头预览层。

| 项目 | 测量结果 |
| :--- | ---: |
| 标准画面尺寸 | 1280 × 720 |
| 标准流持续接收 | **29.8 fps** |
| 连续测试时长 / 接收帧数 | 50 秒 / 1493 帧 |
| 本机采集到接收耗时 · 中位数 | **68 ms** |
| 本机采集到接收耗时 · 95 分位 | **78 ms** |
| 低带宽画面 / 接收帧率 | 480 × 270 / 约 5.9 fps |

测试于 2026-12-04 在一台 MacBook Air 的内置摄像头上完成。耗时按采集时间戳到**同一台 Mac 上的 HTTP 客户端完整收到 JPEG**计算，**不包含手机网络、解码和屏幕显示耗时**。结果是单机样本，不代表所有设备与网络。

界面上的 fps 表示 Mac 采集并编码的实际帧率，手机显示帧率可能更低。标准模式使用 MJPEG，带宽高于常见的压缩视频流；本次测试约 33 Mbps，低带宽模式约 0.9 Mbps，实际流量随画面内容变化。

<details>
<summary><strong>当前验证范围与已知限制</strong></summary>

- 已验证：原生应用构建与本地签名、真实 Mac 摄像头输出、连续视频流、标准/低带宽切换、配对鉴权、停止后断开，以及测试期间未新增录像文件。
- 已验证：内置麦克风能够提供有效 PCM 音频数据；声音请求的短暂超时恢复和连续失败退出逻辑通过本地模拟校验。
- 验证缺口：最终声音重试逻辑尚未完成浏览器恢复效果复测；真实手机端、Safari/Chrome 的完整兼容性、外网私人 VPN 链路与手机端到端延迟尚未实测。
- 声音独立传输，不保证逐帧音画同步。
- 当前发行包仅包含 Apple Silicon 版本；Intel 版本未验证。
- 服务最多同时提供 8 路视频连接，多设备下的性能尚未测量。

</details>

## 画面如何到达手机

```mermaid
flowchart LR
    A["Mac 摄像头"] --> B["实时采集与 JPEG 编码"]
    B --> C["手机浏览器"]
    A --> D["Mac 原生预览"]
    E["Mac 麦克风 · 可选"] --> F["实时 PCM 音频"]
    F --> C
    G["扫码配对"] -. "允许访问" .-> C
```

- **原生采集：** AVFoundation 负责摄像头和麦克风，SwiftUI 提供控制台及菜单栏界面。
- **持续传输：** Network.framework 提供本地 HTTP 服务，MJPEG 长连接持续发送视频帧。
- **及时丢弃旧帧：** 每个客户端最多一个正在发送的帧，空闲后取最新帧；发送过慢时断开连接，由页面重连。
- **轻量手机页面：** 原生 HTML、CSS 和 JavaScript，无前端依赖、构建工具或外部 CDN。

## 网络与隐私

应用只监听你选择的私有 IPv4 地址。配对链接包含访问凭据，请只交给自己的设备；每次重新开启监看都会更换凭据。

局域网连接使用 **HTTP，流量本身不加密**。建议在可信 Wi-Fi 上使用。在外查看时，先让手机与 Mac 加入同一个加密私人 VPN，并确认手机能够访问 Mac 的所选地址。应用不会自动配置 VPN、路由器端口转发或公网服务。

当前版本不会写入录像目录。旧版本如曾生成文件，仍可在 `~/Library/Application Support/Mac Sentry/Events/` 手动管理，升级不会自动删除。

## 从源码构建

需要 macOS 14+ 和 Apple Command Line Tools；无需 Xcode 项目、Swift Package Manager 依赖或 Node.js。

```bash
# 首次使用命令行开发工具时
xcode-select --install

# 在仓库目录中构建
./build.sh

# 打开生成的应用
open "Mac Sentry.app"
```

构建脚本会为当前 Mac 架构编译、复制资源并执行本地临时签名。输出位置为仓库根目录的 `Mac Sentry.app`；重新构建后，系统可能要求重新授权设备权限。

<details>
<summary><strong>源码导览</strong></summary>

| 文件 | 作用 |
| :--- | :--- |
| [`Sources/Capture.swift`](Sources/Capture.swift) | 摄像头格式、帧率及麦克风采集 |
| [`Sources/LiveFeed.swift`](Sources/LiveFeed.swift) | JPEG 编码、最新帧和短时音频缓存 |
| [`Sources/Server.swift`](Sources/Server.swift) | 配对鉴权、HTTP 与 MJPEG 传输 |
| [`Sources/Model.swift`](Sources/Model.swift) | 启停、权限、网络和状态管理 |
| [`Sources/Views.swift`](Sources/Views.swift) | 原生控制台、预览与配对界面 |
| [`Sources/main.swift`](Sources/main.swift) | 应用生命周期与菜单栏入口 |
| [`Resources/viewer.html`](Resources/viewer.html) | 手机监看页面 |

</details>

## 常见问题

**扫码后打不开页面？**<br>
检查是否在同一网络、是否使用访客 Wi-Fi，以及路由器是否开启设备隔离。也请检查 macOS 的「本地网络」权限和防火墙是否允许 Mac Sentry 接受传入连接。

**画面延迟增加？**<br>
先关闭低带宽模式以获得更高刷新率；如果 Wi-Fi 信号弱或使用较慢的 VPN，则开启低带宽模式以减少流量。Mac 开启的其他摄像头应用也可能影响采集。

**为什么听不到声音？**<br>
在 Mac 开启「收录声音」、选对麦克风，再在手机点「开启声音」。浏览器不允许自动播放声音，返回后台前的页面后也需要再次点击。

**摄像头或麦克风权限被拒绝？**<br>
在「系统设置 → 隐私与安全性」中重新授权，然后重新打开应用。

**可以关上 Mac 屏幕继续看吗？**<br>
使用内置摄像头时请保持开盖。合盖休眠会中断连接，内置摄像头的视野也会被挡住。

---

<div align="center">

<sub>Mac 提供画面，手机负责看见。</sub>

</div>
