#pragma once
#include "WinSerial.hpp"
#include <gdiplus.h>
#include <memory>

namespace ano {
namespace gp = Gdiplus;
using Pt = gp::PointF;
using std::to_wstring;
constexpr int ink = 0x152d45, muted = 0x50667e, blue = 0x1264ce, paper = 0xffffff, pale = 0xedf2f8,
              dark = 0x0b192c, green = 0x008766, red = 0xcd3448;
constexpr int palette[] = {0x32e2b7, 0xff994c, 0x6ca7ff, 0xdf89ff, 0xf6db56, 0xff6789, 0xceddff,
                           0x70ded7, 0x92da52, 0xaaaaff, 0xe49c72, 0xd0d973, 0xf178cb, 0x81c8ed,
                           0xfad47b, 0xb5acff, 0xeff8ff, 0x77ffb3, 0xe98976, 0x88a0db};
constexpr const wchar_t *axes[] = {L"ROLL", L"PITCH", L"YAW"};
constexpr int axisColor[] = {palette[1], palette[0], palette[2]};
inline String wide(const std::string &s) {
  return {s.begin(), s.end()};
}
inline String num(double d, const wchar_t *fmt = L"%.2f") {
  wchar_t s[80]{};
  swprintf(s, 80, fmt, d);
  return std::isfinite(d) ? s : L"—";
}
struct Rect {
  float x, y, w, h;
  bool contains(float a, float b) const { return a >= x && b >= y && a < x + w && b < y + h; }
};
inline gp::Color rgb(int c) {
  return gp::Color(0xff000000u | unsigned(c));
}
struct Paint {
  gp::Graphics g;
  std::map<int, std::unique_ptr<gp::Font>> fonts;
  Paint(gp::Bitmap &image, float sx, float sy) : g(&image) {
    g.SetPageUnit(gp::UnitPixel);
    g.ScaleTransform(sx, sy);
    g.SetSmoothingMode(gp::SmoothingModeAntiAlias);
    g.SetTextRenderingHint(gp::TextRenderingHintAntiAliasGridFit);
  }
  void box(float x, float y, float w, float h, int c = paper, float r = 9, int border = -1) {
    if (w <= 0 || h <= 0)
      return;
    float d = std::min({2 * r, w, h});
    gp::SolidBrush fill(rgb(c));
    if (d < 1) {
      g.FillRectangle(&fill, x, y, w, h);
      return;
    }
    gp::GraphicsPath p;
    p.AddArc(x, y, d, d, 180, 90);
    p.AddArc(x + w - d, y, d, d, 270, 90);
    p.AddArc(x + w - d, y + h - d, d, d, 0, 90);
    p.AddArc(x, y + h - d, d, d, 90, 90);
    p.CloseFigure();
    g.FillPath(&fill, &p);
    if (border >= 0 || (c == paper && w > 60)) {
      gp::Pen pen(rgb(border < 0 ? 0xd8e2ee : border), .85f);
      g.DrawPath(&pen, &p);
    }
  }
  void line(float x, float y, float a, float b, int c, float w = 1) {
    gp::Pen pen(rgb(c), w);
    g.DrawLine(&pen, x, y, a, b);
  }
  void text(const String &s, float x, float y, int size = 13, int c = ink, bool center = false,
            bool mono = false, float width = 0, bool bold = true, bool right = false) {
    int key = size * 4 + mono * 2 + bold;
    auto &font = fonts[key];
    if (!font) {
      int style = bold ? gp::FontStyleBold : gp::FontStyleRegular;
      font.reset(
          new gp::Font(mono ? L"Consolas" : L"Microsoft YaHei UI", float(size), style, gp::UnitPixel));
      if (!font->IsAvailable())
        font.reset(new gp::Font(L"Segoe UI", float(size), style, gp::UnitPixel));
    }
    gp::StringFormat fmt;
    fmt.SetLineAlignment(gp::StringAlignmentCenter);
    fmt.SetAlignment(right    ? gp::StringAlignmentFar
                     : center ? gp::StringAlignmentCenter
                              : gp::StringAlignmentNear);
    fmt.SetFormatFlags(gp::StringFormatFlagsNoWrap);
    fmt.SetTrimming(gp::StringTrimmingEllipsisCharacter);
    gp::SolidBrush brush(rgb(c));
    if (width > 0)
      g.DrawString(s.c_str(), -1, font.get(),
                   gp::RectF(center ? x - width / 2 : x, y - size, width, size * 2.f), &fmt, &brush);
    else
      g.DrawString(s.c_str(), -1, font.get(), Pt(x, y), &fmt, &brush);
  }
};
} // namespace ano
