# 参与开发

先阅读 [架构](docs/ARCHITECTURE.md)、[安全说明](SECURITY.md) 与 [隐私说明](PRIVACY.md)。当前没有外部 Swift 包依赖。

```bash
swift test
python3 -m unittest discover -s Tests/PackagingTests -v
./install.sh --build-only
python3 script/privacy_audit.py --history
```

代码提交应保留目标设备隔离、正常系统授权、双向代码哈希校验和按键／音频恢复行为。不要为适配系统而扩大到任意客户端，不使用管理员密码自动填充或修改 AuthorizationDB。

新增型号时附设备 VID/PID、型号与固件、系统版本、按键与语音的真实验证结果；不要仅靠蓝牙名称扩展兼容列表。私人抓包不随 PR 提交，新增夹具应为可公开的合成或许可明确的数据。

发布前提交源码、构建匹配的安装包，再运行 `python3 script/make_migration_bundle.py`。默认产物可用于公开发布；只有用户主动私下迁移时才使用 `--include-preferences`。最后用隐私检查扫描实际 ZIP／PKG；安装后的 root 策略和 TCC 文件不能进入仓库。
