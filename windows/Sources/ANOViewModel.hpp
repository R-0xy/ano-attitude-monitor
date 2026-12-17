#pragma once
#include "ANOProtocol.hpp"
#include <bitset>
#include <deque>
#include <iomanip>
#include <sstream>
#include <string>

namespace ano {
inline constexpr const char *names[] = {"Pitch",  "Roll",   "Yaw",   "ACC X", "ACC Y", "ACC Z", "GYRO X",
                                        "GYRO Y", "GYRO Z", "MAG X", "MAG Y", "MAG Z", "CH1",   "CH2",
                                        "CH3",    "CH4",    "CH5",   "CH6",   "CH7",   "CH8"};
inline double niceScale(double peak) {
  if (!std::isfinite(peak) || peak <= 0)
    return 1;
  double unit = pow(10., floor(log10(peak)));
  for (double x : {1., 1.5, 2., 2.5, 3., 4., 5., 6., 8., 10.})
    if (x * unit >= peak)
      return x * unit;
  return peak;
}
inline std::string hex(const Bytes &b, size_t from = 0, size_t count = 128) {
  constexpr char digits[] = "0123456789ABCDEF";
  std::string s;
  for (size_t i = from; i < b.size() && i - from < count; i++) {
    if (i > from)
      s += ' ';
    s += digits[b[i] >> 4];
    s += digits[b[i] & 15];
  }
  return s;
}
inline Bytes parseHex(const std::wstring &s) {
  Bytes b;
  int hi = -1;
  for (wchar_t ch : s) {
    if (ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n')
      continue;
    int n;
    if (ch >= '0' && ch <= '9')
      n = ch - '0';
    else if (ch >= 'a' && ch <= 'f')
      n = ch - 'a' + 10;
    else if (ch >= 'A' && ch <= 'F')
      n = ch - 'A' + 10;
    else
      return {};
    if (hi < 0)
      hi = n;
    else {
      b.push_back(Byte(hi * 16 + n));
      hi = -1;
    }
  }
  return hi < 0 ? b : Bytes{};
}
enum Filter { All, Motion, Remote, User, Errors };
inline Filter group(Byte code) {
  switch (code) {
  case 0xaf:
  case 1:
  case 2:
    return Motion;
  case 0xa1:
  case 0xf1:
    return User;
  default:
    return Remote;
  }
}
struct Row {
  double t;
  Packet packet;
  std::string summary;
  bool matches(Filter f) const {
    return f == All || f == group(packet.code()) || (f == Errors && !packet.valid);
  }
};
struct Log {
  std::deque<Row> rows;
  Bytes raw;
  void append(const Bytes &b) {
    raw.insert(raw.end(), b.begin(), b.end());
    if (raw.size() > 128)
      raw.erase(raw.begin(), raw.end() - 128);
  }
  std::vector<const Row *> select(Filter f) const {
    std::vector<const Row *> list;
    for (auto it = rows.rbegin(); it != rows.rend(); ++it)
      if (it->matches(f))
        list.push_back(&*it);
    return list;
  }
  std::string copy(Filter filter) const {
    std::ostringstream out;
    for (auto r : select(filter)) {
      auto &p = r->packet;
      out << std::fixed << std::setprecision(3) << r->t << "\t0x" << hex({p.code()}) << "\t"
          << int(p.size()) << (p.valid ? "\tOK\t" : "\tERR\t") << r->summary << "\r\n"
          << hex(p.raw) << "\r\n";
    }
    return out.str();
  }
};
struct Sample {
  double t;
  std::array<double, 20> data;
};
struct Model {
  Config cfg;
  Decoder parser;
  uint64_t rx = 0, tx = 0, valid = 0, errors = 0;
  std::deque<double> times;
  Log log, frozen;
  bool paused = false, freeze = false, autoRange = true, zeroed = false;
  std::bitset<20> enabled{3};
  std::deque<Sample> samples;
  size_t limit = 200;
  Angles a, offset;
  std::array<int, 9> sensors{}, rc{1000, 1500, 1500, 1500, 1500, 1500, 1500, 1500, 1500};
  std::array<int, 4> motors{};
  std::array<double, 8> channels{};
  bool hasAngles = false, hasImu = false, hasRC = false, hasPWM = false;
  int32_t altitude = 0;
  int flyMode = 0, armed = 0;
  double voltage = -1;
  Model() { channels.fill(NAN); }
  Angles adjusted() const { return {a.pitch - offset.pitch, a.roll - offset.roll, a.yaw - offset.yaw}; }
  void clearMotors() {
    hasPWM = false;
    motors.fill(0);
  }
  bool hasActiveMotors() const {
    return hasPWM && std::any_of(motors.begin(), motors.end(), [](int pwm) { return pwm > 0; });
  }
  int pwmBase() const { return *std::max_element(motors.begin(), motors.end()) > 1000 ? 1000 : 0; }
  int cells() const { return std::clamp(int(ceil(voltage / 4.2)), 1, 6); }
  void resetStats() {
    rx = tx = valid = errors = 0;
    times.clear();
    log = {};
    frozen = {};
  }
  void restart() {
    Model fresh;
    fresh.cfg = cfg;
    fresh.limit = limit;
    fresh.enabled = enabled;
    fresh.autoRange = autoRange;
    *this = std::move(fresh);
  }
  const Log &visible() const { return freeze ? frozen : log; }
  void toggleLog() {
    freeze = !freeze;
    if (freeze)
      frozen = log;
    else
      frozen = {};
  }
  // Integrate the trailing one-second count over recent windows to smooth USB bursts.
  int hz(double t) const {
    double span = std::clamp(t - 1., 0., 1.), count = 0;
    bool instant = times.empty() || t - times.back() >= .25 || span < 1e-6;
    for (auto s : times)
      count += instant ? double(s > t - 1 + 1e-8)
                       : std::max(0., std::min(t, s + 1) - std::max(t - span, s)) / span;
    return int(round(count));
  }
  std::string decode(const Packet &p) {
    Byte c = p.code();
    auto word = [&](int i) { return p.word(i, cfg.little); };
    auto sign = [&](int i) { return p.signedWord(i, cfg.little); };
    std::ostringstream s;
    if (c == 0xaf || c == 2) {
      for (int i = 0; i < 9; i++)
        sensors[i] = sign(i);
      hasImu = true;
    }
    if (c == 0xaf || c == 1) {
      bool pry = cfg.mode == PRY;
      int j = c == 1 ? 0 : 9;
      a = {sign(j + !pry) / 100., sign(j + pry) / 100., sign(j + 2) / (c == 1 ? 100. : 10.)};
      hasAngles = true;
      s << std::fixed << std::setprecision(2) << "P " << a.pitch << "  R " << a.roll << "  Y " << a.yaw;
      if (c == 1) {
        altitude = sign(3) * 65536 + word(4);
        flyMode = word(5) >> 8;
        armed = word(5) & 255;
        s << "  ALT " << altitude << " cm  MODE " << flyMode << "  ARM " << armed;
      }
    } else if (group(c) == User) {
      channels.fill(NAN);
      for (int i = 0; i < p.size() / 4; i++) {
        channels[i] = p.channel(i, cfg.bigFloat);
        s << std::setprecision(4) << channels[i] << ' ';
      }
    } else {
      if (c == 0xae || c == 3) {
        for (int i = 0; i < 9; i++)
          rc[i] = word(i);
        hasRC = true;
      }
      if (c == 0xae || c == 6) {
        for (int i = 0; i < 4; i++)
          motors[i] = word(i + (c == 6 ? 0 : 9));
        hasPWM = true;
      }
      if (c == 0xae || c == 5)
        voltage = word(c == 5 ? 0 : 13) / 100.;
      for (int i = 0; i < p.size() / 2; i++)
        s << (c == 2 ? sign(i) : word(i)) << ' ';
    }
    return s.str();
  }
  void trim() {
    while (samples.size() > limit)
      samples.pop_front();
  }
  void sample(double t) {
    Sample point{t, {}};
    auto &d = point.data;
    d.fill(NAN);
    if (hasAngles) {
      d[0] = a.pitch;
      d[1] = a.roll;
      d[2] = a.yaw;
    }
    if (hasImu)
      std::copy(sensors.begin(), sensors.end(), d.begin() + 3);
    std::copy(channels.begin(), channels.end(), d.begin() + 12);
    samples.push_back(point);
    trim();
  }
  void ingest(const Bytes &bytes, double t) {
    rx += bytes.size();
    log.append(bytes);
    while (!times.empty() && times.front() <= t - 2)
      times.pop_front();
    std::bitset<256> changed;
    parser.feed(bytes, cfg.mode, [&](Packet p) {
      if (p.valid) {
        ++valid;
        times.push_back(t);
      } else
        ++errors;
      std::string summary = "Checksum error";
      if (p.valid || cfg.tolerate) {
        if (!paused && group(p.code()) != Remote) {
          if (changed[p.code()]) {
            sample(t);
            changed.reset();
          }
          changed.set(p.code());
        }
        summary = decode(p);
      }
      log.rows.push_back({t, std::move(p), std::move(summary)});
      if (log.rows.size() > 300)
        log.rows.pop_front();
    });
    if (changed.any())
      sample(t);
  }
  std::string csv() const {
    std::ostringstream out;
    out.imbue(std::locale::classic());
    out << "seconds";
    for (auto name : names)
      out << ',' << name;
    out << "\r\n" << std::setprecision(12);
    for (auto &row : samples) {
      out << row.t;
      for (double v : row.data) {
        out << ',';
        if (std::isfinite(v))
          out << v;
      }
      out << "\r\n";
    }
    return out.str();
  }
};
} // namespace ano
