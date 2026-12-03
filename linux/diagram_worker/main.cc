// PieNote 图表编译 worker（Linux 专用）。
//
// 背景：TikZJax / WaveDrom 都是浏览器里跑的 JS，Android / Windows 靠
// flutter_inappwebview 的常驻无头 WebView 兜住，而 flutter_inappwebview 没有
// Linux 实现，于是 Linux 桌面端把 TikZ / WaveDrom 退化成「源码 + 平台不支持」。
//
// 这个可执行文件就是 Linux 的替代宿主：一个 GTK + WebKitGTK 的离屏窗口，
// 加载 assets/diagrams/render.html（和 Android / Windows 用的是同一份页面），
// 收 stdio 上的编译请求、把 SVG 发回去。做成独立进程而不是进程内插件，是因为
// TeX（WASM）与 WebKit 的 web process 都可能把宿主搞崩，隔离之后主 App 只
// 需要重启 worker，不会跟着一起死；没有图表笔记的用户也永远不会拉起它。
//
// 协议（stdin / stdout，均为二进制安全）：
//
//   stdin  请求帧： "REQ <id> <kind> <dark> <byteLen>\n" + <byteLen 字节源码> + "\n"
//          kind 为 tikz / wavedrom，dark 为 0 / 1。
//   stdout 响应帧："RES <id> <ok> <byteLen>\n" + <byteLen 字节载荷> + "\n"
//          ok 为 1 时载荷是 SVG，为 0 时是错误原因（UTF-8）。
//   另有 "READY\n"（页面加载完成）与 "LOG <text>\n"（debug 用，可选）。
//
// 之所以不用 JSON 走 stdout：SVG 动辄几百 KB、里面满是引号与反斜杠，转义一遍
// 既费时又容易出错；长度前缀 + 原始字节没有这些麻烦。JS → C 那一小段仍然用
// JSON（render.html 那边调的是 flutter_inappwebview 的 callHandler，参数是
// 结构化数组），这里只解一个固定形状的 `[id, ok, svg, err]`。

#include <gtk/gtk.h>
#include <webkit2/webkit2.h>

#include <cerrno>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <unistd.h>
#include <vector>

