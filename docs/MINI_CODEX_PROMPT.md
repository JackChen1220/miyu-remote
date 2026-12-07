# 复制以下任务给 Mac mini 上的 Codex

请在这台 Mac mini 上安装“米语遥控器”。我授权你检查环境、读取迁移包／项目、构建、运行测试并准备和打开安装包；系统密码、描述文件、输入监控、辅助功能和后台项目批准由我在系统窗口完成，不向聊天提供密码。

项目为私有仓库 https://github.com/JackChen1220/miyu-remote 。若当前目录已有从 AirDrop 解压的迁移包，优先解压其中“米语遥控器-完整源码.zip”到我自己的项目目录并使用。否则通过这台电脑已配置的 GitHub 登录获取；没有认证时让我从登录后的 GitHub 下载 ZIP，不复制另一台 Mac 的 SSH 私钥。

请先读项目 README.md、docs/MIGRATION.md、docs/ARCHITECTURE.md 与适用的 AGENTS.md，然后完成：

1. 检查 macOS、CPU 架构、Swift 6 / Command Line Tools、Python 3、微信输入法和 BlackHole 2ch。缺少的软件从官方来源准备安装。优先在 Mini 本机构建，不把 arm64 包装到 Intel 上；不复制旧机的 TCC、HCI 策略、蓝牙配对和映射恢复日志。
2. 运行 script/preflight.sh、swift test、Python 打包测试，再用 script/build_and_run.sh package 构建匹配当前用户／架构的安装包。这一步不会自动安装或退出正在运行的米语。
3. 如已有旧版，先让我在旧版 GUI 移除后台服务并退出，再打开新版安装包。安装路径为 /Applications/米语遥控器.app；首次安装需在当前准备使用米语的登录用户中完成。
4. 引导我安装 config/MiVoice-HCI.mobileconfig、授予输入监控和辅助功能，并从已安装米语 GUI 的“启用免重复授权”登记服务、在系统登录项中批准。不得用临时路径或 CLI 登记，不改 AuthorizationDB、不启用 HCISkipAuth、不关闭 Gatekeeper 等系统保护。
5. 若迁移包有米语偏好设置.json，在米语退出时使用 script/preferences.py import 导入；将微信输入法语音快捷键设为与米语一致，麦克风选择 BlackHole 2ch 或系统默认。
6. 提醒我先在原电脑停止米语、断开同一只遥控器，再在 Mini 蓝牙重新配对。不要假设遥控器支持同时连接两台电脑。
7. 启动控制后读取 Mini 本地 diagnostics.json 的新状态，确认 privileged_helper、capture_ready=true、mapped_services=1，再让我在本地测试框按住麦克风说话、松开等文字、确认模拟发送。随后测试删除、长按清空、只留菜单栏和退出重开免密码。不要把旧日志计数当作本次成功，也不要在运行中的 GUI 旁额外启动 --verify-transport。
8. 输出实际已验证结果和仍需人工完成的项；Mini 未成功说话前不要宣称迁移完成。重启、休眠和三天后的验证另记，失败先保留诊断信息，不自动扩大权限。
