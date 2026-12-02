# 图表渲染静态资源（vendor）

本目录下的文件是第三方开源产物，原样随 App 打包，**不要手工修改**（升级时整体替换）。
后台无头 WebView（`lib/ui/notes/diagram_web_engine.dart`）通过 `InAppLocalhostServer`
从 Flutter asset 直接托管这些文件，Flutter 侧再把生成的 SVG 交给
`full_svg_flutter` 绘制。

| 文件 | 来源 | 版本 / 说明 | 许可证 |
| --- | --- | --- | --- |
| `render.html` | 本仓库自写 | 无头渲染页：注入 `PieNoteDiagrams.render(id, kind, code, dark)`，结果经 `pieNoteResult` 回传 Dart | 本仓库许可证 |
| `tikzjax.js` | [artisticat1/obsidian-tikzjax](https://github.com/artisticat1/obsidian-tikzjax) 的 `tikzjax.js` | TeX 引擎 + dvi2html 编译为 WASM 的单文件包（约 6.8 MB），由 [kisonecat/tikzjax](https://github.com/kisonecat/tikzjax) 构建 | GPL-3.0 或 LPPL-1.3c（上游 `package.json`） |
| `fonts.css` | 同上仓库的 `styles.css` | 140 个 Computer Modern / Bakoma TTF 的 `@font-face`（base64），供 SVG `<text>` 使用 | 字体随 TeX 发行版分发，见上游 |
| `wavedrom.min.js` | [wavedrom/wavedrom](https://github.com/wavedrom/wavedrom) | 3.5.0 | MIT |
| `skin-default.js` / `skin-dark.js` | 同上 | WaveDrom 3.5.0 皮肤（浅色 / 深色） | MIT |
| `json5.min.js` | [json5/json5](https://github.com/json5/json5) | 2.2.3，用于安全解析 WaveDrom 的 JSON5 源码（不执行用户 JS） | MIT |

许可证全文见 `licenses/`。

## 已知边界

- TikZJax 的 TeX 引擎是完整 LaTeX 的 WASM 构建，首次编译需要下载 / 初始化数 MB
  的脚本，明显慢于 WaveDrom；因此有磁盘哈希缓存（`DiagramSvgCache`）。
- TikZ 输出是带 `<text>` 的 SVG，字体通过 `fonts.css` 的 base64 `@font-face`
  注入；Flutter 侧必须用支持 `<text>` / `@font-face` 的 `full_svg_flutter`，
  不能用 `flutter_svg`（不支持文本）。
- WaveDrom 的源码按 JSON5 解析，不 `eval`，避免笔记内容在 WebView 里执行任意 JS。
