#define NOMINMAX
#include "Panels.hpp"
#include "QuadGL.hpp"
#include <commctrl.h>
#include <commdlg.h>
#include <shellapi.h>
#include <functional>

namespace ano {
using Choices = std::vector<String>;
const Choices modes{L"V2.6 兼容 (P-R-Y)", L"V2.6 标准 (R-P-Y)", L"ANO V4 (AA AA)"};
const Choices tabs{L"飞控状态", L"波形显示", L"高级收码", L"基本功能", L"飞控设置"};
const Choices filters{L"全部帧", L"姿态与传感器 (AF/01/02)", L"遥控与电机 (AE/03/05/06)",
                      L"用户通道 (A1/F1)", L"仅校验错误 (ERR)"};
constexpr int rates[]{9600, 19200, 38400, 57600, 115200, 230400, 460800, 500000, 921600, 1000000};
constexpr int limits[]{100, 200, 500, 1000, 2000}, ranges[]{30, 90, 180, 500, 2000, 32768};
template <size_t N> Choices items(const int (&list)[N], String prefix = L"", String suffix = L"") {
  Choices out;
  for (int v : list)
    out.push_back(prefix + to_wstring(v) + suffix);
  return out;
}
struct Hit {
  Rect box;
  std::function<void()> action;
};
class App {
  HWND win = nullptr, input = nullptr;
  HFONT font = nullptr;