namespace {

const char kResultHandler[] = "pieNoteResult";
const char kConsoleHandler[] = "pieNoteConsole";

// 协议通道：启动时把 fd 1 复制一份留给自己，然后把 fd 1 重定向到 stderr。
// 这样 GTK / WebKit 内部任何 stray printf 都进不了协议流，Dart 侧永远只看到
// 干净的帧。
int g_proto_fd = -1;

struct Request {
  long id;
  std::string kind;
  std::string source;
  bool dark;
};

std::vector<Request> g_queue;
bool g_busy = false;
bool g_page_ready = false;
bool g_debug = false;

WebKitWebView* g_view = nullptr;
std::string g_inbound;

// ---------------------------------------------------------------------------
// 协议输出
// ---------------------------------------------------------------------------

void write_all(const char* data, size_t len) {
  size_t offset = 0;
  while (offset < len) {
    const ssize_t written = write(g_proto_fd, data + offset, len - offset);
    if (written < 0) {
      if (errno == EINTR) continue;
      return;
    }
    if (written == 0) return;
    offset += static_cast<size_t>(written);
  }
}

void send_raw(const char* text) { write_all(text, std::strlen(text)); }

void send_response(long id, bool ok, const std::string& payload) {
  char header[128];
  const int length = std::snprintf(header, sizeof header, "RES %ld %d %zu\n", id,
                                    ok ? 1 : 0, payload.size());
  if (length <= 0) return;
  write_all(header, static_cast<size_t>(length));
  write_all(payload.data(), payload.size());
  write_all("\n", 1);
}

void send_log(const std::string& text) {
  if (!g_debug) return;
  send_raw("LOG ");
  write_all(text.data(), text.size());
  write_all("\n", 1);
}

// ---------------------------------------------------------------------------
// 极简 JSON：只解 `[int, bool, "str", "str"]`，够用且不引依赖
// ---------------------------------------------------------------------------

void skip_ws(const char** cursor) {
  while (**cursor == ' ' || **cursor == '\t' || **cursor == '\n' ||
         **cursor == '\r') {
    (*cursor)++;
  }
}

bool expect(const char** cursor, char expected) {
  skip_ws(cursor);
  if (**cursor != expected) return false;
  (*cursor)++;
  return true;
}

bool parse_long(const char** cursor, long* out) {
  skip_ws(cursor);
  char* end = nullptr;
  errno = 0;
  const long value = std::strtol(*cursor, &end, 10);
  if (end == *cursor || errno != 0) return false;
  *out = value;
  *cursor = end;
  return true;
}

bool parse_bool(const char** cursor, bool* out) {
  skip_ws(cursor);
  if (std::strncmp(*cursor, "true", 4) == 0) {
    *cursor += 4;
    *out = true;
    return true;
  }
  if (std::strncmp(*cursor, "false", 5) == 0) {
    *cursor += 5;
    *out = false;
    return true;
  }
  return false;
}

// 把码点按 UTF-8 追加到 out（`\uXXXX` 需要，包括代理对）。
void append_utf8(std::string& out, unsigned int code) {
  if (code <= 0x7f) {
    out.push_back(static_cast<char>(code));
  } else if (code <= 0x7ff) {
    out.push_back(static_cast<char>(0xc0 | (code >> 6)));
    out.push_back(static_cast<char>(0x80 | (code & 0x3f)));
  } else if (code <= 0xffff) {
    out.push_back(static_cast<char>(0xe0 | (code >> 12)));
    out.push_back(static_cast<char>(0x80 | ((code >> 6) & 0x3f)));
    out.push_back(static_cast<char>(0x80 | (code & 0x3f)));
  } else {
    out.push_back(static_cast<char>(0xf0 | (code >> 18)));
    out.push_back(static_cast<char>(0x80 | ((code >> 12) & 0x3f)));
    out.push_back(static_cast<char>(0x80 | ((code >> 6) & 0x3f)));
    out.push_back(static_cast<char>(0x80 | (code & 0x3f)));
  }
}

bool parse_hex4(const char* text, unsigned int* out) {
  unsigned int value = 0;
  for (int i = 0; i < 4; i++) {
    const char c = text[i];
    value <<= 4;
    if (c >= '0' && c <= '9') {
      value |= static_cast<unsigned int>(c - '0');
    } else if (c >= 'a' && c <= 'f') {
      value |= static_cast<unsigned int>(c - 'a' + 10);
    } else if (c >= 'A' && c <= 'F') {
      value |= static_cast<unsigned int>(c - 'A' + 10);
    } else {
      return false;
    }
  }
  *out = value;
  return true;
}

// 解析一个 JSON 字符串；`null` 视为空串（render.html 传的是 `svg || ''`，
// 但保留这条兜底避免 JS 侧改动后直接崩）。
bool parse_string(const char** cursor, std::string* out) {
  skip_ws(cursor);
  if (std::strncmp(*cursor, "null", 4) == 0) {
    *cursor += 4;
    out->clear();
    return true;
  }
  if (**cursor != '"') return false;
  (*cursor)++;
  out->clear();
  while (true) {
    const char c = **cursor;
    if (c == '\0') return false;
    if (c == '"') {
      (*cursor)++;
      return true;
    }
    if (c != '\\') {
      out->push_back(c);
      (*cursor)++;
      continue;
    }
    (*cursor)++;
    const char escape = **cursor;
    (*cursor)++;
    switch (escape) {
      case '"':
        out->push_back('"');
        break;
      case '\\':
        out->push_back('\\');
        break;
      case '/':
        out->push_back('/');
        break;
      case 'b':
        out->push_back('\b');
        break;
      case 'f':
        out->push_back('\f');
        break;
      case 'n':
        out->push_back('\n');
        break;
      case 'r':
        out->push_back('\r');
        break;
      case 't':
        out->push_back('\t');
        break;
      case 'u': {
        unsigned int code = 0;
        if (!parse_hex4(*cursor, &code)) return false;
        *cursor += 4;
        // 代理对：高位 D800-DBFF + 低位 DC00-DFFF 合成一个码点。
        if (code >= 0xd800 && code <= 0xdbff && (*cursor)[0] == '\\' &&
            (*cursor)[1] == 'u') {
          unsigned int low = 0;
          if (parse_hex4(*cursor + 2, &low) && low >= 0xdc00 && low <= 0xdfff) {
            code = 0x10000 + ((code - 0xd800) << 10) + (low - 0xdc00);
            *cursor += 6;
          }
        }
        append_utf8(*out, code);
        break;
      }
      default:
        return false;
    }
  }
}

// ---------------------------------------------------------------------------
// JS 调用
// ---------------------------------------------------------------------------

// 把任意 UTF-8 源码塞进 JS 字符串字面量：转义引号、反斜杠、控制字符，
// 以及 U+2028 / U+2029（JS 里它们是换行符，会让整条脚本语法错误）。
std::string js_quote(const std::string& text) {
  std::string out;
  out.reserve(text.size() + 16);
  out.push_back('"');
  for (size_t i = 0; i < text.size(); i++) {
    const unsigned char c = static_cast<unsigned char>(text[i]);
    if (c == '"') {
      out += "\\\"";
    } else if (c == '\\') {
      out += "\\\\";
    } else if (c == '\n') {
      out += "\\n";
    } else if (c == '\r') {
      out += "\\r";
    } else if (c == '\t') {
      out += "\\t";
    } else if (c < 0x20 || c == 0x7f) {
      char buffer[8];
      std::snprintf(buffer, sizeof buffer, "\\u%04x", c);
      out += buffer;
    } else if (c == 0xe2 && i + 2 < text.size() &&
               static_cast<unsigned char>(text[i + 1]) == 0x80 &&
               (static_cast<unsigned char>(text[i + 2]) == 0xa8 ||
                static_cast<unsigned char>(text[i + 2]) == 0xa9)) {
      out += "\\u2028";
      i += 2;
    } else {
      out.push_back(static_cast<char>(c));
    }
  }
  out.push_back('"');
  return out;
}

// 注入到每个文档最前面的桥：render.html 只认 flutter_inappwebview 的
// callHandler，这里用 WebKit 的 messageHandlers 把它补齐，页面本身一行不用改，
// Android / Windows 也不会受影响。
std::string build_bridge() {
  std::string script;
  script +=
      "(function(){"
      "var m=window.webkit&&window.webkit.messageHandlers;"
      "if(!m)return;"
      "window.flutter_inappwebview=window.flutter_inappwebview||{};"
      "window.flutter_inappwebview.callHandler=function(name,a,b,c,d){"
      "if(name!=='pieNoteResult')return;"
      "try{m.pieNoteResult.postMessage(JSON.stringify([a,b,c,d]));}catch(e){}};";
  if (g_debug) {
    script +=
        "var o=console.log;"
        "console.log=function(){try{m.pieNoteConsole.postMessage("
        "Array.prototype.slice.call(arguments).join(' '));}catch(e){}"
        "return o.apply(console,arguments);};";
  }
  script += "})();";
  return script;
}

void start_next();

void on_result(const std::string& text) {
  long id = 0;
  bool ok = false;
  std::string payload;
  std::string error;

  const char* cursor = text.c_str();
  if (!expect(&cursor, '[') || !parse_long(&cursor, &id) ||
      !expect(&cursor, ',') || !parse_bool(&cursor, &ok) ||
      !expect(&cursor, ',') || !parse_string(&cursor, &payload) ||
      !expect(&cursor, ',') || !parse_string(&cursor, &error)) {
    send_log("无法解析渲染结果：" + text.substr(0, 160));
    return;
  }

  g_busy = false;
  if (ok && payload.find("<svg") != std::string::npos) {
    send_response(id, true, payload);
  } else {
    send_response(id, false, error.empty() ? "图表编译失败" : error);
  }
  start_next();
}

void on_result_message(WebKitUserContentManager* /*manager*/,
                       WebKitJavascriptResult* result,
                       gpointer /*user_data*/) {
  JSCValue* value = webkit_javascript_result_get_js_value(result);
  char* text = jsc_value_to_string(value);
  if (text != nullptr) {
    on_result(std::string(text));
    g_free(text);
  }
}

void on_console_message(WebKitUserContentManager* /*manager*/,
                        WebKitJavascriptResult* result,
                        gpointer /*user_data*/) {
  JSCValue* value = webkit_javascript_result_get_js_value(result);
  char* text = jsc_value_to_string(value);
  if (text != nullptr) {
    send_log(text);
    g_free(text);
  }
}

void start_next() {
  if (g_busy || !g_page_ready || g_queue.empty() || g_view == nullptr) return;
  const Request request = g_queue.front();
  g_queue.erase(g_queue.begin());
  g_busy = true;

  const std::string script = "window.PieNoteDiagrams.render(" +
                             std::to_string(request.id) + ", " +
                             js_quote(request.kind) + ", " +
                             js_quote(request.source) + ", " +
                             (request.dark ? "true" : "false") + ");";
  webkit_web_view_evaluate_javascript(g_view, script.c_str(), -1, nullptr,
                                      nullptr, nullptr, nullptr, nullptr);
  send_log("开始编译 " + request.kind + " #" + std::to_string(request.id));
}

// ---------------------------------------------------------------------------
// stdin 帧解析
// ---------------------------------------------------------------------------

void drain_requests() {
  while (true) {
    const size_t newline = g_inbound.find('\n');
    if (newline == std::string::npos) return;
    const std::string header = g_inbound.substr(0, newline);

    long id = 0;
    char kind[32] = {0};
    int dark = 0;
    unsigned long long length = 0;
    const int parsed =
        std::sscanf(header.c_str(), "REQ %ld %31s %d %llu", &id, kind, &dark,
                    &length);
    if (parsed != 4) {
      // 坏帧（或者 stdout 混进了别的东西）：丢掉这一行继续，不要卡死。
      g_inbound.erase(0, newline + 1);
      continue;
    }
    const size_t total = newline + 1 + static_cast<size_t>(length) + 1;
    if (g_inbound.size() < total) return;  // 源码还没到齐

    Request request;
    request.id = id;
    request.kind = kind;
    request.dark = dark != 0;
    request.source = g_inbound.substr(newline + 1, static_cast<size_t>(length));
    g_inbound.erase(0, total);
    g_queue.push_back(std::move(request));
  }
}

gboolean on_stdin_ready(GIOChannel* channel, GIOCondition condition,
                        gpointer /*user_data*/) {
  if (condition & (G_IO_HUP | G_IO_ERR)) {
    // 主进程退出（或管道断开）：跟着退，避免留下孤儿 worker。
    gtk_main_quit();
    return FALSE;
  }
  if (!(condition & G_IO_IN)) return TRUE;

  char buffer[65536];
  gsize bytes_read = 0;
  GIOStatus status =
      g_io_channel_read_chars(channel, buffer, sizeof buffer, &bytes_read,
                              nullptr);
  if (status == G_IO_STATUS_EOF) {
    gtk_main_quit();
    return FALSE;
  }
  if (status == G_IO_STATUS_ERROR) {
    gtk_main_quit();
    return FALSE;
  }
  if (bytes_read > 0) {
    g_inbound.append(buffer, bytes_read);
    drain_requests();
    start_next();
  }
  return TRUE;
}

// ---------------------------------------------------------------------------
// 页面加载
// ---------------------------------------------------------------------------

void on_load_changed(WebKitWebView* /*view*/, WebKitLoadEvent event,
                     gpointer /*user_data*/) {
  if (event != WEBKIT_LOAD_FINISHED) return;
  g_page_ready = true;
  send_raw("READY\n");
  start_next();
}

gboolean on_load_failed(WebKitWebView* /*view*/, WebKitLoadEvent /*event*/,
                        const char* uri, GError* error, gpointer /*user_data*/) {
  std::string message = "图表渲染页加载失败：";
  message += uri == nullptr ? "" : uri;
  message += "（";
  message += error == nullptr ? "" : error->message;
  message += "）";
  send_raw("FATAL ");
  write_all(message.data(), message.size());
  send_raw("\n");
  gtk_main_quit();
  return TRUE;
}

}  // namespace

