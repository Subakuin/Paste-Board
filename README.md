# Paste Board

适用于 macOS 的菜单栏剪贴板工具，可保存文本、富文本和图片历史，并设置历史记录条数。

## 安装和使用

从 [GitHub Releases](https://github.com/Subakuin/Paste-Board/releases/latest) 下载 ZIP，解压后将 Paste Board.app 拖入「应用程序」。1.4 版下载包适用于搭载 Apple 芯片且运行 macOS 14 或更高版本的 Mac。

1. 在目标应用中点选输入位置，按 ⌘⇧V 打开剪贴板历史。
2. 用方向键选择记录后按回车，或按 1–9 直接选择对应记录。粘贴图片时，目标应用需要支持图片输入。
3. 首次使用自动粘贴时，在「系统设置 → 隐私与安全性 → 辅助功能」中允许 Paste Board。按 Esc 可关闭历史面板。

## 从源码构建

在 macOS 上安装 Xcode 命令行工具，在仓库根目录运行 `./build.sh`。脚本按本机处理器架构编译，并在当前目录生成 Paste Board.app。默认使用临时签名，可通过环境变量 `PASTE_BOARD_SIGNING_IDENTITY` 指定签名身份。
