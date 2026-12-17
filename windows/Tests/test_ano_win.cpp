#include "../Sources/ANOViewModel.hpp"
#include "../Sources/quad_mesh_data.h"
#include <cassert>
#include <iostream>

using namespace ano;
#ifdef ANO_DEFAULT_PRY
static_assert(initial == PRY);
#else
static_assert(initial == RPY);
#endif

// Use a fixture encoder independent of the demo code.
Bytes frame(Byte code, Bytes payload) {
  Bytes b = code <= 6 || code == 0xf1 ? Bytes{170, 170} : Bytes{136};
  b.push_back(code);
  b.push_back(Byte(payload.size()));
  b.insert(b.end(), payload.begin(), payload.end());
  Byte sum = 0;
  for (Byte x : b)
    sum += x;
  b.push_back(sum);
  return b;
}
void mathTest() {
  Vec dir = attitude({-30, 0, 90}).act({0, 0, -1});
  assert(std::abs(dir.x - sqrt(.75)) < 1e-10 && std::abs(dir.y - .5) < 1e-10 && std::abs(dir.z) < 1e-10);
  assert(attitude({0, 30, 0}).act({1, 0, 0}).y < 0);
  assert(niceScale(29) == 30 && niceScale(38) == 40 && niceScale(0) == 1 && niceScale(.029) == .03 &&
         niceScale(1200) == 1500);
  assert(niceScale(NAN) == 1 && niceScale(INFINITY) == 1);
  assert(parseHex(L"Af 01\t0B") == Bytes({175, 1, 11}) && parseHex(L"ffg0").empty() &&
         parseHex(L"123").empty());
  std::cout << "PASS quaternion, niceScale, HEX\n";
}
void fixtures() {
  for (Mode mode : {PRY, RPY})
    for (bool le : {false, true}) {
      Model m;
      m.cfg = {mode, le};
      Bytes data = {0x80, 0, 0x7f, 0xff, 0xff, 0xfe, 0,    0,    0,    0,    0, 0, 0, 0,
                    0,    0, 0,    0,    0xf6, 0x53, 0x06, 0x7e, 0xfe, 0x9d, 0, 0, 0, 0};
      if (le)
        for (size_t i = 0; i < data.size(); i += 2)
          std::swap(data[i], data[i + 1]);
      m.ingest(frame(0xaf, data), 0);
      assert(!m.hasActiveMotors());
      assert(m.sensors[0] == -32768 && m.sensors[1] == 32767 && m.sensors[2] == -2);
      assert(m.a.pitch == (mode == PRY ? -24.77 : 16.62) && m.a.roll == (mode == PRY ? 16.62 : -24.77) &&
             m.a.yaw == -35.5);
      data.clear();
      for (int v : {1000, 1100, 1200, 1300, 1400, 1500, 1600, 1700, 1800, 0, 400, 700, 1000, 1260}) {
        data.push_back(Byte(le ? v : v >> 8));
        data.push_back(Byte(le ? v >> 8 : v));
      }
      m.ingest(frame(0xae, data), 1);
      assert(m.hasActiveMotors());
      assert(m.rc.front() == 1000 && m.rc.back() == 1800 && m.motors[1] == 400 && m.motors[3] == 1000 &&
             m.pwmBase() == 0 && m.voltage == 12.6 && m.cells() == 3);
      m.clearMotors();
      assert(!m.hasActiveMotors() && !m.hasPWM && m.hasAngles);
      m.ingest(frame(0xae, Bytes(28)), 2);
      assert(!m.hasActiveMotors() && m.hasPWM);
    }
  Model m;
  m.cfg = {V4, true};
  m.ingest(frame(1, {0, 100, 255, 156, 0, 125, 255, 255, 255, 156, 7, 1}), 0);
  assert(m.a.roll == 1 && m.a.pitch == -1 && m.a.yaw == 1.25 && m.altitude == -100 && m.flyMode == 7 &&
         m.armed == 1);
  Bytes data(18);
  data[0] = 128;
  m.ingest(frame(2, data), 1);
  assert(m.sensors[0] == -32768);
  data.resize(20);
  std::iota(data.begin(), data.end(), 0);
  m.ingest(frame(3, data), 2);
  assert(m.rc.back() == 0x1011 && !m.hasPWM);
  m.ingest(frame(5, {4, 176, 0, 0, 0, 0}), 3);
  assert(m.voltage == 12);
  m.ingest(frame(5, {4, 126, 0, 0}), 4);
  assert(m.voltage == 11.5);
  m.ingest(frame(6, {0, 1, 0, 2, 0, 3, 255, 255}), 5);
  assert(m.motors[3] == 65535 && m.pwmBase() == 1000 && m.hasActiveMotors());
  m.ingest(frame(6, Bytes(8)), 6);
  assert(m.hasPWM && !m.hasActiveMotors());
  m.ingest(frame(6, {0,0,0,0,0,1,0,0}), 7);
  assert(m.hasActiveMotors());
  m.restart();
  assert(!m.hasActiveMotors());
  for (int i = 1; i <= 6; i++) {
    m.voltage = i * 4.;
    assert(m.cells() == i);
  }
  for (Mode mode : {PRY, RPY, V4})
    for (bool big : {false, true}) {
      m.cfg = {mode, false, big};
      m.restart();
      for (int n = 8; n > 0; n--) {
        Bytes b;
        for (int i = 0; i < n; i++) {
          Bytes word{0xbf, 0x80, 0, 0};
          if (!big)
            std::reverse(word.begin(), word.end());
          b.insert(b.end(), word.begin(), word.end());
        }
        m.ingest(frame(mode == V4 ? 0xf1 : 0xa1, b), 8 - n);
        for (int j = 0; j < 8; j++)
          assert(j < n ? m.channels[j] == -1 : std::isnan(m.channels[j]));
      }
      assert(m.samples.size() == 8 && m.csv().find("7,,,,,,,,,,,,,-1,,,,,,,\r\n") != std::string::npos);
    }
  std::cout << "PASS AF PRY/RPY, AE, V4 01/02/03/05/06, A1/F1 1..8 floats, both byte orders\n";
}
void lengths() {
  for (int code : {1, 2, 3, 5, 6, 0xf1, 0xaf, 0xae, 0xa1})
    for (int n = 0; n <= 255; n++) {
      bool user = code == 0xa1 || code == 0xf1;
      bool legal = user        ? n >= 4 && n <= 32 && n % 4 == 0
                   : code == 5 ? (n == 4 || n == 6)
                               : n == (code == 1   ? 12
                                       : code == 2 ? 18
                                       : code == 3 ? 20
                                       : code == 6 ? 8
                                                   : 28);
      auto b = frame(code, Bytes(n));
      Mode mode = b.front() == 0x88 ? PRY : V4;
      int count = 0;
      auto emit = [&](Packet p) {
        ++count;
        assert(p.valid && p.raw == b);
      };
      Decoder d;
      d.feed(b, mode, emit);
      assert(count == int(legal));
      if (legal)
        for (size_t j = 0; j < b.size(); j++) {
          Decoder partial;
          partial.feed(Bytes(b.begin(), b.begin() + j), mode, emit);
          assert(count == 1);
        }
    }
  std::cout << "PASS 2304 length cases and all truncated valid frames\n";
}
size_t splits(Mode mode) {
  Bytes good = demo(1, {mode});
  Bytes first(good.begin(), good.begin() + (mode == V4 ? 17 : 32));
  auto bad = first;
  bad.back() ^= 1;
  Bytes stream{'U', 'A', 'R', 'T', 13, 10, 0x88, 0x88, 0xaf, 27, 0xaa, 0xaa, 1, 0, 0xaa};
  for (auto b : {bad, good, good})
    stream.insert(stream.end(), b.begin(), b.end());
  Bytes codes = mode == V4 ? Bytes{1, 2, 3, 5, 6, 0xf1} : Bytes{0xaf, 0xae, 0xa1};
  for (size_t i = 0; i <= stream.size(); i++) {
    Decoder d;
    size_t n = 0;
    auto emit = [&](Packet p) {
      assert(p.valid == (n != 0));
      assert(p.code() == codes[n ? (n - 1) % codes.size() : 0]);
      ++n;
    };
    d.feed(Bytes(stream.begin(), stream.begin() + i), mode, emit);
    d.feed(Bytes(stream.begin() + i, stream.end()), mode, emit);
    assert(n == 1 + codes.size() * 2);
  }
  Bytes overlap(first.begin(), first.begin() + 5);
  overlap.insert(overlap.end(), first.begin(), first.end());
  Decoder d;
  int count = 0;
  for (auto ch : overlap)
    d.feed({ch}, mode, [&](Packet p) {
      assert(p.valid == (count == 1));
      ++count;
    });
  assert(count == 2);
  Model m;
  m.cfg.mode = mode;
  m.ingest(bad, 0);
  assert(!m.hasAngles && m.errors == 1);
  m.cfg.tolerate = true;
  m.ingest(bad, 1);
  assert(m.hasAngles && m.errors == 2 && !m.valid);
  m.ingest(good, 2);
  auto log = m.log;
  assert(log.select(All).size() == codes.size() + 2 && log.select(Errors).size() == 2 &&
         log.select(User).size() == 1);
  assert(log.select(Motion).size() == (mode == V4 ? 4 : 3) &&
         log.select(Remote).size() == (mode == V4 ? 3 : 1));
  m.toggleLog();
  auto text = m.visible().copy(Errors);
  assert(text.find("ERR") != std::string::npos);
  m.ingest(bad, 3);
  assert(text == m.visible().copy(Errors) && m.visible().raw == log.raw);
  m.toggleLog();
  assert(text != m.visible().copy(Errors));
  return stream.size() + 1;
}
void simulations() {
  size_t total = 0;
  for (Mode mode : {PRY, RPY, V4}) {
    total += splits(mode);
    for (bool le : {false, true})
      for (bool big : {false, true}) {
        Model m;
        m.cfg = {mode, le, big};
        m.limit = 100;
        int rate = mode == V4 ? 120 : 60;
        for (int i = 0; i < 120; i++) {
          double t = i / 20.;
          m.ingest(demo(t, m.cfg), t);
          if (i == 0) {
            assert(m.a.pitch == 0 && m.a.roll == 32 && m.a.yaw == 0 && m.voltage == 11.72 &&
                   m.rc[0] == 1400);
            assert((m.motors == std::array<int, 4>{1480, 1320, 1320, 1480}));
          }
          assert(m.errors == 0 && m.valid == uint64_t((i + 1) * rate / 20));
          assert(m.samples.size() == size_t(std::min(i + 1, 100)));
          for (double d : m.samples.back().data)
            assert(std::isfinite(d));
          assert(std::abs(m.a.pitch - m.channels[1]) < .0051 &&
                 std::abs(m.a.roll - m.channels[3]) < .0051);
          assert(std::abs(m.a.yaw - 72 * sin(.5 * t)) < .0501);
          auto &s = m.sensors;
          auto q = attitude(m.a);
          auto acc = q.act({double(s[0]), double(s[2]), -double(s[1])});
          auto mag = q.act({double(s[6]), double(s[8]), -double(s[7])});
          assert(std::abs(acc.x) < 2 && std::abs(acc.y - 4096) < 2 && std::abs(acc.z) < 2);
          assert(std::abs(mag.x - 35) < 2 && std::abs(mag.y + 235) < 2 && std::abs(mag.z + 405) < 2);
          assert(std::accumulate(m.motors.begin(), m.motors.end(), 0) == 4 * m.rc[0]);
          if (i >= 20)
            assert(m.hz(t) == rate);
        }
        assert(m.hz(8) == 0 && m.log.rows.size() == 300 && m.log.raw.size() == 128);
        auto csv = m.csv();
        std::istringstream rows(csv);
        std::string line;
        int lines = 0;
        while (std::getline(rows, line)) {
          ++lines;
          assert(std::count(line.begin(), line.end(), ',') == 20);
        }
        assert(lines == 101 && csv.find("seconds,Pitch,Roll,Yaw,ACC X") == 0 &&
               csv.find("CH7,CH8\r\n") != std::string::npos);
        m.paused = true;
        auto count = m.valid;
        m.ingest(demo(8, m.cfg), 8);
        assert(m.csv() == csv && m.valid > count);
        m.resetStats();
        assert(!m.rx && !m.tx && !m.valid && !m.errors && m.log.raw.empty() && m.csv() == csv);
        m.restart();
        Bytes b = demo(0, m.cfg);
        auto both = b;
        both.insert(both.end(), b.begin(), b.end());
        m.ingest(both, 1);
        assert(m.samples.size() == 2 && m.rx == both.size());
      }
  }
  std::cout << "PASS " << total << " splits, noise, overlap, tolerant checksums, filter/copy/freeze\n";
  std::cout << "PASS 12 demo configurations x 120 samples, IMU, PWM, Hz, CSV, RX, pause and reset\n";
}
void mesh() {
  assert(QUAD_PART_COUNT == 7 && QUAD_TRIANGLE_COUNT * 3 == QUAD_INDEX_COUNT &&
         QUAD_TRIANGLE_COUNT >= 6000 && QUAD_TRIANGLE_COUNT <= 13000 && QUAD_VERTEX_COUNT < 65536);
  assert(std::string(quad_parts[2].name) == "Motors" && quad_parts[2].parent == 1);
  assert(std::string(quad_parts[0].name) == "Body_Core" && quad_parts[0].parent == -1);
  assert(std::string(quad_parts[1].name) == "Frame_Arms" && quad_parts[1].parent == 0);
  for (int i = 0; i < 4; i++) {
    auto &p = quad_parts[i + 3];
    assert(p.name == "Prop_" + std::to_string(i) && p.parent == 1);
    assert(std::abs(hypot(p.pivot[0], p.pivot[2]) - 1.83) < .0001);
  }
  for (auto &v : quad_vertices) {
    auto n = v.normal;
    assert(std::abs(n[0] * n[0] + n[1] * n[1] + n[2] * n[2] - 1) < .0001);
    for (float x : v.position)
      assert(std::isfinite(x));
  }
  std::bitset<QUAD_INDEX_COUNT> seen;
  int alpha = 0;
  for (auto d : quad_draws) {
    assert(d.part < QUAD_PART_COUNT && d.material < QUAD_MATERIAL_COUNT && d.count && !(d.count % 3) &&
           d.first + d.count <= QUAD_INDEX_COUNT);
    auto opacity = quad_materials[d.material].opacity;
    assert(opacity > 0 && opacity <= 1);
    if (opacity < 1)
      ++alpha;
    else
      assert(!alpha);
    for (unsigned j = d.first; j < d.first + d.count; j++) {
      assert(!seen[j] && quad_indices[j] < QUAD_VERTEX_COUNT);
      seen.set(j);
    }
  }
  assert(seen.all() && alpha == 8);
  std::cout << "PASS mesh: " << QUAD_VERTEX_COUNT << " normalized normals, " << QUAD_TRIANGLE_COUNT
            << " triangles, " << QUAD_DRAW_COUNT << " draws\n";
}
#ifdef ANO_TEST_SENDER
#include <fcntl.h>
#include <poll.h>
#include <termios.h>
#include <unistd.h>
extern "C" {
const char *start_pty(void);
void send_tests(void);
int check_tx(void);
void hangup_pty(void);
}
void senderTest() {
  int fd = open(start_pty(), O_RDWR | O_NOCTTY);
  assert(fd >= 0);
  termios tty{};
  assert(tcgetattr(fd, &tty) == 0);
  cfmakeraw(&tty);
  assert(tcsetattr(fd, TCSANOW, &tty) == 0);
  send_tests();
  Model m;
  m.cfg.mode = PRY;
  while (m.rx < 100) {
    pollfd event{fd, POLLIN, 0};
    assert(poll(&event, 1, 1000) > 0);
    Byte buf[13];
    ssize_t n = read(fd, buf, sizeof buf);
    assert(n > 0);
    m.ingest(Bytes(buf, buf + n), m.rx * .0001);
  }
  assert(m.valid == 3 && m.errors == 0 && m.rx == 100);
  assert(m.a.pitch == -24.77 && m.a.roll == 16.62 && m.a.yaw == 0);
  assert(m.channels[0] == -1 && m.channels[2] == .5 && m.channels[7] == 8.25);
  auto payload = parseHex(L"45 46");
  assert(write(fd, payload.data(), payload.size()) == 2 && check_tx());
  close(fd);
  hangup_pty();
  std::cout << "PASS host PTY loopback with C encoder (100 B, 3 frames), return bytes\n";
}
#endif
// Compare a raw ANO-Mac demo stream when the reference sources are present.
void swiftReference() {
  int count = 0, gyro = 0, other = 0;
  for (auto mode : {PRY, RPY, V4})
    for (bool little : {false, true})
      for (bool big : {false, true}) {
        Config cfg{mode, little, big};
        Model ref, win;
        ref.cfg = win.cfg = cfg;
        for (int i = 0; i < 120; ++i) {
          auto t = i / 20.;
          auto b = demo(t, cfg);
          Bytes swift(b.size());
          std::cin.read(reinterpret_cast<char *>(swift.data()), swift.size());
          assert(std::cin.good());
          ref.ingest(swift, t);
          win.ingest(b, t);
          assert(ref.valid == win.valid && !ref.errors && ref.a.pitch == win.a.pitch &&
                 ref.a.roll == win.a.roll && ref.a.yaw == win.a.yaw);
          assert(ref.channels == win.channels && ref.rc == win.rc && ref.motors == win.motors &&
                 ref.voltage == win.voltage);
          for (int j = 0; j < 9; j++) {
            int diff = abs(ref.sensors[j] - win.sensors[j]);
            if (j >= 3 && j <= 5)
              gyro = std::max(gyro, diff);
            else
              other = std::max(other, diff);
          }
          count++;
        }
      }
  assert(std::cin.peek() == EOF);
  assert(gyro <= 1 && other <= 1);
  std::cout << "PASS " << count
            << " batches from Swift reference, angles, CH1..8, RC, PWM, V equal. Max difference gyro="
            << gyro << ", other IMU=" << other << "\n";
}

int main(int argc, char **argv) {
  if (argc == 2 && std::string(argv[1]) == "--swift-reference") {
    swiftReference();
    return 0;
  }
#ifdef ANO_TEST_SENDER
  senderTest();
#endif
  mathTest();
  fixtures();
  lengths();
  simulations();
  mesh();
}