  Model m;
  Serial serial;
  Line line;
  QuadGL quad;
  std::vector<Port> ports;
  String selected, note, ini;
  std::vector<Hit> hits;
  std::unique_ptr<gp::Bitmap> back;
  bool simulation = false, showSystem = false, sendHex = true, scanPending = false;
  int page = 0, baud = 4, span = 1, range = 1, scroll = 0;
  Filter filter = All;
  double epoch = clockSeconds(), phase = 0, prev = epoch, noteUntil = 0, nextPaint = 0;
  long long slot = -1;
  float scale = 1, mx = -1, my = -1;
  int left = 0, top = 0, width = 1240, height = 720;
  int x(float u) const { return left + int(round(u * scale)); }
  int y(float v) const { return top + int(round(v * scale)); }
  bool busy() const { return serial.active() || simulation; }
  void tell(String s) {
    note = s;
    noteUntil = clockSeconds() + 5;
  }
  void prefs(bool save) {
    if (ini.empty())
      return;
    auto setting = [&](const wchar_t *key, int current, int max) {
      if (save) {
        WritePrivateProfileStringW(L"ANO", key, to_wstring(current).c_str(), ini.c_str());
        return current;
      }
      int v = int(GetPrivateProfileIntW(L"ANO", key, current, ini.c_str()));
      return v >= 0 && v <= max ? v : current;
    };
    m.cfg.mode = Mode(setting(L"mode", m.cfg.mode, 2));
    baud = setting(L"baudIndex", baud, 9);
    span = setting(L"pointsIndex", span, 4);
    range = setting(L"rangeIndex", range, 5);
    m.enabled = setting(L"channels", int(m.enabled.to_ulong()), 0xfffff);
    m.autoRange = setting(L"autoRange", m.autoRange, 1);
    m.cfg.little = setting(L"littleInteger", m.cfg.little, 1);
    m.cfg.bigFloat = setting(L"bigFloat", m.cfg.bigFloat, 1);
    m.cfg.tolerate = setting(L"tolerate", m.cfg.tolerate, 1);
    showSystem = setting(L"showSystem", showSystem, 1);
    quad.plus = setting(L"plus", quad.plus, 1);
    for (int i = 0; i < 4; i++)
      quad.visible[i] = setting((L"visible" + to_wstring(i)).c_str(), quad.visible[i], 1);
    for (int i = 0; i < 3; i++)
      quad.flip[i] = setting((L"flip" + to_wstring(i)).c_str(), quad.flip[i], 1);
    line.baud = rates[baud];
    m.limit = limits[span];
  }
  void args() {
    int n = 0;
    auto argv = CommandLineToArgvW(GetCommandLineW(), &n);
    bool use = true;
    for (int i = 1; i < n; i++)
      if (String(argv[i]) == L"--no-prefs")
        use = false;
    wchar_t dir[32768];
    DWORD len = GetEnvironmentVariableW(L"APPDATA", dir, 32768);
    if (use && len && len < 32768) {
      String folder = String(dir) + L"\\ANO-Win";
      if (CreateDirectoryW(folder.c_str(), nullptr) || GetLastError() == ERROR_ALREADY_EXISTS) {
        ini = folder + L"\\settings.ini";
        prefs(false);
      }
    }
    for (int i = 1; i < n; i++) {
      String arg = argv[i];
      if (arg == L"--demo")
        simulation = true;
      if (arg == L"--mode" && i + 1 < n) {
        String v = argv[++i];
        if (v == L"pry")
          m.cfg.mode = PRY;
        if (v == L"rpy")
          m.cfg.mode = RPY;
        if (v == L"v4")
          m.cfg.mode = V4;
      }
    }
    LocalFree(argv);
  }
  void scan() {
    scanPending = false;
    if (serial.active())
      return;
    ports = enumeratePorts(showSystem);
    if (std::none_of(ports.begin(), ports.end(), [&](const Port &p) { return p.name == selected; }))
      selected = ports.empty() ? L"" : ports.front().name;
  }
  void restart() {
    m.restart();
    epoch = clockSeconds();
    slot = -1;
    phase = 0;
    scroll = 0;
    note.clear();
  }
  void connect() {
    if (simulation)
      return;
    if (!serial.active() && line.bits == 5 && line.stop == TWOSTOPBITS) {
      tell(L"5 位数据请选择 1 位停止位");
      return;
    }
    if (serial.active()) {
      serial.close();
      m.clearMotors();
      scan();
      tell(L"串口已关闭");
      return;
    }
    if (selected.empty()) {
      scan();
      if (selected.empty()) {
        tell(L"未找到 USB 串口，可在基本功能页显示系统串口");
        return;
      }
    }
    double start = clockSeconds();
    DWORD err = serial.open(selected, line);
    if (err) {
      tell(L"打开 " + selected + L" 失败 · Win32 " + to_wstring(err));
      return;
    }
    restart();
    epoch = start;
  }
  void simulate() {
    if (!serial.active()) {
      simulation = !simulation;
      restart();
    }
  }
  void tick() {
    double now = clockSeconds(), t = now - epoch;
    if (scanPending)
      scan();
    if (serial.active()) {
      for (auto &chunk : serial.take())
        if (chunk.arrival >= epoch)
          m.ingest(chunk.bytes, chunk.arrival - epoch);
      if (DWORD err = serial.error()) {
        serial.close();
        m.clearMotors();
        scan();
        tell(L"串口中断 · Win32 " + to_wstring(err));
      }
    }
    if (simulation && slot != static_cast<long long>(t * 20)) {
      slot = static_cast<long long>(t * 20);
      m.ingest(demo(t, m.cfg), t);
    }
    if (busy() && m.hasActiveMotors() && quad.visible[3]) {
      double mean = std::accumulate(m.motors.begin(), m.motors.end(), 0.) / 4;
      phase = fmod(phase + (1 + std::min(2., mean / 1000)) * std::clamp(now - prev, 0., .1), 2 * pi);
    }
    prev = now;
    if (IsIconic(win))
      return;
    if (page == 0)
      quad.render(m.adjusted(), phase, m.hasActiveMotors());
    // The dashboard is independent of rotor redraws. Avoid repainting text at 60 Hz.
    if (now >= nextPaint) {
      nextPaint = now + (busy() ? 1. / 30 : .1);
      InvalidateRect(win, nullptr, FALSE);
    }
  }
  void layout() {
    if (!input || IsIconic(win))
      return;
    RECT rc;
    GetClientRect(win, &rc);
    width = rc.right;
    height = rc.bottom;
    if (width <= 0 || height <= 0)
      return;
    scale = std::min(width / 1240.f, height / 720.f);
    left = int((width - 1240 * scale) / 2);
    top = int((height - 720 * scale) / 2);
    back.reset(new gp::Bitmap(width, height, PixelFormat32bppPARGB));
    quad.layout(x(124), y(78), x(664) - x(124), y(570) - y(78), page == 0);
    SetWindowPos(input, nullptr, x(242), y(375), x(1038) - x(242), y(405) - y(375),
                 SWP_NOZORDER | SWP_NOACTIVATE | (page == 3 ? SWP_SHOWWINDOW : SWP_HIDEWINDOW));
    auto next = CreateFontW(-int(15 * scale), 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                            OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH,
                            L"Microsoft YaHei UI");
    SendMessageW(input, WM_SETFONT, WPARAM(next), TRUE);
    if (font)
      DeleteObject(font);
    font = next;
    hits.clear();
    InvalidateRect(win, nullptr, FALSE);
  }
  void change(int i) {
    page = i;
    SetFocus(win);
    layout();
  }
  void clear() {
    if (page == 1)
      m.samples.clear();
    else {
      m.resetStats();
      scroll = 0;
    }
  }
  void pause() {
    if (page == 1)
      m.paused = !m.paused;
    else if (page == 2) {
      m.toggleLog();
      scroll = 0;
    }
  }
  String inputText() const {
    String value(GetWindowTextLengthW(input) + 1, 0);
    int n = GetWindowTextW(input, value.data(), int(value.size()));
    value.resize(n);
    return value;
  }
  void send() {
    if (!serial.active()) {
      tell(L"请先打开串口");
      return;
    }
    String value = inputText();
    Bytes data;
    if (sendHex)
      data = parseHex(value);
    else {
      int n = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, value.data(), int(value.size()),
                                  nullptr, 0, nullptr, nullptr);
      if (n > 0) {
        data.resize(n);
        WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, value.data(), int(value.size()),
                            reinterpret_cast<char *>(data.data()), n, nullptr, nullptr);
      }
    }
    if (data.empty()) {
      tell(sendHex ? L"请输入成对 HEX 字节" : L"请输入有效文本");
      return;
    }
    DWORD count = serial.send(data);
    m.tx += count;
    tell((count == data.size() ? L"已发送 " : L"发送未完成 · 已发送 ") + to_wstring(count) + L" B");
  }
  void copy() {
    String value = wide(m.visible().copy(filter));
    if (value.empty()) {
      tell(L"日志为空");
      return;
    }
    size_t bytes = (value.size() + 1) * sizeof(wchar_t);
    HGLOBAL h = GlobalAlloc(GMEM_MOVEABLE, bytes);
    bool ok = false;
    if (h) {
      if (void *dst = GlobalLock(h)) {
        std::memcpy(dst, value.c_str(), bytes);
        GlobalUnlock(h);
        if (OpenClipboard(win)) {
          if (EmptyClipboard())
            ok = SetClipboardData(CF_UNICODETEXT, h) != nullptr;
          CloseClipboard();
        }
      }
      if (!ok)
        GlobalFree(h);
    }
    tell(ok ? L"已复制日志到剪贴板" : L"复制日志失败");
  }
  void save(bool png) {
    wchar_t path[MAX_PATH]{};
    wcscpy(path, png ? L"ANO-Win.png" : L"ANO-Win.csv");
    OPENFILENAMEW dlg{};
    dlg.lStructSize = sizeof dlg;
    dlg.hwndOwner = win;
    dlg.lpstrFile = path;
    dlg.nMaxFile = MAX_PATH;
    dlg.lpstrFilter = png ? L"PNG (*.png)\0*.png\0" : L"CSV (*.csv)\0*.csv\0";
    dlg.lpstrDefExt = png ? L"png" : L"csv";
    dlg.Flags = OFN_OVERWRITEPROMPT | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR;
    if (!GetSaveFileNameW(&dlg))
      return;
    bool ok = false;
    if (png) {
      gp::Bitmap image(width, height, PixelFormat32bppPARGB);
      if (!draw(image, true)) {
        tell(L"截图失败，请检查 OpenGL 视口");
        return;
      }
      // GDI+ PNG encoder CLSID.
      const CLSID encoder = {0x557cf406, 0x1a04, 0x11d3, {0x9a, 0x73, 0, 0, 0xf8, 0x1e, 0xf3, 0x2e}};
      ok = image.Save(path, &encoder, nullptr) == gp::Ok;
    } else {
      std::string data = m.csv();
      HANDLE f =
          CreateFileW(path, GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
      if (f != INVALID_HANDLE_VALUE) {
        DWORD n = 0;
        ok = WriteFile(f, data.data(), DWORD(data.size()), &n, nullptr) && n == data.size();
        CloseHandle(f);
      }
    }
    tell(ok ? (png ? L"已保存 PNG 截图" : L"已导出 20 通道 CSV") : L"保存失败");
  }
  void button(Paint &p, Rect b, const String &label, std::function<void()> action, bool enabled = true,
              bool checked = false, bool menu = false) {
    bool hover = enabled && b.contains(mx, my);
    p.box(b.x, b.y, b.w, b.h, !enabled ? 0xf4f5f7 : checked ? blue : hover ? 0xd8e7fa : 0xeceef1, 6);
    int color = !enabled ? 0x9aa6b4 : checked ? paper : ink;
    p.text(label, b.x + (b.w - (menu ? 16 : 0)) / 2, b.y + b.h / 2, 12, color, true, false,
           b.w - (menu ? 23 : 6));
    if (menu) {
      float x0 = b.x + b.w - 13, y0 = b.y + b.h / 2;
      p.line(x0 - 4, y0 - 2, x0, y0 + 2, color, 1.4);
      p.line(x0, y0 + 2, x0 + 4, y0 - 2, color, 1.4);
    }
    if (enabled)
      hits.push_back({b, std::move(action)});
  }
  void choice(Paint &p, Rect b, Choices list, int index, std::function<void(int)> update,
              bool enabled = true) {
    String label = list.empty() ? L"未发现 USB 串口" : list[index];
    bool active = enabled && !list.empty();
    button(
        p, b, label,
        [this, b, list = std::move(list), index, update]() {
          HMENU menu = CreatePopupMenu();
          int i = 0;
          for (auto &s : list) {
            AppendMenuW(menu, MF_STRING | (i == index ? MF_CHECKED : 0), i + 1, s.c_str());
            ++i;
          }
          POINT pt{x(b.x), y(b.y + b.h)};
          ClientToScreen(win, &pt);
          int selectedIndex =
              TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY, pt.x, pt.y, 0, win, nullptr);
          DestroyMenu(menu);
          if (selectedIndex && selectedIndex - 1 != index)
            update(selectedIndex - 1);
        },
        active, false, true);
  }
  void modeChoice(Paint &p, Rect b) {
    choice(p, b, modes, m.cfg.mode, [this](int i) {
      m.cfg.mode = Mode(i);
      restart();
    });
  }
  void pointChoice(Paint &p, Rect b) {
    choice(p, b, items(limits, L"", L" 点"), span, [this](int i) {
      span = i;
      m.limit = limits[i];
      m.trim();
    });
  }
  void check(Paint &p, Rect b, String s, bool on, std::function<void()> action, bool enabled = true) {
    p.box(b.x, b.y + 6, 15, 15, on ? blue : paper, 4, on ? blue : 0x9baec0);
    if (on) {
      p.line(b.x + 3, b.y + 13, b.x + 6, b.y + 17, paper, 2);
      p.line(b.x + 6, b.y + 17, b.x + 12, b.y + 9, paper, 2);
    }
    p.text(s, b.x + 21, b.y + 13, 12, enabled ? ink : muted);
    if (enabled)
      hits.push_back({b, std::move(action)});
  }
  String summary() const {
    return to_wstring(line.baud) + L"  " + to_wstring(line.bits) + String(1, L"NOEMS"[line.parity]) +
           (line.stop ? L"2" : L"1") + (line.flow ? L"  RTS/CTS" : L"");
  }
  void chrome(Paint &p) {
    p.box(0, 0, 1240, 62, paper, 0);
    p.box(0, 0, 108, 720, 0x12273d, 0);
    p.text(L"ANO", 54, 31, 26, paper, true, true);
    for (int i = 0; i < 5; i++) {
      Rect b{9, float(81 + 90 * i), 90, 76};
      if (page == i || b.contains(mx, my))
        p.box(b.x, b.y, b.w, b.h, page == i ? blue : 0x203c59);
      int c = page == i ? paper : 0xb6c9da;
      float y0 = b.y + 25;
      gp::Pen pen(rgb(c), 1.5);
      if (!i) {
        p.g.DrawEllipse(&pen, 44.f, y0 - 10, 20.f, 20.f);
        p.line(46, y0 - 8, 62, y0 + 8, c, 1.6);
        p.line(46, y0 + 8, 64, y0 - 10, c, 1.6);
      } else if (i == 1) {
        Pt pts[] = {{43, y0}, {48, y0}, {51, y0 - 10}, {55, y0 + 9}, {59, y0 - 5}, {61, y0}, {65, y0}};
        p.g.DrawLines(&pen, pts, 7);
      } else if (i == 2) {
        p.g.DrawRectangle(&pen, 45.f, y0 - 10, 18.f, 20.f);
        for (int j = -1; j <= 1; j++)
          p.line(48, y0 + 5 * j, 60, y0 + 5 * j, c);
      } else if (i == 3) {
        p.box(48, y0 - 6, 12, 11, c, 1);
        p.box(50, y0 - 10, 8, 3, c, 1);
        p.line(54, y0, 54, y0 + 10, c, 2);
      } else
        for (int j = -1; j <= 1; j++) {
          p.line(44, y0 + 7 * j, 64, y0 + 7 * j, c, 1.5);
          p.box(51 + 5 * j, y0 + 7 * j - 3, 6, 6, c, 3);
        }
      p.text(tabs[i], 54, b.y + 55, 14, c, true);
      hits.push_back({b, [this, i] { change(i); }});
    }
    p.text(m.cfg.mode == V4 ? L"V4" : L"V2.6", 54, 690, 13, 0x96acc4, true, true);
    Choices labels;
    int idx = 0;
    for (auto &port : ports) {
      if (selected == port.name)
        idx = int(labels.size());
      labels.push_back(port.label);
    }
    choice(
        p, {118, 18, 242, 26}, labels, idx,
        [this](int i) {
          if (i < int(ports.size()))
            selected = ports[i].name;
        },
        !busy());
    button(p, {363, 18, 43, 26}, L"刷新", [this] { scan(); }, !serial.active());
    choice(
        p, {409, 18, 100, 26}, items(rates), baud,
        [this](int i) {
          baud = i;
          line.baud = rates[i];
        },
        !busy());
    button(
        p, {512, 18, 88, 26}, serial.active() ? L"关闭串口" : L"打开串口", [this] { connect(); },
        !simulation && (serial.active() || !ports.empty()));
    modeChoice(p, {604, 18, 176, 26});
    button(
        p, {784, 18, 93, 26}, simulation ? L"结束演示" : L"模拟演示", [this] { simulate(); },
        !serial.active());
    button(p, {881, 18, 93, 26}, L"保存截图", [this] { save(true); });
    int c = simulation ? 0xd77708 : serial.active() ? green : muted;
    p.box(988, 26, 10, 10, c, 5);
    p.text(simulation ? L"离线模拟" : serial.active() ? L"串口已打开" : L"未连接", 1005, 31, 14, c);
    p.text(to_wstring(m.hz(clockSeconds() - epoch)) + L" Hz", 1165, 31, 16, ink, true, true);
    String stats = L"RX    " + to_wstring(m.rx) + L" B        TX    " + to_wstring(m.tx) +
                   L" B        有效    " + to_wstring(m.valid) + L"        校验错误    " +
                   to_wstring(m.errors);
    p.text(stats, 130, 698, 12, muted, false, false, 628);
    String msg = !note.empty() && clockSeconds() < noteUntil ? note : summary() + L"   ·   ANO-Win";
    p.text(msg, 775, 698, 12, muted, false, false, 448, true, true);
  }
  void status(Paint &p) {
    gauges(p, m);
    p.box(124, 580, 540, 96);
    p.text(L"拖拽旋转视角，滚轮缩放，双击复位", 144, 601, 12, muted);
    p.text(m.hasActiveMotors() ? L"已检出电机 · 动力模式" : L"未检出电机 · 机架模式", 389, 601, 12, blue);
    p.text(m.zeroed ? L"相对姿态" : L"原始姿态", 570, 601, 12, blue);
    choice(p, {132, 621, 88, 26}, {L"X 模式", L"+ 模式"}, quad.plus, [this](int i) { quad.plus = i; });
    const wchar_t *opts[] = {L"基准轴", L"机体轴", L"背景", L"旋翼"};
    for (int i = 0; i < 4; i++) {
      bool enabled = i != 3 || m.hasActiveMotors();
      check(p, {float(227 + i * 81), 621, 80, 26}, opts[i], enabled && quad.visible[i],
            [this, i] { quad.visible[i] = !quad.visible[i]; }, enabled);
    }
    button(
        p, {552, 621, 98, 26}, m.zeroed ? L"撤销校正" : L"校正",
        [this] {
          m.zeroed = !m.zeroed;
          m.offset = m.zeroed ? m.a : Angles{};
        },
        m.hasAngles);
  }
  void wave(Paint &p) {
    p.box(124, 78, 1100, 54);
    button(p, {136, 92, 80, 26}, m.paused ? L"继续" : L"暂停", [this] { pause(); });
    button(p, {221, 92, 100, 26}, L"清空曲线", [this] { clear(); });
    check(p, {354, 92, 96, 26}, L"自动量程", m.autoRange, [this] { m.autoRange = !m.autoRange; });
    choice(
        p, {450, 92, 110, 26}, items(ranges, L"±"), range, [this](int i) { range = i; }, !m.autoRange);
    pointChoice(p, {599, 92, 105, 26});
    const wchar_t *groups[] = {L"姿态", L"九轴", L"用户", L"全清"};
    for (int i = 0; i < 4; i++)
      button(p, {float(750 + 72 * i), 92, 70, 26}, groups[i], [this, i] {
        m.enabled.reset();
        for (int j = 0; j < 20; j++)
          if ((j < 3 ? 0 : j < 12 ? 1 : 2) == i)
            m.enabled.set(j);
      });
    button(p, {1096, 92, 108, 26}, L"导出 CSV", [this] { save(false); });
    plot(p, m, ranges[range], mx, my);
    for (int i = 0; i < 20; i++)
      hits.push_back({pill(i), [this, i] { m.enabled.flip(i); }});
  }
  void logs(Paint &p) {
    p.box(124, 78, 1100, 598);
    choice(p, {146, 92, 239, 26}, filters, filter, [this](int i) {
      filter = Filter(i);
      scroll = 0;
    });
    check(p, {407, 92, 115, 26}, L"暂停刷新", m.freeze, [this] { pause(); });
    button(p, {972, 92, 110, 26}, L"复制日志", [this] { copy(); });
    button(p, {1094, 92, 110, 26}, L"统计清零", [this] { clear(); });
    const auto &log = m.visible();
    auto list = log.select(filter);
    int total = int(list.size());
    scroll = std::clamp(scroll, 0, std::max(0, total - 7));
    p.text(L"滚轮浏览    " + to_wstring(total ? scroll + 1 : 0) + L"–" +
               to_wstring(std::min(scroll + 7, total)) + L" / " + to_wstring(total),
           655, 105, 12, muted);
    p.text(L"时间 (s)", 153, 143, 13, muted);
    p.text(L"功能码", 254, 143, 13, muted);
    p.text(L"长度", 333, 143, 13, muted);
    p.text(L"校验", 400, 143, 13, muted);
    p.text(L"解析值  /  原始 HEX", 455, 143, 13, muted);
    for (int i = scroll; i < std::min(total, scroll + 7); i++) {
      const auto &r = *list[i];
      auto &frame = r.packet;
      int y0 = 176 + 49 * (i - scroll);
      p.text(num(r.t, L"%.3f"), 153, y0, 13, muted, false, true);
      p.text(L"0x" + wide(hex({frame.code()})), 254, y0, 13, blue, false, true);
      p.text(to_wstring(frame.size()), 333, y0, 13, muted, false, true);
      p.text(frame.valid ? L"OK" : L"ERR", 400, y0, 13, frame.valid ? green : red, false, true);
      p.text(wide(r.summary), 455, y0, 13, ink, false, true, 735);
      p.text(wide(hex(frame.raw)), 153, y0 + 19, 13, muted, false, true, 1030, false);
    }
    if (total > 7) {
      p.box(1196, 163, 5, 334, pale, 2);
      float thumb = std::max(20.f, 334.f * 7 / total);
      p.box(1196, 163 + (334 - thumb) * scroll / (total - 7), 5, thumb, 0x8ca4bb, 2);
    }
    p.line(146, 508, 1202, 508, 0xd8e2ee);
    p.text(L"HEX 监控   ·   最近 128 B", 150, 529, 13, blue);
    for (int i = 0; i < 4; i++)
      p.text(wide(hex(log.raw, 32 * i, 32)), 150, 560 + 27 * i, 14, muted, false, true);
  }
  void basic(Paint &p) {
    p.box(124, 78, 1100, 214);
    p.box(124, 304, 1100, 146);
    p.box(124, 462, 1100, 214);
    p.text(L"串口参数     " + summary(), 155, 114, 18);
    check(
        p, {1032, 101, 160, 26}, L"显示系统串口", showSystem,
        [this] {
          showSystem = !showSystem;
          scan();
        },
        !serial.active());
    const wchar_t *labels[] = {L"数据位", L"停止位", L"校验位", L"流控"};
    for (int i = 0; i < 4; i++)
      p.text(labels[i], 158 + i * 160, 159, 13, muted);
    choice(
        p, {155, 180, 130, 26}, {L"8", L"7", L"6", L"5"}, 8 - line.bits,
        [this](int i) { line.bits = 8 - i; }, !busy());
    choice(
        p, {315, 180, 130, 26}, {L"1", L"2"}, line.stop != 0,
        [this](int i) { line.stop = i ? TWOSTOPBITS : ONESTOPBIT; }, !busy());
    choice(
        p, {475, 180, 130, 26}, {L"无", L"奇校验", L"偶校验", L"标记", L"空格"}, line.parity,
        [this](int i) { line.parity = i; }, !busy());
    choice(
        p, {635, 180, 145, 26}, {L"关闭", L"RTS / CTS"}, line.flow, [this](int i) { line.flow = i; },
        !busy());
    check(
        p, {155, 235, 90, 26}, L"DTR", line.dtr,
        [this] {
          if (!serial.active() || serial.control(true, !line.dtr))
            line.dtr = !line.dtr;
          else
            tell(L"DTR 设置失败");
        },
        !simulation && !serial.pulsing());
    check(
        p, {265, 235, 90, 26}, L"RTS", line.flow || line.rts,
        [this] {
          if (!serial.active() || serial.control(false, !line.rts))
            line.rts = !line.rts;
          else
            tell(L"RTS 设置失败");
        },
        !simulation && !line.flow);
    button(
        p, {376, 235, 146, 26}, L"DTR 复位脉冲",
        [this] { tell(serial.pulse(line.dtr) ? L"已启动 120 ms DTR 脉冲" : L"DTR 脉冲失败"); },
        serial.active() && !serial.pulsing());
    p.text(L"串口关闭时可修改参数。DTR / RTS 默认关闭。", 555, 248, 12, muted);
    p.text(L"手动发送", 155, 341, 18);
    check(p, {155, 375, 84, 26}, L"HEX", sendHex, [this] { sendHex = !sendHex; });
    p.box(242, 375, 796, 30, pale, 4);
    p.text(inputText(), 247, 390, 14, ink, false, false, 784, false);
    button(p, {1050, 375, 116, 28}, L"发送", [this] { send(); }, serial.active());
    p.text(sendHex ? L"每字节两位十六进制，可用空格分隔" : L"按 UTF-8 原样发送，不追加换行", 242, 424,
           12, muted);
    p.text(L"USB-UART   /   接线与帧格式速查", 155, 498, 18);
    p.text(
        L"01    CH340  /  CP210x  /  FTDI  /  ST-Link      TX 接 RX，RX 接 TX，共地并确认逻辑电平一致。",
        155, 536, 14, muted);
    p.text(L"02    关闭其他串口程序，两端使用相同波特率与数据格式。常用设置为 115200 8N1、无流控。", 155,
           571, 14, muted);
    p.text(L"03    ANO V2.6     88  |  FUN  |  LEN  |  DATA  |  SUM       AF 姿态与传感器     AE "
           L"遥控与动力     A1 用户通道",
           155, 606, 14, muted);
    p.text(L"04    ANO V4        AA AA  |  FUN  |  LEN  |  DATA  |  SUM       01 姿态    02 传感器    "
           L"03 遥控    05 电源    06 电机    F1 用户通道",
           155, 641, 14, muted);
  }
  void settings(Paint &p) {
    p.box(124, 78, 1100, 222);
    p.box(124, 312, 1100, 138);
    p.box(124, 462, 1100, 214);
    p.text(L"协议解码", 160, 116, 18);
    p.text(L"协议模式", 160, 158);
    p.text(m.cfg.mode == V4 ? L"V4 整数 · 固定" : L"AF / AE 整数", 476, 158);
    p.text(L"A1 / F1 浮点", 680, 158);
    modeChoice(p, {160, 180, 265, 26});
    choice(
        p, {475, 180, 160, 26}, {L"大端", L"小端"}, m.cfg.mode != V4 && m.cfg.little,
        [this](int i) {
          m.cfg.little = i;
          restart();
        },
        m.cfg.mode != V4);
    choice(p, {680, 180, 160, 26}, {L"小端", L"大端"}, m.cfg.bigFloat, [this](int i) {
      m.cfg.bigFloat = i;
      restart();
    });
    check(p, {160, 249, 350, 26}, L"允许校验错误帧更新数据（仍计为 ERR）", m.cfg.tolerate, [this] {
      m.cfg.tolerate = !m.cfg.tolerate;
      restart();
    });
    p.text(L"3D 坐标方向", 160, 349, 18);
    for (int i = 0; i < 3; i++)
      check(p, {float(160 + i * 190), 385, 165, 26}, L"反转 " + wide(names[i]), quad.flip[i],
            [this, i] { quad.flip[i] = !quad.flip[i]; });
    p.text(L"波形采样窗口", 160, 510, 18);
    pointChoice(p, {160, 550, 145, 26});
    p.text(L"校正只影响模型与仪表。波形和 CSV 保留解码后的原始值。切换解码规则会重置会话数据。", 160,
           625, 14, muted);
  }
  bool draw(gp::Bitmap &bitmap, bool capture) {
    hits.clear();
    Paint p(bitmap, scale, scale);
    p.g.Clear(rgb(pale));
    p.g.TranslateTransform(left / scale, top / scale);
    chrome(p);
    switch (page) {
    case 0:
      status(p);
      if (capture) {
        Bytes data;
        quad.render(m.adjusted(), phase, m.hasActiveMotors(), &data);
        int w = x(664) - x(124), h = y(570) - y(78);
        if (data.size() != size_t(w) * h * 4)
          return false;
        {
          gp::Bitmap view(w, h, -4 * w, PixelFormat32bppARGB, data.data() + size_t(w) * (h - 1) * 4);
          p.g.ResetTransform();
          if (p.g.DrawImage(&view, x(124), y(78), w, h) != gp::Ok)
            return false;
        }
      }
      break;
    case 1:
      wave(p);
      break;
    case 2:
      logs(p);
      break;
    case 3:
      basic(p);
      break;
    case 4:
      settings(p);
      break;
    }
    return true;
  }
  bool key(WPARAM k) {
    bool shift = GetKeyState(VK_SHIFT) < 0;
    if (GetKeyState(VK_CONTROL) < 0) {
      if (k >= '1' && k <= '5')
        change(int(k - '1'));
      else if (k == 'O' && shift)
        connect();
      else if (k == 'S' && shift)
        save(true);
      else if (k == 'R')
        scan();
      else if (k == 'D')
        simulate();
      else if (k == 'K')
        clear();
      else if (k == 'E')
        save(false);
      else
        return false;
    } else if (GetFocus() == input && k == VK_RETURN)
      send();
    else if (GetFocus() != input && k == VK_SPACE && (page == 1 || page == 2))
      pause();
    else
      return false;
    return true;
  }
  static LRESULT CALLBACK handle(HWND h, UINT msg, WPARAM w, LPARAM l) {
    auto *app = reinterpret_cast<App *>(GetWindowLongPtrW(h, GWLP_USERDATA));
    if (msg == WM_NCCREATE) {
      app = static_cast<App *>(reinterpret_cast<CREATESTRUCTW *>(l)->lpCreateParams);
      app->win = h;
      SetWindowLongPtrW(h, GWLP_USERDATA, LONG_PTR(app));
    }
    return app ? app->message(msg, w, l) : DefWindowProcW(h, msg, w, l);
  }
  LRESULT message(UINT msg, WPARAM w, LPARAM l) {
    switch (msg) {
    case WM_ERASEBKGND:
      return 1;
    case WM_SIZE:
      layout();
      return 0;
    case WM_GETMINMAXINFO: {
      auto info = reinterpret_cast<MINMAXINFO *>(l);
      info->ptMinTrackSize = {930, 574};
      return 0;
    }
    case WM_DPICHANGED: {
      auto r = reinterpret_cast<RECT *>(l);
      SetWindowPos(win, nullptr, r->left, r->top, r->right - r->left, r->bottom - r->top,
                   SWP_NOZORDER | SWP_NOACTIVATE);
      return 0;
    }
    case WM_DEVICECHANGE:
      scanPending = true;
      return TRUE;
    case WM_MOUSEMOVE: {
      mx = (GET_X_LPARAM(l) - left) / scale;
      my = (GET_Y_LPARAM(l) - top) / scale;
      TRACKMOUSEEVENT track{sizeof(track), TME_LEAVE, win, 0};
      TrackMouseEvent(&track);
      return 0;
    }
    case WM_MOUSELEAVE:
      mx = my = -1;
      return 0;
    case WM_MOUSEWHEEL:
      if (page == 2)
        scroll = std::max(0, scroll - GET_WHEEL_DELTA_WPARAM(w) / 120 * 3);
      else if (page == 0)
        quad.zoom(GET_WHEEL_DELTA_WPARAM(w));
      return 0;
    case WM_LBUTTONDOWN: {
      SetFocus(win);
      float a = (GET_X_LPARAM(l) - left) / scale, b = (GET_Y_LPARAM(l) - top) / scale;
      for (auto &hit : hits)
        if (hit.box.contains(a, b)) {
          // Menus and dialogs dispatch nested paint messages. Keep the callback alive.
          auto action = hit.action;
          action();
          InvalidateRect(win, nullptr, FALSE);
          break;
        }
      return 0;
    }
    case WM_PAINT: {
      PAINTSTRUCT ps;
      HDC dc = BeginPaint(win, &ps);
      if (back && !IsIconic(win)) {
        draw(*back, false);
        gp::Graphics out(dc);
        out.SetCompositingMode(gp::CompositingModeSourceCopy);
        out.DrawImage(back.get(), 0, 0, width, height);
      }
      EndPaint(win, &ps);
      return 0;
    }
    case WM_DESTROY:
      prefs(true);
      serial.close();
      quad.close();
      back.reset();
      if (font)
        DeleteObject(font);
      PostQuitMessage(0);
      return 0;
    }
    return DefWindowProcW(win, msg, w, l);
  }

