# 米语遥控器 · MiVoice

<img src="Resources/MiVoiceIcon.png" width="80" alt="米语图标">

按住小米遥控器的麦克风说话，松开后由微信输入法输入文字，按确认发送。Mac 原生菜单栏工具，当前版本 **0.4.2**。

## 安装

先安装[微信输入法](https://z.weixin.qq.com/)与 [BlackHole 2ch](https://github.com/ExistentialAudio/BlackHole#installation-instructions)，准备带 Swift 6 的 Command Line Tools 和 Python 3，然后：

```bash
git clone https://github.com/JackChen1220/miyu-remote.git
cd miyu-remote
./install.sh
```

脚本会检查环境、本机构建、打开 macOS 安装向导；首次系统权限由使用者在自己电脑确认。详细步骤见 [安装指南](docs/INSTALL.md)。[Release](https://github.com/JackChen1220/miyu-remote/releases/latest) 提供源码与标明架构的干净发布包。

本地构建目前仍是 ad-hoc 签名，未公证；预编译包不保证下载后无系统提示。米语使用系统级蓝牙诊断、输入监控和辅助功能，语音由微信输入法识别。安装前可阅读 [隐私说明](PRIVACY.md) 和 [安全说明](SECURITY.md)。

## 已支持的设备

实测小米经典款蓝牙语音遥控器：`VID:PID 2717:32B8`、Model `0001`、HW `2.2`、FW `2671`、SW `A.2.1.6`。蓝牙名称为“小米蓝牙语音遥控器”。其他型号尚未验证；名称相同不能证明语音协议相同。

## 使用方式

1. 蓝牙配对遥控器，安装微信输入法与 BlackHole 2ch。
2. 安装米语及 `config/MiVoice-HCI.mobileconfig`，完成首次系统批准，见 [安装指南](docs/INSTALL.md)。
3. 微信输入法和米语都选择“长按 Fn”语音快捷键，允许微信输入法使用麦克风。
4. 在米语中启动控制，点击目标输入框，按住麦克风键说话，松开等文字出现，按确认发送。

关闭窗口或 Cmd+W 后继续在顶部菜单栏运行。从菜单显示面板；选择“退出米语并恢复按键”才退出。

## 默认按键

| 按键 | 行为 |
| --- | --- |
| 麦克风 | 按住说话，松开输入 |
| 确认 | Return 发送，可改为 cmd+return 等 |
| Codex 中双击确认 | 0.45 秒内第二次点击，触发最新排队消息的“引导” |
| 返回短按 | 删除一字 |
| 返回长按 | 0.8 秒清空当前已识别的文字输入框，仅执行一次 |
| 录音或识别时返回 | 取消当前语音 |
| 菜单 | cmd+shift+p |
| 方向键 | 移动光标，支持长按连发 |
| 主页／电源 | 默认无动作 |
| 音量 | 系统原行为 |

确认键仅在文字稳定后生效，不预排队发送。双击引导只作用于前台 Codex 的同一窗口、最新且可用的唯一排队动作；禁用或无法确定时不点击，也不补发 Return。

F5 映射只接管匹配的遥控器，避免白闪和提示音；停止控制或退出后恢复本工具的映射。默认仅在语音期间切换系统输入到 BlackHole，识别结束恢复。微信输入法若单独指定麦克风，应选择 BlackHole 2ch 或系统默认。

## 工作原理与授权

```mermaid
flowchart LR
    R[小米遥控器] -->|蓝牙 mSBC| H[HCI 后台服务]
    H --> D[米语解码为 PCM]
    D --> B[BlackHole 2ch]
    B --> W[微信输入法语音识别]
    W --> C[当前光标位置]
    R -->|确认键| S[发送快捷键]
```

- 系统 HCI 配置没有自动移除期限，保留正常认证；已在首台 Mac 移除 Apple 三天配置后独立取音成功。
- `SMAppService.daemon` 提供受限后台采集。安装与首次启用需系统批准；已验证同机退出重开免再次输入密码。
- 服务仅允许安装时目标用户及匹配应用代码哈希连接，应用也核验服务哈希。不修改 AuthorizationDB，不启用 `HCISkipAuth`。
- 使用了 macOS 私有蓝牙诊断接口。跨系统版本、跨三天、整机重启和休眠唤醒仍需分别验证，不能据此承诺永久免维护。

运行时不保存录音或转写历史。识别由微信输入法按其服务设置处理；本地仅保存状态、计数和按键映射恢复信息。详见 [实现流程](docs/ARCHITECTURE.md)。

## 构建与安装

macOS 14+，Swift 6 / Xcode Command Line Tools，Python 3。无外部 Swift 包依赖；打包默认使用构建电脑的 CPU 架构。

```bash
./script/preflight.sh
swift test
python3 -m unittest discover -s Tests/PackagingTests -v
./script/build_and_run.sh package
```

安装包输出到 `outputs/免重复授权安装包/`。`package` 不停止运行中的应用，也不执行系统安装。安装时绑定目标 Mac 当前登录用户，避免把构建机器的 UID 带到另一台电脑。

本地构建采用 ad-hoc 签名，未做 Developer ID 签名或公证。跨电脑推荐从源码本机构建安装。系统权限、后台服务批准和蓝牙配对须在目标 Mac 完成，不能复制旧机授权文件。

- [安装与升级](docs/INSTALL.md)
- [另一台 Mac 安装与迁移](docs/MIGRATION.md)
- [给 Mac mini 上 Codex 的安装任务](docs/MINI_CODEX_PROMPT.md)
- [实现与排查流程](docs/ARCHITECTURE.md)
- [版本与验证范围](docs/VALIDATION.md)

## 参考与许可

mSBC 解码基于 [mac20777/vibecoding-voice](https://github.com/mac20777/vibecoding-voice)（MIT），PacketLogger 解析参考 [DaviBaum/iRemote-A2854](https://github.com/DaviBaum/iRemote-A2854)（MIT）。输入法桥接思路参考 [zfdang/remote-buddy](https://github.com/zfdang/remote-buddy)。SayAll 用于界面分区与后台服务方向参考，未并入其源码。

本项目 MIT；来源许可见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。BlackHole 和微信输入法需单独从各自官方来源安装，不包含在米语安装包中。
