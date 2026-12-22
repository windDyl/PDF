# PDF Studio Windows

目标：以根目录 Sources/ 的 macOS PDF Studio 实现和 Tests/ 的验收行为为基准。使用 PySide6 + PyMuPDF，实现 Windows 原生桌面窗口、PDF 文件编辑、批注、页面管理、OCR 和离线保存。所有文档处理本地完成；OCR 语言文件在构建时下载。

## 构建 Windows x64

在 Windows 11/10 x64 中安装 Python 3.12，进入本目录执行 PowerShell 脚本 `build.ps1`（或逐条执行脚本中的命令）。构建输出 `dist/PDFStudio.exe`。完整构建由仓库的 GitHub Actions Windows runner 验证。

## 验收边界

这是一份正在逐项对照 macOS 的移植源码。在 Windows 真机和成品 exe 完成测试以前，不应宣称像素级或功能全量等价。尤其需要验证原文复杂字体/多行编辑、任意角度水印、手写签名与画笔拖拽、旋转页面坐标、加密保存、深度回归和长文档性能。

依赖及分发须遵守 PySide6、PyMuPDF、Tesseract 等各自许可证。不要将用户文档、构建缓存、私人数据和本地配置加入仓库。
