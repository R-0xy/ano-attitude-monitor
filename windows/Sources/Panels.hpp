#pragma once
#include "Paint.hpp"

namespace ano {
inline void gauges(Paint &p, const Model &m) {
  auto a = m.adjusted();
  double values[]{a.roll, a.pitch, a.yaw};
  for (int i = 0; i < 3; i++) {
    float x = 783, y = 164 + i * 202;
    int tint = i == 0 ? 0xd85208 : i == 1 ? green : blue;
    p.box(678, y - 86, 210, 194);
    p.text(axes[i], x, y - 69, 14, tint, true, true);
    p.box(x - 56, y - 56, 112, 112, 0xf4f7fb, 56);
    auto point = [&](double b, float d) { return Pt(x + d * cos(b), y - d * sin(b)); };
    for (int k = 0; k < 72; k++) {
      double b = k * pi / 36;
      bool major = k % 9 == 0;
      Pt u = point(b, major ? 47 : 52), v = point(b, 56);
      p.line(u.X, u.Y, v.X, v.Y, major ? ink : 0x8496ab, major ? 2 : 1);
      if (major && i == 2) {
        const wchar_t *label[] = {L"E", L"NE", L"N", L"NW", L"W", L"SW", L"S", L"SE"};
        u = point(b, 36);
        p.text(label[k / 9], u.X, u.Y, k == 18 ? 13 : 10, k == 18 ? red : ink, true);
      }
    }
    if (i != 2) {
      p.line(x - 42, y, x + 42, y, 0x92a0b8);
      for (int deg : {-45, 0, 45}) {
        auto pos = point(deg * pi / 180, 70);
        p.text(deg == 45 ? L"+45" : to_wstring(deg), pos.X, pos.Y, 11, muted, true, true);
      }
    }
    double b = (i == 2 ? 90 - values[i] : values[i]) * pi / 180;
    Pt points[]{point(b, i == 2 ? 29 : 54), point(b + pi / 2, 3.8), point(b, i == 2 ? -19 : -54),
                point(b - pi / 2, 3.8)};
    gp::SolidBrush brush(rgb(axisColor[i]));
    gp::Pen pen(rgb(tint));
    p.g.FillPolygon(&brush, points, 4);
    p.g.DrawPolygon(&pen, points, 4);
    p.line(x, y, points[2].X, points[2].Y, ink, 2.4);
    p.box(x - 6, y - 6, 12, 12, ink, 6);
    p.box(x - 2, y - 2, 4, 4, paper, 2);
    p.text(num(values[i], L"%+.2f°"), x, y + 81, 27, tint, true, true);
  }
  p.box(900, 78, 324, 172);
  p.text(L"原始 int16", 1062, 235, 11, muted, true);
  const wchar_t *labels[] = {L"ACC", L"GYRO", L"MAG"};
  for (int col = 0; col < 3; col++) {
    float x = 944 + 92 * col;
    p.text(labels[col], x + 43, 101, 14, muted, true, true);
    for (int row = 0; row < 3; row++) {
      float y = 136 + 36 * row;
      if (!col)
        p.text(String(1, L"XYZ"[row]), 926, y, 13, muted, true, true);
      p.box(x, y - 15, 86, 30, pale, 5);
      p.text(m.hasImu ? to_wstring(m.sensors[col * 3 + row]) : L"—", x + 43, y, 17, ink, true, true);
    }
  }
  p.box(900, 262, 324, 276);
  p.text(L"RC    遥控通道", 918, 285, 14);
  String code = m.cfg.mode == V4 ? L"03" : L"AE";
  p.text(m.hasRC ? L"0x" + code : L"未收 " + code + L" · 基准值", 1150, 285, 11, muted, true);
  const wchar_t *rc[] = {L"THROT", L"YAW",  L"ROLL", L"PITCH", L"AUX1",
                         L"AUX2",  L"AUX3", L"AUX4", L"AUX5"};
  for (int i = 0; i < 9; i++) {
    int y = 316 + i * 25;
    p.text(rc[i], 918, y, 12, muted, false, true);
    p.box(974, y - 5, 173, 10, pale, 3);
    p.box(974, y - 5, std::clamp((m.rc[i] - 1000) * .173f, 2.f, 173.f), 10, i < 4 ? 0x109c88 : 0x64b7ab,
          3);
    p.text(to_wstring(m.rc[i]), 1184, y, 13, ink, true, true);
  }
  p.box(900, 550, 202, 126);
  p.text(L"电机 PWM", 916, 570);
  p.text(m.pwmBase() ? L"1000–2000 µs" : L"0–1000", 1044, 570, 11, muted, true, true);
  for (int i = 0; i < 4; i++) {
    int x = 934 + 44 * i;
    float h = std::clamp((m.motors[i] - m.pwmBase()) * .045f, 0.f, 45.f);
    p.box(x - 11, 600, 22, 45, pale, 3);
    p.box(x - 11, 645 - h, 22, h, 0xee8532, 2);
    p.text(m.hasPWM ? to_wstring(m.motors[i]) : L"—", x, 592, 11, ink, true, true);
    p.text(L"M" + to_wstring(i + 1), x, 660, 11, muted, true, true);
  }
  p.box(1114, 550, 110, 126);
  double v = m.voltage / m.cells();
  int color = v < 3.4 ? red : v < 3.65 ? 0xdf8c0d : green;
  p.text(m.voltage < 0 ? L"电压" : L"电压 · " + to_wstring(m.cells()) + L"S", 1169, 570, 13, ink, true);
  float h = std::clamp(v / 4.2, 0., 1.) * 58;
  p.box(1154, 586, 30, 58, pale, 4);
  p.box(1154, 644 - h, 30, h, color, 4);
  p.text(m.voltage < 0 ? L"—" : num(m.voltage) + L" V", 1169, 660, 15,
         m.voltage >= 0 && v < 3.65 ? color : ink, true, true);
}

inline Rect pill(int i) {
  float step = 1064.f / (i < 12 ? 6 : 8);
  return {146 + (i < 12 ? i % 6 : i - 12) * step, float(537 + std::min(i / 6, 2) * 45), step - 8, 34};
}
inline void plot(Paint &p, const Model &m, double range, float mx, float my) {
  p.box(124, 144, 1100, 532, dark);
  p.text(L"实时波形", 146, 169, 16, paper);
  p.text(m.paused ? L"暂停" : to_wstring(m.enabled.count()) + L" / 20 通道", 240, 169, 12, 0xb5c6d9);
  p.text(L"采样点    " + to_wstring(m.samples.size()) + L" / " + to_wstring(m.limit), 1108, 169, 12,
         0xb5c6d9, true);
  if (m.autoRange) {
    double peak = 0;
    for (auto &s : m.samples)
      for (int i = 0; i < 20; i++)
        if (m.enabled[i] && std::isfinite(s.data[i]))
          peak = std::max(peak, std::abs(s.data[i]));
    range = niceScale(peak * 1.06);
  }
  for (int i = -4; i <= 4; i++) {
    float y = 341 - i * 35.75f;
    p.line(212, y, 1186, y, i == 0 ? 0x708499 : 0x263b54);
    if (i % 2 == 0)
      p.text(num(i * range / 4, L"%.4g"), 167, y, 12, 0xbdd0e8, true, true);
  }
  double first = m.samples.empty() ? 0 : m.samples.front().t;
  double duration = m.samples.empty() ? 0 : m.samples.back().t - first;
  auto px = [&](double t) -> float { return duration > 0 ? 212 + 974 * (t - first) / duration : 212; };
  for (int i = 0; i <= 10; i++) {
    float x = 212 + i * 97.4f;
    p.line(x, 198, x, 484, 0x263b54);
    if (!m.samples.empty() && (!i || duration >= .1 || (duration > 0 && i == 10)))
      p.text(num(first + duration * i / 10, duration >= .1 ? L"%.2fs" : L"%.5fs"), x, 507, 11, 0xaec1d7,
             true, true);
  }
  p.g.SetClip(gp::RectF(211, 198, 976, 286));
  std::vector<Pt> line;
  line.reserve(m.samples.size());
  for (int i = 0; i < 20; i++)
    if (m.enabled[i]) {
      gp::Pen pen(rgb(palette[i]), 2);
      pen.SetLineJoin(gp::LineJoinRound);
      auto flush = [&]() {
        if (line.size() > 1 && duration > 0)
          p.g.DrawLines(&pen, line.data(), int(line.size()));
        else
          for (auto pt : line)
            p.box(pt.X - 2, pt.Y - 2, 4, 4, palette[i], 2);
        line.clear();
      };
      for (auto &s : m.samples) {
        double v = s.data[i];
        if (!std::isfinite(v)) {
          flush();
          continue;
        }
        line.emplace_back(px(s.t), float(341 - 143 * std::clamp(v / range, -3., 3.)));
      }
      flush();
    }
  p.g.ResetClip();
  for (int i = 0; i < 20; i++) {
    auto b = pill(i);
    int c = palette[i];
    bool on = m.enabled[i];
    float y = b.y + 17;
    p.box(b.x, b.y, b.w, b.h, on ? 0x183449 : 0x152840, 17, on ? c : 0x2d425b);
    p.box(b.x + 11, y - 3.5, 7, 7, c, 3.5);
    p.text(wide(names[i]), b.x + 24, y, 12, on ? c : 0xc0d1e5, false, true);
    double v = m.samples.empty() ? NAN : m.samples.back().data[i];
    String val = num(v, i >= 3 && i < 12 ? L"%.5g" : L"%.2f");
    if (val.size() > 8 || (i >= 12 && v != 0 && std::abs(v) < .01))
      val = num(v, L"%.1e");
    p.text(val, b.x + b.w - 37, y, 12, on ? paper : 0xa9bdd5, true, true);
  }
  if (m.samples.empty() || !Rect{212, 198, 974, 286}.contains(mx, my))
    return;
  auto it = std::min_element(m.samples.begin(), m.samples.end(), [&](auto &a, auto &b) {
    return std::abs(px(a.t) - mx) < std::abs(px(b.t) - mx);
  });
  float x = px(it->t);
  gp::Pen cursor(rgb(0xc6d6ee));
  cursor.SetDashStyle(gp::DashStyleDash);
  p.g.DrawLine(&cursor, x, 198.f, x, 484.f);
  p.g.DrawLine(&cursor, 212.f, my, 1186.f, my);
  int count = int(m.enabled.count());
  float width = count > 10 ? 410 : 208, left = x + width + 18 < 1186 ? x + 12 : x - width - 12;
  p.box(left, 208, width, 43 + std::min(count, 10) * 21, 0x081526, 9, 0x769bc4);
  p.text(num(it->t, L"t = %.6f s"), left + 14, 230, 12, paper, false, true);
  int n = 0;
  for (int i = 0; i < 20; i++)
    if (m.enabled[i]) {
      float x0 = left + (n / 10) * 202, y = 253 + (n % 10) * 21;
      p.text(wide(names[i]), x0 + 14, y, 12, palette[i], false, true);
      p.text(num(it->data[i], L"%.8g"), x0 + 79, y, 12, paper, false, true);
      ++n;
    }
}
} // namespace ano
