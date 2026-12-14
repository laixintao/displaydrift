# 副屏保护 DisplayDrift

在 macOS 14.2 及以上版本上保护扩展桌面中的 DELL U2720Q。点击 Dock 图标查看运行状态、暂停或恢复保护，右键可直接暂停。主屏菜单栏的双显示器图标提供墙纸选择和退出。目标变成主屏、进入镜像、断开或者休眠时，保护自动暂停。重新接入后恢复。

## 安装

```sh
brew install --cask laixintao/tap/displaydrift
open -a DisplayDrift
```

支持 Apple Silicon 和 Intel。也可以从 [GitHub Releases](https://github.com/laixintao/displaydrift/releases) 下载 DMG 或 ZIP。当前版本采用本地签名，尚未经过 Apple 公证。

## 动态墙纸

打开 `dist/DisplayDrift.app` 后，副屏默认显示「潮汐」。雾蓝色天空、暖沙色天光和青绿色水面以约 4.5 至 7 分钟的周期缓慢变化。颜色与轮廓从第一帧起铺满竖屏。这个模式在应用运行期间生效，退出会恢复系统桌面。

在主屏菜单栏选择「动态墙纸 → 跟随 macOS 墙纸」可以使用副屏当前的系统墙纸。在「系统设置 → 墙纸」中挑选 Apple 的动态墙纸，macOS 负责其昼夜与外观切换。保护层会额外叠加缓慢的明暗变化。应用记住上一次模式选择。

## 副屏窗口

- 每半秒读取一次窗口位置，仅对系统标为在屏、与竖屏有面积交集的应用窗口逐个建立 ScreenCaptureKit 采集筛选。跨屏窗口只重绘落在竖屏的部分。系统栏、桌面和保护程序自身不在采集列表中。
- 空桌面只运行墙纸。最后一个可采集窗口关闭、最小化或移走后停止采集。窗口采集只处理本机内存里的视频帧。macOS 会为参与采集的 App 显示隐私提示。
- 「潮汐」模式下窗口整体往返平移，横向最多 5 个渲染像素、纵向最多 4 个，周期分别为 227 秒与 283 秒。使用系统墙纸时，移动窗口的不透明内容，半透明玻璃、阴影及窗口轮廓由 macOS 绘制。
- 鼠标在副屏上移动、拖动、点击或滚动时，整幅画面对齐实际窗口。停用鼠标 20 秒后，在随后 35 秒内逐渐恢复位移。整个窗口共用一个位移量，保护层允许点击穿透。
- 约 137 秒一个周期的轻微亮度变化也作用于大块纯色区域。副屏的菜单栏和 Dock 在保护期间被遮盖。需要使用副屏系统栏或观看受保护的视频时，可在主屏菜单栏暂停。软件只能减轻进一步的固定图案老化，已有的永久烧屏无法修复。

首次有窗口需要重绘时，根据 macOS 提示允许 DisplayDrift 的「屏幕与系统音频录制」权限，应用已关闭音频采集。背景动画独立于此权限。如果系统提示退出并重新打开，请按提示操作。使用本地临时签名重新构建后，macOS 可能要求移除旧授权条目并为新版本重新授权。

## 构建与验证

需要 Xcode Command Line Tools 和支持 Metal 的 Mac。在项目目录运行以下命令。

```sh
./scripts/build.sh
./scripts/test.sh
open dist/DisplayDrift.app
dist/DisplayDrift.app/Contents/MacOS/DisplayDrift --status
```

状态中的 `capturing` 和 `windowCount` 分别代表采集流状态与窗口数。测试在 GPU 上检查启动时的墙纸、系统墙纸的可见性、五分钟采样中的逐像素变化、刚性平移、交互对齐及系统栏遮罩。运行 `./scripts/test.sh --preview dist/Tide.png` 可导出「潮汐」的首帧。

## 发布

从干净且已同步的 `main` 分支运行 `make release`，或用 `make release VERSION=1.1.0` 指定下一版。GitHub Actions 会测试、构建并验证通用 DMG 和 ZIP，发布校验值和构建来源证明。Homebrew tap 随后检查新版本。
