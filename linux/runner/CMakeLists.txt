cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME}
  "main.cc"
  "my_application.cc"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the application ID.
add_definitions(-DAPPLICATION_ID="${APPLICATION_ID}")

# 让系统的 libgcc_s 先于 flutter 进入 NEEDED，原因见下面的详细注释。
#
# libflutter_linux_gtk.so 里静态链接了一份 libgcc 的 unwinder，并且把
# `_Unwind_RaiseException` / `_Unwind_Resume` 等符号以**无版本号**的全局符号导出。
# 动态链接器解析 `_Unwind_*` 时按 NEEDED 顺序取第一个匹配项：只要可执行文件的依赖里
# flutter 排在 libgcc_s 前面（Flutter 模板默认如此），libstdc++/librsvg/libicuuc 里
# 带 `@GCC_3.0` 版本的引用也会被绑到这份副本上（`LD_DEBUG=bindings` 可直接看到）。
# 结果是进程里存在两套 unwinder 状态与寄存器上下文，C++ 异常一旦跨过第三方插件的
# 栈帧就无法被它自己的 catch 接住：`flutter_secure_storage_linux` 在系统密钥环不可用时
# 会 `throw LibsecretError`，本该被同文件的 `catch (const LibsecretError&)` 捕获，
# 实际却直接冒到顶层触发 `terminate called after throwing an instance of 'LibsecretError'`
# → 应用启动即 SEGABRT（堆栈里 flutter 的 _Unwind_RaiseException 与插件的 rethrow 交替出现）。
#
# 让 libgcc_s 成为出现在 flutter 之前的 NEEDED 项即可让所有 unwinder 符号统一绑到系统库。
# 需要 --no-as-needed，否则链接器会因为「本目标未直接引用」把它丢掉。
#
# 不要用 find_library(gcc_s) 去守卫这一步：libgcc_s.so 这个 unversioned 符号链接
# 在 GCC 私有目录（/usr/lib/gcc/<triple>/<ver>/）里，不在 CMake 默认搜索路径，
# find_library 会返回 NOTFOUND 并把修复整个跳过——线上表现就是「改了却照样崩」。
# 交给编译器驱动去找（它本来就会自己加 -lgcc_s，这里只是让它排到 flutter 之前）。
target_link_options(${BINARY_NAME} PRIVATE
  "LINKER:--no-as-needed" "LINKER:-lgcc_s" "LINKER:--as-needed")

# Add dependency libraries. Add any application-specific dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK)

target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")