int main(int argc, char** argv) {
  // fd 1 留作协议通道，其余库的输出一律走 stderr。
  g_proto_fd = dup(STDOUT_FILENO);
  if (g_proto_fd < 0) return 2;
  dup2(STDERR_FILENO, STDOUT_FILENO);

  const char* debug = std::getenv("PIENOTE_DIAGRAM_DEBUG");
  g_debug = debug != nullptr && debug[0] != '\0' && std::strcmp(debug, "0") != 0;

  const std::string page = argc > 1 ? argv[1] : "";
  if (page.empty()) {
    send_raw("FATAL 缺少图表渲染页路径\n");
    return 2;
  }

  gtk_init(&argc, &argv);

  GtkWidget* window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
  gtk_window_set_default_size(GTK_WINDOW(window), 1, 1);
  gtk_window_set_decorated(GTK_WINDOW(window), FALSE);
  gtk_window_set_skip_taskbar_hint(GTK_WINDOW(window), TRUE);
  gtk_window_set_skip_pager_hint(GTK_WINDOW(window), TRUE);
  gtk_window_set_accept_focus(GTK_WINDOW(window), FALSE);
  gtk_window_set_focus_on_map(GTK_WINDOW(window), FALSE);
  gtk_window_move(GTK_WINDOW(window), -10000, -10000);
  gtk_widget_set_opacity(window, 0.0);

  WebKitUserContentManager* manager = webkit_user_content_manager_new();
  webkit_user_content_manager_register_script_message_handler(
      manager, kResultHandler);
  webkit_user_content_manager_register_script_message_handler(
      manager, kConsoleHandler);
  g_signal_connect(manager, "script-message-received::pieNoteResult",
                   G_CALLBACK(on_result_message), nullptr);
  g_signal_connect(manager, "script-message-received::pieNoteConsole",
                   G_CALLBACK(on_console_message), nullptr);

  const std::string bridge = build_bridge();
  webkit_user_content_manager_add_script(
      manager,
      webkit_user_script_new(bridge.c_str(), WEBKIT_USER_CONTENT_INJECT_TOP_FRAME,
                             WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_START,
                             nullptr, nullptr));

  g_view = WEBKIT_WEB_VIEW(webkit_web_view_new_with_user_content_manager(manager));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(g_view));
  g_signal_connect(g_view, "load-changed", G_CALLBACK(on_load_changed), nullptr);
  g_signal_connect(g_view, "load-failed", G_CALLBACK(on_load_failed), nullptr);

  gtk_widget_show_all(window);

  GIOChannel* stdin_channel = g_io_channel_unix_new(STDIN_FILENO);
  g_io_channel_set_encoding(stdin_channel, nullptr, nullptr);
  g_io_channel_set_buffered(stdin_channel, FALSE);
  g_io_add_watch(stdin_channel, static_cast<GIOCondition>(G_IO_IN | G_IO_HUP),
                 on_stdin_ready, nullptr);

  webkit_web_view_load_uri(g_view, page.c_str());
  gtk_main();
  return 0;
}
