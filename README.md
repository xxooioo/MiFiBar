# MiFiBar

专为中兴主流 5G 随身 Wi-Fi 打造的 macOS 与 Windows 原生状态栏 / 系统托盘管理小工具。

平时查信号、看流量或收验证码都要打开浏览器登录后台，步骤繁琐。原厂网页后台还只允许单会话登录，普通轮询脚本一登录就会把网页踢下线。MiFiBar 常驻在 macOS 顶部菜单栏或 Windows 右下角系统托盘，安装包约 4 至 5 MB。在大多数主流机型上，日常查看只走免登录只读接口，不会踢掉网页后台，只有在主动发删短信、切卡、改名或拉黑设备时才按需临时登录。

![MiFiBar macOS 与 Windows 双端界面总览](https://imagehost.886800.xyz/2026/12/01-%E5%8F%8C%E7%AB%AF%E6%80%BB%E8%A7%88-%E8%AE%BA%E5%9D%9B%E4%B8%8EX%E6%A8%AA%E5%9B%BE-acbf8c02.png)

## 兼容设备与系统要求

- **支持设备**：
  - **免登录只读，写操作按需登录**：中兴 F50 Pro（老款 `MU3356`）、U30 Pro（`MU5358` / `MU5353` / `U5353`）、V50（`MU3351`）、U30 / U30 Air / U20（`MU5350`）、流量大师 M3（`MU5352`）、F50 标准版（`MU300`）。
  - **需保存管理密码读取完整状态**：中兴 F50 Pro 焕新版（`MU3353`）与 F40 / U25S（`MU3650`）。合上面板后不会在后台登录，不踢掉网页后台。目前 F50 Pro 焕新版（`MU3353`）的短信收发因固件与底层架构差异暂不可用，其余查看与管理功能正常，待后续更新。
  - **通用兼容**：其他采用中兴 `/goform/` 协议的随身 Wi-Fi 默认以只读方式接入，可在设置页按需开启实验性写权限，或复制脱敏设备快照用于反馈适配。
- **系统要求**：
  - **macOS**：macOS 13.0 及以上，原生支持 Apple Silicon 与 Intel 双架构。
  - **Windows**：Windows 10 / 11 `x64`，以及 Windows 11 `ARM64`（通过系统内置 x64 转译运行，不支持 Windows 10 ARM64）。

## 主要功能

- **实时信号与机身状态**：查看实时上下行速率、CPU 温度、自带电池机型电量、5G / 4G 制式频段、上下行调制方式，以及 `RSRP`、`SINR`、`RSRQ` 信号评级。
- **本地防归零流量统计**：随身 Wi-Fi 断电重启后机身流量容易清零。MiFiBar 在本地按卡独立记账，支持设置月套餐额度、每月清零日和手动校准，同时汇总今日与本月用量。电脑离线期间若设备重启导致可能漏记，应用会给出轻量提醒，全程不改动路由器自身配置。
- **短信查看、发送与清理**：自动提取验证码并支持一键复制，支持存储容量预警、全部标为已读、批量清理已读短信（保留未读）和发送长短信。内置纯流量 eSIM 不支持发短信，F50 Pro 焕新版（`MU3353`）的短信收发目前暂不可用，需等待后续更新。
- **多卡切换与设备管理**：按机型自动识别实体卡与内置 eSIM 卡槽并支持快捷切卡，单卡机型会自动隐藏切卡页。支持查看在线设备、修改备注名与拉黑管理，并自动避开当前电脑防止误拉黑断网。
- **网关自动识别与应用内更新**：默认对接 `192.168.0.1`，改过局域网段也能从系统路由表自动识别，无需申请定位权限。支持应用内检查更新与一键升级、开机自启、断网自动隐藏图标、浅色与深色外观及自定义强调色。

## 下载与安装

### macOS

1. 下载 `MiFiBar-macOS-universal.dmg` 安装包。稳定版可从 [CNB 最新稳定版](https://cnb.cool/xxooioo/MiFiBar/-/releases/latest) 或 [GitHub 最新稳定版](https://github.com/xxooioo/MiFiBar/releases/latest) 获取，预发布版本见 [CNB 发行版列表](https://cnb.cool/xxooioo/MiFiBar/-/releases) 或 [GitHub Releases](https://github.com/xxooioo/MiFiBar/releases)，同页也提供 `.zip` 包供手动解压。
2. 双击打开 `.dmg` 镜像，将左侧 `MiFiBar.app` 拖入右侧 `Applications`（应用程序）文件夹后推出镜像。
3. 免费开源版未使用付费 Apple 开发者证书公证，首次打开会被系统拦截，任选以下一种方式放行即可：
   - **系统设置放行**：首次双击弹出无法验证开发者时先点 **完成**，再到 **系统设置 > 隐私与安全性** 底部点击 `MiFiBar` 旁的 **仍要打开**，验证密码或触控 ID 后即可启动。
   - **终端命令放行**：若提示文件已损坏，或希望直接移除下载隔离标记，在终端执行以下命令后再打开：

     ```bash
     xattr -cr /Applications/MiFiBar.app
     ```

### Windows

1. 下载 `MiFiBar-Windows-x64-setup.exe` 安装程序。稳定版可从 [CNB 最新稳定版](https://cnb.cool/xxooioo/MiFiBar/-/releases/latest) 或 [GitHub 最新稳定版](https://github.com/xxooioo/MiFiBar/releases/latest) 获取，预发布版本见 [CNB 发行版列表](https://cnb.cool/xxooioo/MiFiBar/-/releases) 或 [GitHub Releases](https://github.com/xxooioo/MiFiBar/releases)。
2. 双击运行安装，无需管理员权限，默认装在当前用户目录也支持自定义路径。首次打开若弹出 Windows SmartScreen 提示，点击 **更多信息 > 仍要运行** 即可。

### 后台密码说明

在大多数主力机型上，日常只读查看状态无需填写密码。需要执行发删短信、切卡、设备改名或拉黑，或是连接 F50 Pro 焕新版（`MU3353`）与 F40 / U25S 读取完整状态时，点右上角齿轮进设置页保存一次后台管理密码即可。密码只存在本机系统凭据库中，macOS 覆盖升级后若首次写操作弹出钥匙串确认框，选择 **始终允许** 即可。

## 实用指南

- [5G 随身 Wi-Fi 后台配置与避坑指南](guides/5G_MIFI_SETUP_GUIDE.md)：整理了常用后台配置、四大运营商 5G 锁频段与 APN 建议、`RSRP` / `SINR` / `QCI` 指标说明，以及慢速、上传断流和发烫的排查方法。

## 从源码构建

### macOS

macOS 端工程位于 `macos/` 目录，基于 Swift Package Manager 构建，无需安装体积庞大的完整 `Xcode.app`，只需安装 macOS Command Line Tools（需 Swift 6.0 / Command Line Tools 16 及以上版本）：

```bash
# 运行核心协议与流量账本单元测试
cd macos && swift test

# 编译并签名打包双架构通用应用（产物位于 macos/dist/MiFiBar.app）
cd macos && bash scripts/package_app.sh

# 生成定制高清背景的拖拽安装镜像（产物位于 macos/dist/MiFiBar.dmg）
cd macos && bash scripts/create_dmg.sh
```

### Windows

Windows 端工程位于 `windows/` 目录，基于 Rust（Tauri v2 + Win32 API）与 TypeScript（Vite）构建，需安装 Rust stable 工具链、Visual Studio C++ Build Tools、Node.js 22 及以上版本：

```bash
# 安装前端依赖并运行前端校验与构建
cd windows && npm ci && npm test && npm run build

# 运行核心协议、流量账本与宿主单元测试
cd windows && cargo test

# 打包 NSIS 安装程序
cd windows && npx tauri build --target x86_64-pc-windows-msvc --bundles nsis
```

## 免责声明与开源协议

本项目为个人独立开发的非官方开源工具，与中兴通讯（ZTE）无任何关联或背书关系。项目所有网络通信仅发生在你的电脑与局域网随身 Wi-Fi 网关之间（除非你在设置页手动点击检查更新或开启自动检查更新），不包含任何联网统计、遥测或第三方服务调用。

基于 [MIT License](LICENSE) 协议开源。

## 社区致谢

本项目认可并支持 [LINUX DO](https://linux.do/) 社区的开源分享精神，感谢社区为开发者提供技术交流与开源项目展示平台。
