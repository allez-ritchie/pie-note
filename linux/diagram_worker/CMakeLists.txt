# PieNote 图表编译 worker（Linux 专用）。
#
# 这是一个独立进程：GTK 离屏窗口里加载 assets/diagrams/render.html，
# 通过 stdio 收 TikZ / WaveDrom 源码、回 SVG。做成独立进程而不是进程内插件，
# 是为了把 TeX（WASM）与 WebKit web process 的崩溃隔离在主窗口之外。
#
# 依赖 webkit2gtk-4.1 的**开发文件**（构建期）。运行时只需要对应的
# libwebkit2gtk-4.1-0 / libjavascriptcoregtk-4.1-0（绝大多数带 GTK 的桌面发行版
# 已经装了）。开发文件缺失时**不中断主程序构建**，只跳过 worker：App 会在
# 渲染图表时显示「安装包里缺少图表编译组件」，其它功能完全不受影响。

find_package(PkgConfig REQUIRED)
pkg_check_modules(WEBKIT2GTK IMPORTED_TARGET webkit2gtk-4.1)

if(NOT WEBKIT2GTK_FOUND)
  message(STATUS
    "webkit2gtk-4.1 开发文件未安装：跳过 pie_note_diagram_worker。"
    "\n  Debian/Ubuntu: sudo apt install libwebkit2gtk-4.1-dev"
    "\n  Fedora:        sudo dnf install webkit2gtk4.1-devel"
    "\n  Arch:          sudo pacman -S webkit2gtk-4.1")
  return()
endif()

set(DIAGRAM_WORKER_NAME "pie_note_diagram_worker")

add_executable(${DIAGRAM_WORKER_NAME} "main.cc")

target_compile_features(${DIAGRAM_WORKER_NAME} PRIVATE cxx_std_14)
target_compile_options(${DIAGRAM_WORKER_NAME} PRIVATE -Wall -Werror)
target_compile_options(${DIAGRAM_WORKER_NAME} PRIVATE
  "$<$<NOT:$<CONFIG:Debug>>:-O2>")
target_compile_definitions(${DIAGRAM_WORKER_NAME} PRIVATE
  "$<$<NOT:$<CONFIG:Debug>>:NDEBUG>")

target_link_libraries(${DIAGRAM_WORKER_NAME} PRIVATE PkgConfig::WEBKIT2GTK)

# worker 与主程序并排放在 bundle 根目录：Dart 侧按
# `Platform.resolvedExecutable` 的同级目录找它（见 diagram_platform.dart）。
install(TARGETS ${DIAGRAM_WORKER_NAME}
  RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)
