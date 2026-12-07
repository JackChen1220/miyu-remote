# 在另一台 Mac / Mac mini 安装米语

推荐把迁移包通过 AirDrop 发送到 Mac mini，解压后让那台电脑上的 Codex 按 `给Macmini上Codex的安装任务.md` 操作。也可以从 GitHub 下载公开源码，在目标 Mac 按 [安装指南](INSTALL.md) 安装；同一 Codex 账号本身不代表有远程执行权限。

## 1. 准备目标电脑

- macOS 14+。目前真实使用验证环境是 Apple Silicon / macOS 26.6；其他系统版本需要实测 HCI 接口。
- 安装[微信输入法](https://z.weixin.qq.com/)，启用其语音输入、授予麦克风权限，语音快捷键设为“长按 Fn”。
- 从 [BlackHole 官方项目](https://github.com/ExistentialAudio/BlackHole#installation-instructions)安装 **2ch** 版；若提示重启，按提示完成。有 Homebrew 时可用 `brew install blackhole-2ch`。
- 从源码构建还需带 Swift 6 的 Xcode Command Line Tools 和 Python 3。缺少时运行 `xcode-select --install`，按系统提示安装后再检查 `swift --version`。

无需复制旧电脑的 PacketLogger、抓包文件、Apple 三天配置、TCC 权限数据库或后台策略。运行时使用系统蓝牙采集服务，无需启动 PacketLogger 窗口。

## 2. 构建或选择安装包

**推荐：源码本机构建。** Apple Silicon 和 Intel 都先按本机架构构建，Intel 运行效果尚未实测。

```bash
./script/preflight.sh
swift test
python3 -m unittest discover -s Tests/PackagingTests -v
./script/build_and_run.sh package
open 'outputs/免重复授权安装包/米语-免重复授权安装.pkg'
```

arm64 发布包另附 `Apple-Silicon安装包/`，仅供 M 系列 Mac 使用。它采用本地 ad-hoc 签名，未公证；若系统拦截，优先在 Mini 从源码构建，不关闭 Gatekeeper 等系统保护。Intel 不使用该二进制包。

安装包将应用放到 `/Applications/米语遥控器.app`，在安装时绑定 Mini 当前登录用户，设置 root 所有的受限策略。请在准备使用米语的账号内安装，暂不支持多个本地账号同时共享后台策略。升级前先在旧应用“权限与设置”移除后台服务、退出应用，再安装匹配的新包。

## 3. 首次系统配置

1. 打开 `config/MiVoice-HCI.mobileconfig`，在系统设置的描述文件／设备管理页审核并安装“米语 HCI 实时采集”。这是独立生成的实验配置，未获 Apple 签名，没有自动移除期限，会启用系统蓝牙实时诊断；不再使用时可手动移除。
2. 从 `/Applications` 打开米语，在“权限与设置”授予 **输入监控、辅助功能**，按系统提示重开。
3. 在该页面点 **启用免重复授权**，在系统“登录项与扩展”批准米语后台服务。系统可能要求 Touch ID／密码，这是首次安装和批准。
4. 回到“连接与语音”，确认快捷键与微信输入法一致，点“启动控制”。

服务启用必须使用已安装应用的 GUI 按钮，避免用临时构建路径或 CLI 登记。以后正常重开应使用已批准的后台服务；服务被停用、签名不匹配或系统策略变化时可能重新要求授权。

## 4. 将同一只遥控器移到 Mini

先在原 Mac 的米语中停止控制，并断开这只遥控器的蓝牙连接。然后让遥控器进入配对模式，在 Mini 的蓝牙设置连接“小米蓝牙语音遥控器”。若无法切换，按设备原有的重新配对流程操作。

本项目没有验证这只遥控器支持同时连接两台电脑。蓝牙配对、输入监控和辅助功能授权不能随迁移包转移；将来切回原 Mac 时，也需确认蓝牙实际连接在哪台电脑。

## 5. 迁移快捷键（可选）

公开发布包默认不带个人设置；若用户自行导出了 `米语偏好设置.json`，它仅包含快捷键、语音触发键和自动切换输入选项。先退出 Mini 的米语，再在源码目录执行：

```bash
python3 script/preferences.py import '/实际路径/米语偏好设置.json'
```

可在原 Mac 导出后私下传输：

```bash
python3 script/preferences.py export '米语偏好设置.json'
```

不会导出设备编号、按键恢复日志、原麦克风 UID、系统权限、密码、录音或识别历史。

## 6. 验收

1. 点“启动控制”，状态显示就绪；在“输入测试”输入框按住麦克风说一句话，松开后文字出现，按确认在模拟发送区看到内容。
2. 返回短按删除一字，长按约 0.8 秒清空测试框；麦克风键没有白闪和提示音。
3. 关闭面板，只留顶部米语菜单，再向普通输入框说话。
4. 完全退出并重开，启动控制不再要求密码。`~/Library/Application Support/MiVoice/diagnostics.json` 应显示 `capture_backend: privileged_helper`、`capture_ready: true`、`mapped_services: 1`。
5. 重启、休眠唤醒、超过三天后各复测一次，记录目标系统版本和结果。

不要在米语控制运行时额外执行 `--verify-transport`，它会建立新采集连接并替换现有会话。Codex 双击确认请用明确的测试消息验证，它会实际执行“引导”。

## 移除或回退

先停止控制，在应用内移除后台服务并退出，再运行 `米语-卸载后台采集服务.pkg`。需要完全卸载时移走应用、在系统设置移除米语 HCI 描述文件。卸载包不删除应用、微信输入法或 BlackHole；也不修改其他后台服务。

若 Mini 的系统不支持本项目 HCI 路径，保留现场错误信息并停止控制，不自动改写 AuthorizationDB、不关闭系统保护、不套用第一台 Mac 的授权文件。
