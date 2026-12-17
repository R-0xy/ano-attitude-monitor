#pragma once
#include "Paint.hpp"
#include "quad_mesh_data.h"
#include <GL/gl.h>
#include <windowsx.h>

namespace ano {
class QuadGL {
  HWND window = nullptr;
  HDC dc = nullptr;
  HGLRC context = nullptr;
  int width = 1, height = 1;
  double az = .14, el = 1., distance = 8;
  POINT drag{};
  GLuint tex = 0;
  int texW = 0, storageW = 0, storageH = 0;
  std::vector<Byte> overlay;
  Angles last{NAN, NAN, NAN};
  static LRESULT CALLBACK handle(HWND h, UINT msg, WPARAM w, LPARAM l) {
    auto *q = reinterpret_cast<QuadGL *>(GetWindowLongPtrW(h, GWLP_USERDATA));
    if (msg == WM_NCCREATE) {
      q = static_cast<QuadGL *>(reinterpret_cast<CREATESTRUCTW *>(l)->lpCreateParams);
      SetWindowLongPtrW(h, GWLP_USERDATA, LONG_PTR(q));
    }
    if (!q)
      return DefWindowProcW(h, msg, w, l);
    POINT pos{GET_X_LPARAM(l), GET_Y_LPARAM(l)};
    switch (msg) {
    case WM_ERASEBKGND:
      return 1;
    case WM_PAINT: {
      PAINTSTRUCT ps;
      BeginPaint(h, &ps);
      EndPaint(h, &ps);
      return 0;
    }
    case WM_LBUTTONDBLCLK:
      q->preset(3);
      return 0;
    case WM_LBUTTONDOWN: {
      SetFocus(GetParent(h));
      double x = 540. * pos.x / q->width - 272, y = 492. * pos.y / q->height;
      if (y >= 11 && y <= 45 && x >= 0 && x < 252)
        q->preset(int(x / 63));
      else {
        q->drag = pos;
        SetCapture(h);
      }
      return 0;
    }
    case WM_MOUSEMOVE:
      if (GetCapture() == h) {
        q->az -= (pos.x - q->drag.x) * 5.4 / q->width;
        q->el = std::clamp(q->el + (pos.y - q->drag.y) * 4.92 / q->height, -1.45, 1.45);
        q->drag = pos;
      }
      return 0;
    case WM_LBUTTONUP:
      if (GetCapture() == h)
        ReleaseCapture();
      return 0;
    case WM_MOUSEWHEEL:
      q->zoom(GET_WHEEL_DELTA_WPARAM(w));
      return 0;
    }
    return DefWindowProcW(h, msg, w, l);
  }
  void preset(int i) {
    az = i == 1 || i == 2 ? 0 : .14;
    el = i == 2 ? 1.45 : i == 1 ? .1 : 1.;
    if (i == 3)
      distance = 8;
  }
  static void grid() {
    glBegin(GL_LINES);
    for (int i = -10; i <= 10; i++) {
      float p = .5f * i;
      glColor3ub(24, 70, 95);
      glVertex3f(p, -2.1, -5);
      glVertex3f(p, -2.1, 5);
      glVertex3f(-5, -2.1, p);
      glVertex3f(5, -2.1, p);
      glColor3ub(53, 70, 90);
      glVertex3f(p, -2.1, -5);
      glVertex3f(p, 7.9, -5);
      glVertex3f(-5, p + 2.9, -5);
      glVertex3f(5, p + 2.9, -5);
      glColor3ub(119, 73, 43);
      glVertex3f(-5, -2.1, p);
      glVertex3f(-5, 7.9, p);
      glVertex3f(-5, p + 2.9, -5);
      glVertex3f(-5, p + 2.9, 5);
    }
    glEnd();
  }
  void axis(bool local) const {
    double len = local ? 2.15 : 2.55;
    glLineWidth(float(std::max(1., (local ? 3. : 1.5) * width / 540)));
    for (int i = 0; i < 3; i++) {
      glPushMatrix();
      if (i == 0)
        glRotated(-90, 0, 0, 1);
      if (i == 2)
        glRotated(-90, 1, 0, 0);
      constexpr int colors[] = {0xff8599, 0x8be8ba, 0x81cfff, 0xff334b, 0x2ded84, 0x358bff};
      int c = colors[i + 3 * local];
      glColor3ub(Byte(c >> 16), Byte(c >> 8), Byte(c));
      glBegin(GL_LINES);
      glVertex3d(0, -.5 * len, 0);
      glVertex3d(0, len, 0);
      glEnd();
      glBegin(GL_TRIANGLE_FAN);
      glVertex3d(0, len + .12, 0);
      for (int n = 0; n <= 12; n++)
        glVertex3d(.055 * cos(n * pi / 6), len - .09, .055 * sin(n * pi / 6));
      glEnd();
      glPopMatrix();
    }
    glLineWidth(1);
  }
  static void light(GLenum id, float x, float y, float z, float r, float g, float b) {
    GLfloat pos[]{x, y, z, 0}, tint[]{r, g, b, 1};
    glEnable(id);
    glLightfv(id, GL_POSITION, pos);
    glLightfv(id, GL_DIFFUSE, tint);
    glLightfv(id, GL_SPECULAR, tint);
  }
  // Use native 32-bit element indices so byte runs in the packed 16-bit
  // triangle list do not get misidentified as UI text by strings(1).
  static constexpr auto elements() {
    std::array<uint32_t, QUAD_INDEX_COUNT> out{};
    for (size_t i = 0; i < out.size(); ++i)
      out[i] = quad_indices[i];
    return out;
  }
  static constexpr int motorsPart = 2, firstProp = 3;
  void mesh(double phase, bool powered) const {
    static const auto indices = elements();
    glEnable(GL_LIGHTING);
    glShadeModel(GL_SMOOTH);
    glEnableClientState(GL_VERTEX_ARRAY);
    glEnableClientState(GL_NORMAL_ARRAY);
    glVertexPointer(3, GL_FLOAT, sizeof(QuadVertex), quad_vertices[0].position);
    glNormalPointer(GL_FLOAT, sizeof(QuadVertex), quad_vertices[0].normal);
    for (auto d : quad_draws) {
      if ((!powered && d.part >= motorsPart) || (!visible[3] && d.part >= firstProp))
        continue;
      glPushMatrix();
      if (d.part && !plus)
        glRotated(45, 0, 1, 0);
      if (d.part >= firstProp) {
        int rotor = d.part - firstProp;
        auto p = quad_parts[d.part].pivot;
        glTranslatef(p[0], p[1], p[2]);
        glRotated((.23 + .82 * rotor + (rotor % 2 ? -phase : phase)) * 180 / pi, 0, 1, 0);
      }
      const auto &m = quad_materials[d.material];
      GLfloat diffuse[4]{0, 0, 0, m.opacity}, spec[4]{0, 0, 0, 1}, glow[4]{0, 0, 0, 1};
      for (int i = 0; i < 3; i++) {
        diffuse[i] = powf(m.color[i], 1 / 2.2f);
        spec[i] = m.specular * (.5f + m.metallic * diffuse[i]);
        glow[i] = m.emission[i];
      }
      glMaterialfv(GL_FRONT_AND_BACK, GL_AMBIENT_AND_DIFFUSE, diffuse);
      glMaterialfv(GL_FRONT_AND_BACK, GL_SPECULAR, spec);
      glMaterialfv(GL_FRONT_AND_BACK, GL_EMISSION, glow);
      glMaterialf(GL_FRONT_AND_BACK, GL_SHININESS, 4 + 100 * (1 - m.roughness));
      glDepthMask(m.opacity >= 1 ? GL_TRUE : GL_FALSE);
      glDrawElements(GL_TRIANGLES, d.count, GL_UNSIGNED_INT, indices.data() + d.first);
      glPopMatrix();
    }
    glDepthMask(GL_TRUE);
    glDisableClientState(GL_NORMAL_ARRAY);
    glDisableClientState(GL_VERTEX_ARRAY);
    glDisable(GL_LIGHTING);
  }
  // A cached premultiplied GDI+ overlay is drawn in the back buffer before capture.
  void hud(Angles a) {
    int w = width > 1080 ? 1620 : width > 540 ? 1080 : 540, h = w / 4;
    glEnable(GL_TEXTURE_2D);
    glBindTexture(GL_TEXTURE_2D, tex);
    if (w != texW || a.pitch != last.pitch || a.roll != last.roll || a.yaw != last.yaw) {
      bool resize = w != texW;
      texW = w;
      last = a;
      overlay.assign(w * h * 4, 0);
      {
        gp::Bitmap bmp(w, h, w * 4, PixelFormat32bppPARGB, overlay.data());
        Paint p(bmp, w / 540.f, w / 540.f);
        p.box(14, 14, 184, 114, dark, 9, 0x46617d);
        p.text(L"3D_SHOW", 28, 32, 13, paper, false, true);
        double values[]{a.roll, a.pitch, a.yaw};
        for (int i = 0; i < 3; i++) {
          p.text(axes[i], 28, 58 + 24 * i, 16, axisColor[i], false, true);
          p.text(num(values[i], L"%+7.2f°"), 92, 58 + 24 * i, 16, axisColor[i], false, true);
        }
        p.box(270, 11, 256, 34, 0x233e5a, 7, 0x506984);
        const wchar_t *labels[] = {L"斜视", L"尾视", L"俯视", L"复位"};
        for (int i = 0; i < 4; i++) {
          p.box(273 + 63 * i, 15, 61, 26, 0x354f69, 5);
          p.text(labels[i], 303 + 63 * i, 28, 12, paper, true);
        }
      }
      for (size_t i = 0; i < overlay.size(); i += 4)
        std::swap(overlay[i], overlay[i + 2]);
      if (resize) {
        // Power-of-two storage also works with Microsoft's OpenGL 1.1 implementation.
        int x = 1, y = 1;
        while (x < w)
          x *= 2;
        while (y < h)
          y *= 2;
        storageW = x;
        storageH = y;
        glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, x, y, 0, GL_RGBA, GL_UNSIGNED_BYTE, nullptr);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
      }
      glTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, w, h, GL_RGBA, GL_UNSIGNED_BYTE, overlay.data());
    }
    glMatrixMode(GL_PROJECTION);
    glLoadIdentity();
    glOrtho(0, 540, 492, 0, -1, 1);
    glMatrixMode(GL_MODELVIEW);
    glLoadIdentity();
    glDisable(GL_DEPTH_TEST);
    glBlendFunc(GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
    glColor4f(1, 1, 1, 1);
    double u = w / double(storageW), v = h / double(storageH);
    glBegin(GL_QUADS);
    glTexCoord2d(0, 0);
    glVertex2d(0, 0);
    glTexCoord2d(u, 0);
    glVertex2d(540, 0);
    glTexCoord2d(u, v);
    glVertex2d(540, 135);
    glTexCoord2d(0, v);
    glVertex2d(0, 135);
    glEnd();
    glDisable(GL_TEXTURE_2D);
  }

public:
  bool plus = false, visible[4]{true, true, true, true}, flip[3]{};
  void zoom(int delta) { distance = std::clamp(distance * exp(-delta / 1400.), 4., 18.); }
  bool create(HWND parent, HINSTANCE instance) {
    WNDCLASSW wc{};
    wc.hInstance = instance;
    wc.style = CS_OWNDC | CS_DBLCLKS;
    wc.lpfnWndProc = handle;
    wc.lpszClassName = L"ANO.QuadGL";
    wc.hCursor = LoadCursorW(nullptr, IDC_HAND);
    RegisterClassW(&wc);
    window = CreateWindowW(wc.lpszClassName, L"", WS_CHILD | WS_CLIPSIBLINGS, 0, 0, 1, 1, parent,
                           nullptr, instance, this);
    if (!window)
      return false;
    dc = GetDC(window);
    PIXELFORMATDESCRIPTOR p{};
    p.nSize = sizeof p;
    p.nVersion = 1;
    p.dwFlags = PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER;
    p.iPixelType = PFD_TYPE_RGBA;
    p.cColorBits = 32;
    p.cDepthBits = 24;
    p.iLayerType = PFD_MAIN_PLANE;
    int format = ChoosePixelFormat(dc, &p);
    if (!format || !SetPixelFormat(dc, format, &p))
      return false;
    context = wglCreateContext(dc);
    if (!context || !wglMakeCurrent(dc, context))
      return false;
    glGenTextures(1, &tex);
    return true;
  }
  void close() {
    if (context) {
      wglMakeCurrent(nullptr, nullptr);
      wglDeleteContext(context);
      context = nullptr;
    }
    if (dc) {
      ReleaseDC(window, dc);
      dc = nullptr;
    }
  }
  void layout(int x, int y, int w, int h, bool show) {
    width = std::max(1, w);
    height = std::max(1, h);
    if (window)
      SetWindowPos(window, nullptr, x, y, width, height,
                   SWP_NOZORDER | SWP_NOACTIVATE | (show ? SWP_SHOWWINDOW : SWP_HIDEWINDOW));
  }
  void render(Angles a, double phase, bool powered, Bytes *capture = nullptr) {
    if (!context || !wglMakeCurrent(dc, context))
      return;
    glViewport(0, 0, width, height);
    glClearColor(.043, .09, .157, 1);
    glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);
    glEnable(GL_DEPTH_TEST);
    glEnable(GL_BLEND);
    glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
    glMatrixMode(GL_PROJECTION);
    glLoadIdentity();
    double f = tan(23 * pi / 180) * .2, fx = f * width / height;
    glFrustum(-fx, fx, -f, f, .2, 60);
    glMatrixMode(GL_MODELVIEW);
    glLoadIdentity();
    glTranslated(0, 0, -distance);
    glRotated(el * 180 / pi, 1, 0, 0);
    glRotated(-az * 180 / pi, 0, 1, 0);
    if (visible[2])
      grid();
    if (visible[0])
      axis(false);
    light(GL_LIGHT0, -4, 7, 3, .8, .74, .68);
    light(GL_LIGHT1, 5, 2, 3, .32, .44, .52);
    light(GL_LIGHT2, 1, 3, -5, .52, .7, .8);
    auto q =
        attitude({flip[0] ? -a.pitch : a.pitch, flip[1] ? -a.roll : a.roll, flip[2] ? -a.yaw : a.yaw});
    if (std::abs(q.w) < 1)
      glRotated(360 / pi * acos(q.w), q.x, q.y, q.z);
    mesh(phase, powered);
    if (visible[1])
      axis(true);
    hud(a);
    if (capture) {
      capture->resize(size_t(width) * height * 4);
      glGetError();
      glReadBuffer(GL_BACK);
      glReadPixels(0, 0, width, height, GL_RGBA, GL_UNSIGNED_BYTE, capture->data());
      if (glGetError() != GL_NO_ERROR)
        capture->clear();
      for (size_t i = 0; i < capture->size(); i += 4) {
        std::swap((*capture)[i], (*capture)[i + 2]);
        (*capture)[i + 3] = 255;
      }
    }
    SwapBuffers(dc);
  }
};
} // namespace ano
