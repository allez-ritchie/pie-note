# PieNote

PieNote 是一个 **Markdown 笔记客户端**（Android + Linux/Windows 桌面），界面与交互参考 Obsidian，
数据完全来自你**离线部署的 [Open Notebook](https://github.com/lfnovo/open-notebook)** 后端。

- 首次启动填写后端 Base URL（如 `http://192.168.31.24:5055`）与访问密码，通过校验后即可使用；
- 笔记本 = 文件夹，笔记 = Markdown 文件，支持浏览、新建、编辑、删除、搜索；
- 编辑器提供 **实时预览 / 源码 / 阅读** 三种视图，默认「实时预览」：正文以渲染态呈现，
  点按任意段落，该段就地变成不带边框的 Markdown 源码编辑（参考 Obsidian Live Preview），
  点按别处即自动收起、恢复渲染；光标在段首按 `Backspace` 会删掉段前空行、把上一段接过来
  （光标落在上一行行尾并展开该段源码），与普通文本编辑器一致；
- 标题上方留白参考 Obsidian（越大的标题越松），正文分节更清晰；
- 笔记名（标题 + 保存状态行）**不常驻**：它和正文在同一个滚动区里，滚动时一起滚出视口；
- 代码块按**语法高亮**（关键字、字符串、数字、注释、类型、函数名各自配色，浅色/深色各一套，
  均通过 WCAG AA 对比度校验），右上角显示语言（`python` / `cpp` / `sh`，没写语言时显示 `text`），
  点右上角按钮复制代码；阅读 / 对话 / 来源等只读场景点整块也复制；
  所有代码块等宽（铺满正文宽度），不随最长一行收缩；
- 保存成功的提示是**顶部半透明小横幅**（不拦截点击、自动消失），不会遮住底部编辑区；
- 任务列表 `- [ ]` 在实时预览与阅读视图中可直接点击勾选，立即改写正文；
- Markdown 快捷工具条、`[[双链]]` 跳转与未保存拦截；
- **大纲视图**：按标题（`#` ~ `######`）自动生成大纲，宽窗口是右侧侧栏、窄窗口是底部面板；
  点任意标题即可在实时预览 / 源码 / 阅读三视图里跳转，并高亮当前所在标题；
  有子标题的条目带「›」折叠箭头（展开时朝下），标题栏的「全部折叠 / 全部展开」只有图标；
- **多标签页工作区**：笔记本、搜索、设置与每篇笔记都是标签页，可并行打开多篇笔记；
  桌面端是侧边导航 + 顶部标签条（`×` / 中键关闭、右键批量关闭、`Ctrl/Cmd + W` 关闭、
  `+T` 新建、`+Tab` 循环、`+1..9` 跳转），手机端是底部悬浮胶囊工具栏 + 多标签总览
  （上划自动隐藏、下划显示、点按停下不回显）；
- **查找与替换**：笔记编辑页可按 `Ctrl/Cmd + F` 或点标题栏的放大镜打开，
  全部匹配在源码里铺底色、`上一个 / 下一个` 循环跳转；替换默认**不动围栏代码块**，
  有代码块内命中时会显示处数，用户勾选「代码块内也替换」后才连代码一起替换；
- **横竖屏 / 桌面窗口自适应**：手机竖屏单栏 + 悬浮工具栏，横屏与桌面窗口自动切侧边导航，
  宽窗口下笔记本与笔记并排、阅读视图左右分栏，编辑器支持 `Ctrl/Cmd + S` 保存；
- **来源（Sources）**：为笔记本添加网页链接 / 本地文件 / 纯文本来源，
  后端异步抽取正文、生成洞见与向量索引，客户端轮询处理状态并可查看正文与洞见；
- **与笔记本对话**：基于来源与笔记构建上下文，把问题交给后端 LLM 回答；
  支持多会话、上下文逐项勾选（不进 / 仅洞见 / 全文）、按会话选择模型、AI 回答一键存为笔记；
- 图片链接暂不处理（预览中以占位符展示，不发起图片请求）。

## 功能

| 模块 | 说明 |
| --- | --- |
| 首次配置 | 后端地址 + 密码，连接测试通过才能进入；密码保存在 Android Keystore |
| 笔记本 | 列表 / 新建 / 重命名 / 归档 / 删除（级联删除笔记）；宽窗口双栏时左栏宽度可拖拽调整 |
| 笔记 | 按笔记本浏览、「全部笔记」聚合、客户端筛选、按更新时间/创建时间/标题排序 |
| 编辑器 | 实时预览 / 源码 / 阅读三视图、Markdown 工具条（多行选区逐行加/去行前缀）、字数统计、保存状态、未保存离开确认、删除 |
| 查找替换 | 正文 Markdown 查找与替换：命中铺底色、上下循环跳转、单处替换 / 全部替换、区分大小写；默认跳过围栏代码块，存在代码块内命中时明确提示，并可用开关决定是否一并替换 |
| 实时预览 | 渲染态直接编辑：点按段落，该段就地变成无边框源码输入框（只剩源码本身），支持工具条；点按别处自动收起；桌面端按住左键向上/向下拖出输入框可跨多个段落连续选中 Markdown 源码 |
| 阅读预览 | 标题/代码块/表格/引用/列表渲染；`[[双链]]` 点击跳转；外链交给系统浏览器；任务复选框可勾选；代码块可点按复制；正文可跨段落、跨小节连续选择并一次复制 |
| 代码块 | 围栏代码块按语法高亮（40 余种常用语言，未收录的语言与纯文本退回单色），等宽铺满正文，右上角显示语言角标；点角标（或只读场景点整块）复制代码，角标就地变「已复制」；横向滚动看超长行 |
| LaTeX 公式 | 行内 `$...$` 与块级 `$$...$$` 就地排版成公式（`flutter_math_fork`，纯 Dart，不联网）；` ```math ` / ` ```latex ` 代码块按块级公式渲染，带语言角标与复制按钮；解析失败保留源码并说明原因 |
| TikZ / WaveDrom 图表 | ` ```tikz ` 用 TikZJax（TeX → WASM → SVG）编译，` ```wavedrom ` 用 WaveDrom 画数字时序图；两者在一个不可见的 WebView 里串行编译（Linux 上是独立的 worker 子进程），产物做内存 + 磁盘缓存（同一源码 + 主题只编译一次），浅色/深色主题自动跟随，可「查看大图」缩放，失败退回源码 + 原因 |
| 大纲 | 按 ATX 标题生成层级大纲（跳过代码块）；点标题在三种视图里跳转，编辑时跟随光标、阅读时跟随滚动高亮当前标题；有子标题的条目可单独折叠（箭头随状态旋转），标题栏的图标按钮可一键「全部折叠 / 全部展开」；宽 ≥ 1080 为右侧侧栏（侧栏宽度可拖拽调整、双击恢复默认），否则为底部面板 |
| 搜索 | 调用后端 `/api/search`，支持文本 / 语义检索、按笔记本限定范围、防抖搜索 |
| 来源 | 列表 + 处理状态胶囊（自动轮询）、添加链接/文本/文件来源、正文与洞见详情、重命名/删除/失败重试、可选向量化 |
| 对话 | 会话新建/切换/重命名/删除、上下文勾选与 token 预估、模型覆盖、Markdown 回答、复制 / 保存为笔记、失败可重试 |
| 设置 | 后端连接信息与连通性测试、修改后端、主题（跟随系统/浅色/深色）、清除配置 |
| 多标签 | 标签页状态集中在 `lib/state/workspace.dart`；同一篇笔记只会有一个标签页；关闭前统一确认未保存修改；标签页内容 `IndexedStack` 保活（草稿、滚动位置、搜索词都不丢） |
| 响应式 | 断点驱动：侧边导航 + 顶部标签条（宽 ≥ 720）、列表双栏（宽 ≥ 840 且高 ≥ 480）、编辑器分栏（宽 ≥ 900 且高 ≥ 420）；窄屏为悬浮胶囊工具栏 + 标签总览 |
| 桌面端 | Linux / Windows 原生窗口（默认 1180×820、最小 420×560），同一套 Flutter 代码 |

## 技术栈

- Flutter（Dart 3.11+）/ Material 3
- `flutter_riverpod` 2.6 状态管理（`AsyncNotifier` / `AsyncValue` 三态）
- `http` 网络请求，统一 Bearer 鉴权与错误映射
- `flutter_secure_storage`（Android Keystore / Linux 系统密钥环 / Windows 凭据管理器）保存密码，`shared_preferences` 保存地址与主题
- `flutter_markdown_plus` 渲染 Markdown，`url_launcher` 打开外链，`file_selector` 选择本地文件作为来源
- `flutter_math_fork` 排版 LaTeX 公式（纯 Dart，不依赖 WebView / 网络）
- `flutter_inappwebview` 提供常驻无头 WebView 编译 TikZ / WaveDrom（Android / Windows），
  Linux 由 `linux/diagram_worker/` 的子进程 + 系统 WebKitGTK 承担，`full_svg_flutter` 渲染
  产物 SVG（含 `<text>` 与 `@font-face`，官方 `flutter_svg` 不支持文本），
  `crypto` 生成缓存键、`path_provider` + `path` 落磁盘缓存

## 后端 API 约定

后端接口以运行实例的 `/openapi.json` 与 `/docs` 为准。客户端用到的关键点：

- 鉴权：所有业务接口带请求头 `Authorization: Bearer <OPEN_NOTEBOOK_PASSWORD>`；
  `/api/auth/status` 无需鉴权，用于探测是否启用密码。
- 笔记本：`GET/POST /api/notebooks`、`GET/PUT/DELETE /api/notebooks/{id}`。
- 笔记：`GET /api/notes?notebook_id=...`、`GET/POST/PUT/DELETE /api/notes/{id}`。
- 搜索：`POST /api/search`，返回 `{results, total_count, search_type}`，`results` 元素为宽松解析的 object。
- 来源：`GET/POST /api/sources`（创建走 **multipart/form-data**）、`GET/DELETE /api/sources/{id}`、
  `POST /api/sources/{id}/retry`、`GET /api/sources/{id}/status`（异步处理轮询）、
  `GET /api/sources/{id}/insights`；`POST /api/notebooks/{nid}/sources/{sid}` 关联到笔记本。
- 对话：`GET/POST /api/chat/sessions`、`GET/PUT/DELETE /api/chat/sessions/{id}`、
  `POST /api/chat/context`（按 `context_config` 构建上下文）、`POST /api/chat/execute`
  （同步返回完整消息列表）；`GET /api/models` / `/api/models/defaults` 提供模型选项。
  **所有 LLM 调用都在后端完成**，客户端只透传 `model_override`（`model:<id>`）。

完整约定与坑点（id 前缀、UTC 时间格式、可空字段等）见 [AGENTS.md](AGENTS.md)。

## 构建与运行

环境：Flutter 3.4x、Android SDK 36、JDK 21；
Linux 桌面端另需 clang / cmake / ninja / GTK3 / libsecret-1-dev，Windows 桌面端需 Visual Studio 2022
的「使用 C++ 的桌面开发」工作负载（MSVC + Windows SDK）。

### Android

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
# 产物：build/app/outputs/flutter-apk/app-debug.apk
```

安装到模拟器/真机：

```bash
adb install -r build/app/outputs/flutter-apk/app-debug.apk
# 若后端在本机，先把 5055 端口映射进模拟器：
adb reverse tcp:5055 tcp:5055
```

App 内填写 Base URL（模拟器可用 `http://127.0.0.1:5055`，局域网真机用 `http://<后端IP>:5055`）
和密码 `docker exec open-notebook printenv OPEN_NOTEBOOK_PASSWORD`，点击「测试连接」→「保存并进入」。

### Linux 桌面端

编译期需要 `libsecret-1` 的开发文件（运行期用系统密钥环保存密码）：

```bash
# 有 root：sudo apt install libsecret-1-dev（Fedora: libsecret-devel / Arch: libsecret）
# 无 root：自动解包到 .desktop-deps/（已忽略，不改动系统目录）
scripts/setup_linux_deps.sh --local

eval "$(scripts/setup_linux_deps.sh --print-env)"
flutter build linux --release
# 产物：build/linux/x64/release/bundle/pie_note（整个 bundle/ 目录可直接分发）
./build/linux/x64/release/bundle/pie_note
```

- `setup_linux_deps.sh` 还会生成 clang 工具链 shim：Flutter 的 native assets 编译要求
  `clang++` 同目录下有 `ld.lld` / `ld`，Ubuntu 的 clang-18 默认不带 lld，不补会直接构建失败。
- 桌面端若没有运行中的 Secret Service（如精简的窗口管理器/远程会话），保存配置会提示
  「无法写入系统密钥环（libsecret）」并保持未保存状态，**不会**把密码写到明文存储。
- **自带 fontconfig**：程序会把 `FONTCONFIG_FILE` 指向包内的 `assets/fonts/fonts.conf`。
  原因是 Ubuntu 的 `language-selector-common` 在 `/etc/fonts/conf.d/56-language-selector-prefer.conf`
  与 `64-language-selector-cjk-prefer.conf` 里往通用字体族的 prefer 表塞进一百多个 family，
  Flutter 要为每个「字体族 + 字重」组合枚举一遍候选（实测约 650 ms/组合），
  首屏几个组合叠加后窗口要 **3.1 秒**才出现；自带配置只精简别名规则、字体目录一个不少，
  实测启动 **0.45 秒**，中文/等宽/粗体渲染不变。
  想用回系统原始配置：`PIENOTE_SYSTEM_FONTCONFIG=1 ./pie_note`，
  或自己指定 `FONTCONFIG_FILE=/etc/fonts/fonts.conf`（两者都会让内置配置不生效）。
  另外启动画面先画一帧**不含文字**的纯色块，让窗口尽早映射出来，
  避免用户对着空白桌面等字体初始化。

### Windows 桌面端

需要 Visual Studio 2022 的「使用 C++ 的桌面开发」工作负载（MSVC v143 + Windows 10/11 SDK），
`flutter doctor -v` 里 Visual Studio 一项为 ✓ 即可；密码走系统凭据管理器，无需额外开发包。

```powershell
pwsh -File scripts/build_windows.ps1              # release 构建
pwsh -File scripts/build_windows.ps1 -DebugBuild   # debug 构建
pwsh -File scripts/build_windows.ps1 -Bundle       # 额外归档 dist/pie-note-windows-x64-<mode>.zip
# 产物：build/windows/x64/runner/Release/pie_note.exe
# 分发时要连同同目录的 data/、flutter_windows.dll 与各插件 dll 一起打包
```

- 窗口标题 `PieNote`、默认 1180×820、最小 420×560，与 Linux 端保持一致；
- runner 的 C++ 源码含中文注释，`windows/runner/CMakeLists.txt` 里的 `/utf-8` 编译选项不能删，
  否则 MSVC 在中文代码页下会因 C4819 被 `/WX` 拦成编译错误。

## 目录结构

```
lib/
├── app.dart                 # 根组件：主题 + 配置门禁
├── main.dart                # 入口
├── data/                    # 模型、HTTP 客户端、配置存储、业务仓库
├── state/providers.dart     # Riverpod providers
└── ui/
    ├── setup/               # 首次配置页
    ├── home/                # 多标签工作区外壳（标签条 / 悬浮工具栏 / 标签总览 / 导航入口）
    ├── notebooks/           # 笔记本列表、笔记列表
    ├── notes/               # 编辑器三视图、实时预览、大纲、Markdown 预览/分块/任务勾选
    │                        #   公式（markdown_math.dart）、Mermaid、TikZ / WaveDrom 图表
    │                        #   （diagram*.dart + markdown_diagram_block.dart）、查找替换
    │                        #   （note_find_replace*.dart）
    ├── search/              # 搜索
    ├── sources/             # 来源：列表 / 添加（链接·文本·文件）/ 详情与洞见
    ├── chat/                # 与笔记本对话：会话、上下文、模型、消息流
    ├── settings/            # 设置
    ├── common/              # 通用文案/组件/跳转/格式化
    └── theme/               # Material 3 主题
assets/
├── diagrams/               # TikZ / WaveDrom 的离线运行时：TikZJax、WaveDrom、JSON5、
│                           #   Computer Modern 字体（@font-face）、render.html 与许可说明
├── fonts/                  # 导出 PDF 的内置字体子集 + Linux 用的精简 fonts.conf
└── branding/               # 应用图标（SVG 为设计源）
linux/
├── runner/                 # GTK 壳（窗口、启动时指向自带 fontconfig）
└── diagram_worker/         # TikZ / WaveDrom 的 WebKitGTK worker（见已知边界）
```

## 响应式与桌面端

页面不读 `MediaQuery.orientation`，一律按可用**宽高**分支（`lib/ui/common/layout.dart`）：

| 断点 | 条件 | 行为 |
| --- | --- | --- |
| 侧边导航 + 标签条 | 宽 ≥ 720 | `NavigationRail` + 顶部标签条 |
| 列表双栏 | 宽 ≥ 840 且高 ≥ 480 | 笔记本（左）+ 笔记（右），点击不跳页；左栏宽度可拖拽调整 |
| 编辑器分栏 | 宽 ≥ 900 且高 ≥ 420 | 阅读视图左右分栏：渲染 + Markdown 源码 |
| 大纲侧栏 | 宽 ≥ 1080 且高 ≥ 420 | 大纲常驻右侧侧栏，宽度可拖拽调整；更窄时点大纲图标弹底部面板 |

窄屏（< 720）用页面铺满 + 底部悬浮胶囊工具栏（后退 / 前进、搜索、新建、标签总览、
更多），标签总览是 2 列卡片页。

### 可调分栏（桌面端）

笔记本双栏的左栏与大纲侧栏都支持用中间的**分隔条拖拽调宽**（`lib/ui/common/resizable_divider.dart`）：

- 鼠标按住分隔条左右拖动；悬停时光标变为 `resizeColumn` 且分隔线高亮；
- 双击恢复默认宽度，聚焦后按 `←` / `→` 可按 16px 微调（键盘可达）；
- 宽度被夹在「两侧面板都还能用」的范围内（左栏 260 ~ 窗口宽 − 360；
  大纲 200 ~ 520，且正文至少留 480），拖不出把另一侧挤没的状态；
- 调过的宽度按**本设备**偏好记住（`shared_preferences`，见 `lib/data/panel_layout_store.dart`），
  重启 / 重新打开标签页后沿用；双击恢复默认会清掉这条偏好。

悬浮工具栏在**上划时隐藏、下划时显示**，滚动中途点按停下不会回显（参考 Obsidian 移动端）。

### 多标签页

- 笔记、笔记本列表、搜索、设置都是标签页；打开同一篇笔记只会切到已有标签页；
- 桌面端：标签条 `×` 或鼠标中键关闭、右键菜单「关闭其他 / 关闭右侧 / 关闭全部」，
  快捷键 `Ctrl/Cmd + W`（关闭）、`+T`（新建笔记标签页）、`+Tab` / `+Shift+Tab`（循环）、
  `+1..9`（跳到第 N 个）；
- 关闭有未保存修改的标签页时统一弹「保存并关闭 / 不保存 / 取消」；
- 新建笔记首次保存后，草稿标签页自动绑定到真实笔记并同步标题。

高度断点是必须的：手机横屏通常只有 400~450 高，只按宽度判断会把列表挤成两条细缝。
宽窗口下正文用 `ContentFrame` 限宽居中；密码存储位置、快捷键等平台差异文案走
`lib/ui/common/app_platform.dart`。

## 应用图标

图标设计源文件是 `assets/branding/app_icon.svg`（暖白圆角底板 + 三片饼图）。
改图标只需替换这个 SVG，然后跑：

```bash
python3 scripts/generate_app_icons.py   # 需要 Python 3 + Pillow + 本机 Chrome/Chromium
```

脚本会重新生成 Android 各密度 mipmap、adaptive icon（含 Android 13 单色图标）、
Windows 的 `app_icon.ico`，以及桌面窗口图标与配置页 Logo 用的
`assets/branding/app_icon.png`。**不要直接手改平台目录里的 PNG**，下次生成会被覆盖。

## 已知边界

- 实时预览是「块级」而非「行内」揭示：点按后展开的是整段（空行分隔的块或标题），
  整段源码替换该段渲染、无边框也不再显示「完成」按钮，点按别处失焦即收起；
  不做 Obsidian 那种光标级、只揭示当前行标记的效果。段首退格会把上一段接进当前编辑框
  （两段合并成一段源码），因此合并后重新分块、点按别处即恢复渲染；
- 桌面端跨行拖选靠「拖出就地输入框边界」触发：越过边界后相邻段落会并入同一个编辑框，
  选区因此覆盖多段 Markdown 源码（复制即完整源码）；触摸端不触发该扩展，仍是长按选词；
- 大纲只识别 ATX 标题（`# 标题`），不含 Setext 标题（`===` / `---` 下划线）；
  跳转是「滚动到标题」而非锚点链接，阅读视图按标题分节渲染；
- 查找只作用于**正文 Markdown**（不含笔记标题字段 / 后端元数据），且统一在源码视图里
  完成：实时预览与阅读视图打开查找会自动切到源码，关闭后保持当前视图；
  替换只认围栏代码块（```` ``` ```` / `~~~`），行内代码、公式、表格单元格不单独设保护，
  代码块内的替换必须由用户打开「代码块内也替换」；
- 不渲染 Markdown 图片（`![]()` 显示占位符，不加载、不上传）；
- 代码块不做折叠：超长代码块由正文滚动区滚动，超宽行在代码块内部横向滚动；
  语法高亮只收录 40 余种常用语言（在 `markdown_code_highlight.dart` 里），其余语言按
  纯文本渲染；超过 20000 字符的代码块不分词（直接单色显示），避免滑动时卡顿；
- **公式**：只支持 `flutter_math_fork` 覆盖的 TeX 子集（KaTeX 风格），不支持的宏会显示
  「公式渲染失败，已显示源码：…」并保留原文；行内 `$...$` 不跨行、必须成对，
  `$5` / `$1,000` 这类金额不会被误当成公式；`\$` 是转义；公式里的 Markdown 标记不再二次解析；
- **TikZ / WaveDrom 需要 WebView 宿主**：Android / Windows 用 `flutter_inappwebview`，
  Linux 桌面端用安装包里自带的 `pie_note_diagram_worker` 子进程（链接系统的
  **WebKitGTK 4.1**，即 `libwebkit2gtk-4.1-0`，Ubuntu/Debian 一般已预装）——
  三者表现一致，都**不联网**。Linux 上缺这个运行库、缺 worker 或没有图形会话时，
  才退化为「源码 + 提示」（公式与 Mermaid 完全不受影响）。
  首次渲染 TikZ 要加载 TeX 引擎（约十几秒，界面上有提示），
  之后引擎常驻、同源码 + 主题直接命中缓存；缓存放在应用支持目录的 `diagram_cache/`
  （内存 24 条 / 6 MB，磁盘 96 个文件 / 64 MB，超限按修改时间淘汰）；
- **TikZ 源码可以只写图形命令**：` ```tikz ` 里直接写 `\draw ...;` / `\node ...;`
  即可，也可以只写 `tikzpicture` 环境，客户端会自动补齐 `document` 结构
  （TikZJax 只会编译完整文档，这一步是引擎侧补的，不需要自己写 `\documentclass`）；
  从 Overleaf / 论文模板整段粘贴下来的完整文档也照常能吃：客户端会剥掉
  `\documentclass` / `\documentstyle` 与 `standalone` / `preview` / `inputenc` /
  `fontenc` / `lmodern` / `microtype` 这些引擎已内置或根本用不上的外壳，
  并在用到 `\text{}` / `\mathbb{}` 等命令时自动补 `amsmath` / `amssymb`
  （TikZJax 的预加载格式已经执行过 `\documentclass`，再写一次会报
  `Two \documentclass` 直接中止编译）；
- **TikZ 的字体**：TikZJax 输出的是 `<text font-family="cmr10">` 这类文本节点，
  必须把 `assets/diagrams/fonts.css` 里用到的 Computer Modern `@font-face` 注入 SVG，
  由 `full_svg_flutter` 通过 `FontLoader` 注册后才会画出正确字形；正文字形缺失时表现为
  空白方块而不是报错；
- **图表不参与正文选区**：阅读视图里长按拖选不会选到图内文字（与代码块一致），
  正文里也无法点击图内节点跳转；
- 不做离线缓存与冲突合并：后端是唯一数据源，后保存者覆盖先保存者；
- 对话不是流式的：后端 `/api/chat/execute` 同步返回完整回答，等待期间只显示「AI 正在回答…」；
- AI 能力全部由后端承担：本 App 不内置模型配置/密钥，模型选择只是把 `model:<id>`
  透传给后端；后端未注册模型或额度不足时把错误原样展示（可重试）；
- 来源的正文抽取、洞见生成、向量化都在后端异步执行，客户端只负责触发与轮询状态。

## 协作

多 AI 会话协作、写入边界、提交规范见 [AGENTS.md](AGENTS.md)。
