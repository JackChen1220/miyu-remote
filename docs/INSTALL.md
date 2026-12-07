# 安装米语

米语是 MIT 开源项目。适合已有兼容小米遥控器、希望使用微信输入法语音识别的 Mac 用户。

## 系统与设备

| 项目 | 要求／验证范围 |
| --- | --- |
| macOS | 最低构建目标 14；真实语音验证为 Apple Silicon / macOS 26.6，其他版本需实测 |
| 遥控器 | 实测 VID/PID `2717:32B8`、Model `0001`；其他“小米蓝牙语音遥控器”不能仅凭名称判定兼容 |
| Apple Silicon | 有本地构建与真实语音验证 |
| Intel | 可以尝试按本机架构编译，尚无实机语音验证 |
| 构建工具 | Swift 6、Python 3、Xcode Command Line Tools |
| 运行依赖 | 微信输入法、BlackHole **2ch** |

## 首次安装

1. 安装[微信输入法](https://z.weixin.qq.com/)并启用它。设置语音快捷键为“长按 Fn”，允许它使用麦克风。
2. 安装 [BlackHole 官方 2ch 版](https://github.com/ExistentialAudio/BlackHole#installation-instructions)。已有 Homebrew 时可运行 `brew install blackhole-2ch`；若安装器要求重启，请完成重启。
3. 缺少编译工具时运行 `xcode-select --install`，安装后确认 `swift --version` 为 6 或更新版本。
4. 下载本项目源码后本机构建安装：

```bash
git clone https://github.com/JackChen1220/miyu-remote.git
cd miyu-remote
./install.sh
```

也可从 GitHub 的 Code → Download ZIP 下载、解压，在源码目录执行 `./install.sh`。

安装入口先检查依赖，在本机生成匹配架构的安装包，再打开 macOS 安装向导。请用普通登录账号运行，不要 `sudo ./install.sh`。安装器会按系统流程要求管理员批准；当前版本只支持安装时目标用户使用后台采集策略。

安装器退出后，脚本检查磁盘中的应用签名和本次构建哈希是否匹配，才打开 HCI 配置和米语。该检查仅证明匹配的应用已在磁盘上；后台批准和实际语音验收还需随后完成。

## 必须在系统完成的设置

1. 审核安装 `config/MiVoice-HCI.mobileconfig`：它启用系统级蓝牙实时诊断，无自动移除期限，保留正常 HCI 认证、不启用 HCI 文件追踪；不是 Apple 官方签名配置。详见 [隐私说明](../PRIVACY.md)。
2. 在米语“权限与设置”授予输入监控、辅助功能，按系统提示退出重开。
3. 在已安装米语的 GUI 点“启用免重复授权”，再在系统“登录项与扩展”批准后台服务。不要从临时构建路径或 CLI 登记服务。
4. 蓝牙连接兼容遥控器，选择与微信输入法一致的语音快捷键，启动控制。
5. 点击“输入测试”框，按住麦克风说话、松开等待文字、按确认模拟发送。测试成功后再用于其他应用。

应用位于 `/Applications/米语遥控器.app`。关窗后继续保留顶部菜单栏；退出会恢复本工具的设备映射和临时音频路由。

## 其他入口

```bash
./install.sh --check       # 只检查环境，不安装
./install.sh --build-only  # 只生成安装包，不打开窗口或修改系统
./install.sh --help
```

Release 中的二进制包标有架构，公开包不含维护者的个人偏好。当前只有 ad-hoc 签名，未有 Developer ID 签名和公证；不能承诺所有 Mac 下载后无提示运行。系统拦截预编译包时，请采用上述源码本机构建方式，不关闭 Gatekeeper 或其他系统保护。

## 升级与卸载

升级前先在旧版“权限与设置”移除后台服务并退出，再运行新版安装入口。应用、后台服务和策略的代码哈希必须匹配；不要仅替换一个二进制。

卸载时先停止控制、移除后台服务、退出米语，再运行 `outputs/免重复授权安装包/米语-卸载后台采集服务.pkg`。随后可将米语应用移到废纸篓，在系统设置移除米语 HCI 描述文件。微信输入法和 BlackHole 独立安装与卸载。

[迁移快捷键与另一台 Mac](MIGRATION.md) · [排查流程](ARCHITECTURE.md) · [已验证范围](VALIDATION.md)
