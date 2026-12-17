#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <numeric>
#include <vector>

namespace ano {
using Byte = uint8_t;
using Bytes = std::vector<Byte>;
enum Mode { PRY, RPY, V4 };
#ifdef ANO_DEFAULT_PRY
constexpr Mode initial = PRY;
#else
constexpr Mode initial = RPY;
#endif
struct Config {
  Mode mode = initial;
  bool little = false, bigFloat = false, tolerate = false;
};
constexpr double pi = 3.141592653589793;
struct Angles {
  double pitch = 0, roll = 0, yaw = 0;
};
struct Vec {
  double x, y, z;
};
struct Quaternion {
  double w, x, y, z;
  Quaternion inverse() const { return {w, -x, -y, -z}; }
  Quaternion operator*(Quaternion b) const {
    return {w * b.w - x * b.x - y * b.y - z * b.z, w * b.x + x * b.w + y * b.z - z * b.y,
            w * b.y - x * b.z + y * b.w + z * b.x, w * b.z + x * b.y - y * b.x + z * b.w};
  }
  Vec act(Vec v) const {
    auto q = *this * Quaternion{0, v.x, v.y, v.z} * inverse();
    return {q.x, q.y, q.z};
  }
};
// Y up, nose along -Z. Apply yaw, then intrinsic pitch and roll.
inline Quaternion attitude(Angles a) {
  double y = -a.yaw * pi / 360, p = -a.pitch * pi / 360, r = -a.roll * pi / 360;
  return Quaternion{cos(y), 0, sin(y), 0} * Quaternion{cos(p), sin(p), 0, 0} *
         Quaternion{cos(r), 0, 0, sin(r)};
}
inline bool accepts(bool v4, Byte code, int n) {
  if (code == (v4 ? 0xf1 : 0xa1))
    return n >= 4 && n <= 32 && n % 4 == 0;
  if (!v4)
    return (code == 0xaf || code == 0xae) && n == 28;
  switch (code) {
  case 1:
    return n == 12;
  case 2:
    return n == 18;
  case 3:
    return n == 20;
  case 5:
    return n == 4 || n == 6;
  case 6:
    return n == 8;
  default:
    return false;
  }
}
inline Byte checksum(const Bytes &b, size_t n) {
  return Byte(std::accumulate(b.begin(), b.begin() + n, 0u));
}
struct Packet {
  Bytes raw;
  bool valid;
  size_t start() const { return raw[0] == 0x88 ? 3 : 4; }
  Byte code() const { return raw[start() - 2]; }
  Byte size() const { return raw[start() - 1]; }
  int word(int i, bool little = false) const {
    auto b = &raw[start() + 2 * i];
    return little && start() == 3 ? b[0] + 256 * b[1] : 256 * b[0] + b[1];
  }
  int signedWord(int i, bool le = false) const {
    int n = word(i, le);
    return n >= 32768 ? n - 65536 : n;
  }
  double channel(int i, bool big) const {
    uint32_t bits = 0;
    for (int j = 0; j < 4; ++j)
      bits = (bits << 8) | raw[start() + 4 * i + (big ? j : 3 - j)];
    float v;
    static_assert(sizeof v == sizeof bits);
    std::memcpy(&v, &bits, 4);
    return v;
  }
};
class Decoder {
  Bytes pending;

public:
  void clear() { pending.clear(); }
  template <class F> void feed(const Bytes &b, Mode mode, F emit) {
    bool v4 = mode == V4;
    size_t h = v4 ? 4 : 3;
    pending.insert(pending.end(), b.begin(), b.end());
    size_t i = 0;
    while (i < pending.size()) {
      if (pending[i] != (v4 ? 0xaa : 0x88)) {
        ++i;
        continue;
      }
      if (i + h > pending.size())
        break;
      Byte n = pending[i + h - 1];
      if ((v4 && pending[i + 1] != 0xaa) || !accepts(v4, pending[i + h - 2], n)) {
        ++i;
        continue;
      }
      size_t end = i + h + n + 1;
      if (end > pending.size())
        break;
      Bytes raw(pending.begin() + i, pending.begin() + end);
      bool ok = checksum(raw, raw.size() - 1) == raw.back();
      emit(Packet{std::move(raw), ok});
      // An invalid frame can overlap the next good header.
      i = ok ? end : i + 1;
    }
    pending.erase(pending.begin(), pending.begin() + i);
  }
};
inline void appendFrame(Bytes &out, bool v4, Byte code, const Bytes &data) {
  Bytes f = v4 ? Bytes{0xaa, 0xaa} : Bytes{0x88};
  f.push_back(code);
  f.push_back(Byte(data.size()));
  f.insert(f.end(), data.begin(), data.end());
  f.push_back(checksum(f, f.size()));
  out.insert(out.end(), f.begin(), f.end());
}
inline Angles pose(double t) {
  return {24 * sin(1.7 * t), 32 * cos(t), 72 * sin(.5 * t)};
}
inline Bytes demo(double t, Config c) {
  bool v4 = c.mode == V4;
  Bytes stream;
  auto send = [&](Byte code, const std::vector<int> &words) {
    Bytes data;
    for (int w : words) {
      Byte hi = uint16_t(w) >> 8, lo = Byte(w);
      if (c.little && !v4)
        std::swap(hi, lo);
      data.push_back(hi);
      data.push_back(lo);
    }
    appendFrame(stream, v4, code, data);
  };
  Angles a = pose(t);
  auto inv = attitude(a).inverse();
  // Project gravity and magnetic field into the right/forward/up sensor basis.
  // Differentiate orientation over 1 ms to obtain body angular rates.
  auto dq = inv * attitude(pose(t + .001));
  double k = 2000 * 180 / pi * 16.4;
  std::vector<int> imu;
  for (Vec v : {inv.act({0, 4096, 0}), Vec{dq.x * k, dq.y * k, dq.z * k}, inv.act({35, -235, -405})})
    for (double d : {v.x, -v.z, v.y})
      imu.push_back(int(std::round(d)));
  int p = int(round(a.pitch * 100)), r = int(round(a.roll * 100)), dx = r / 40, dy = p / 32;
  int throttle = 1400 + int(78 * sin(.85 * t)), voltage = 1180 - (throttle - 1320) / 10;
  std::vector<int> rc{throttle, 1500 + int(a.yaw * 3), 1500 + r / 10, 1500 + p / 10};
  for (int i = 1; i <= 5; i++)
    rc.push_back(1500 + int(190 * sin(.6 * t + i)));
  std::vector<int> motors{throttle + dx + dy, throttle - dx + dy, throttle - dx - dy,
                          throttle + dx - dy};
  if (v4) {
    send(1, {r, p, int(round(a.yaw * 100)), 0, 120 + int(35 * sin(t)), 0x0201});
    send(2, imu);
    rc.push_back(0);
    send(3, rc);
    send(5, {voltage, 0});
    send(6, motors);
  } else {
    if (c.mode == RPY)
      std::swap(p, r);
    imu.insert(imu.end(), {p, r, int(round(a.yaw * 10)), 0, 0});
    send(0xaf, imu);
    rc.insert(rc.end(), motors.begin(), motors.end());
    rc.push_back(voltage);
    send(0xae, rc);
  }
  // First-order low-pass response and its corresponding setpoint.
  double u = 1.7 * .16, v = .23;
  Bytes channels;
  for (double d :
       {24 * sin(1.7 * t - atan(u)) / hypot(1., u), a.pitch, 32 * cos(t - atan(v)) / hypot(1., v),
        a.roll, 12 * sin(3 * t), 9 * cos(2 * t), double(dx), double(dy)}) {
    float f = float(d);
    uint32_t bits;
    std::memcpy(&bits, &f, 4);
    for (int j = 0; j < 4; j++)
      channels.push_back(Byte(bits >> (8 * (c.bigFloat ? 3 - j : j))));
  }
  appendFrame(stream, v4, v4 ? 0xf1 : 0xa1, channels);
  return stream;
}
} // namespace ano
