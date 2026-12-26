# 安装 Baylet

[English](installation.en.md) · [使用指南](guide.md) · [返回首页](../README.md)

适用于 macOS 26 及以上版本。通用版包含 Apple 芯片与 Intel 版本，运行无需 Xcode、开发者命令行工具或 Python。

1. 从[发布页](https://github.com/FIERsity/Baylet/releases/latest)下载名称中带有 universal 的 DMG 或 ZIP。
2. 若旧版正在运行，从菜单栏退出 Baylet。打开 DMG，把 Baylet 拖入「应用程序」后推出镜像。使用 ZIP 时，解压后把应用移到「应用程序」。
3. 从「应用程序」打开 Baylet。原有的暂存记录和停靠设置会保留。

## 首次打开

当前版本采用临时签名，未使用 Apple Developer ID 签名，也未通过 Apple 公证。macOS 的默认分发验证会拦截从网络下载的应用。GitHub 已验证提交中的校验清单用于核对下载内容，与 Apple 的分发签名相互独立。

在发布页打开对应版本的校验清单。在终端输入 <code>shasum -a 256 </code>，留一个空格，将下载的 DMG 或 ZIP 拖到窗口中，再按回车。对比同名文件的完整 SHA-256 值。

如果 macOS 提示无法验证开发者，核对来源和校验值并确认信任后，可以按照 [Apple 的说明](https://support.apple.com/zh-cn/102445)，在尝试启动后前往「系统设置」→「隐私与安全性」→「仍要打开」。如果文件损坏、校验值不符或系统报告恶意软件，请停止安装。

## Apple 芯片

通用版默认使用原生 arm64 代码。若曾用 Intel 模式运行并看到系统兼容性提醒，在访达中查看应用的「显示简介」。若有「使用 Rosetta 打开」选项，请保持关闭。详见 [Apple 的 Rosetta 说明](https://support.apple.com/zh-cn/102527)。