public:
  int run(HINSTANCE inst, int show) {
    args();
    scan();
    WNDCLASSEXW wc{};
    wc.cbSize = sizeof wc;
    wc.hInstance = inst;
    wc.lpfnWndProc = handle;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.hIcon = LoadIconW(inst, MAKEINTRESOURCEW(101));
    wc.lpszClassName = L"ANO.Monitor";
    if (!RegisterClassExW(&wc))
      return 1;
    RECT work{};
    SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
    double initialScale = std::min({GetDpiForSystem() / 96., (work.right - work.left - 32) / 1240.,
                                    (work.bottom - work.top - 72) / 720.});
    DWORD style = WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN;
    RECT r{0, 0, LONG(1240 * initialScale), LONG(720 * initialScale)};
    AdjustWindowRectExForDpi(&r, style, FALSE, 0, GetDpiForSystem());
    int w = r.right - r.left, h = r.bottom - r.top;
    if (!CreateWindowW(wc.lpszClassName, L"ANO-Win 2.1   ·   四轴姿态上位机", style,
                       (work.left + work.right - w) / 2, (work.top + work.bottom - h) / 2, w, h, nullptr,
                       nullptr, inst, this))
      return 1;
    input = CreateWindowExW(WS_EX_CLIENTEDGE, L"EDIT", L"", WS_CHILD | ES_AUTOHSCROLL, 0, 0, 1, 1, win,
                            nullptr, inst, nullptr);
    if (!input || !quad.create(win, inst)) {
      MessageBoxW(win, L"界面初始化失败，请检查 OpenGL 支持。", L"ANO-Win", MB_ICONERROR);
      DestroyWindow(win);
      return 1;
    }
    layout();
    ShowWindow(win, show);
    UpdateWindow(win);
    // Wait on input and the next 60 Hz deadline without a busy loop.
    HANDLE timer = CreateWaitableTimerExW(nullptr, nullptr, 0x2, TIMER_ALL_ACCESS);
    if (!timer)
      timer = CreateWaitableTimerW(nullptr, FALSE, nullptr);
    double deadline = clockSeconds();
    for (;;) {
      MSG msg;
      while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
        if (msg.message == WM_QUIT) {
          if (timer)
            CloseHandle(timer);
          return int(msg.wParam);
        }
        if (msg.message == WM_KEYDOWN) {
          bool repeat = (msg.lParam & (1LL << 30)) != 0;
          if (repeat && (GetKeyState(VK_CONTROL) < 0 || msg.wParam == VK_RETURN ||
                         (msg.wParam == VK_SPACE && GetFocus() != input)))
            continue;
          if (key(msg.wParam))
            continue;
        }
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
      }
      double now = clockSeconds();
      if (now >= deadline) {
        tick();
        deadline += 1. / 60;
        if (deadline < now)
          deadline = now + 1. / 60;
        continue;
      }
      LARGE_INTEGER due;
      due.QuadPart = -std::max(1LL, static_cast<long long>((deadline - now) * 1e7));
      if (timer && SetWaitableTimer(timer, &due, 0, nullptr, nullptr, FALSE))
        MsgWaitForMultipleObjectsEx(1, &timer, INFINITE, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
      else
        MsgWaitForMultipleObjectsEx(0, nullptr, 1, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
    }
  }
};
} // namespace ano

int WINAPI WinMain(HINSTANCE instance, HINSTANCE, LPSTR, int show) {
  Gdiplus::GdiplusStartupInput input;
  ULONG_PTR token;
  if (Gdiplus::GdiplusStartup(&token, &input, nullptr) != Gdiplus::Ok)
    return 1;
  INITCOMMONCONTROLSEX controls{sizeof controls, ICC_STANDARD_CLASSES};
  InitCommonControlsEx(&controls);
  int result = ano::App{}.run(instance, show);
  Gdiplus::GdiplusShutdown(token);
  return result;
}
