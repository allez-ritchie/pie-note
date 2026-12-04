#include "my_application.h"

#include <glib.h>

namespace {

// 默认指向 App 自带的 fontconfig 配置（assets/fonts/fonts.conf），原因见该文件头注释：
// 发行版的 language-selector 配置会把 sans-serif 的候选族撑到上百个，Flutter 主线程要
// 为每个 (fontFamily, fontWeight) 组合枚举一遍候选，实测首屏因此多花 2.6 秒才出现窗口。
//
// 尊重用户：已经设了 FONTCONFIG_FILE、或者设了 PIENOTE_SYSTEM_FONTCONFIG=1，就不接管。
void use_bundled_fontconfig() {
  if (g_getenv("FONTCONFIG_FILE") != nullptr) {
    return;
  }
  const gchar* opt_out = g_getenv("PIENOTE_SYSTEM_FONTCONFIG");
  if (opt_out != nullptr && *opt_out != '\0' && g_ascii_strcasecmp(opt_out, "0") != 0) {
    return;
  }

  g_autofree gchar* exe_path = g_file_read_link("/proc/self/exe", nullptr);
  if (exe_path == nullptr) {
    return;
  }
  g_autofree gchar* exe_dir = g_path_get_dirname(exe_path);
  g_autofree gchar* conf_path = g_build_filename(
      exe_dir, "data", "flutter_assets", "assets", "fonts", "fonts.conf", nullptr);
  if (!g_file_test(conf_path, G_FILE_TEST_IS_REGULAR)) {
    return;
  }
  g_setenv("FONTCONFIG_FILE", conf_path, /*overwrite=*/TRUE);
}

}  // namespace

int main(int argc, char** argv) {
  use_bundled_fontconfig();
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
