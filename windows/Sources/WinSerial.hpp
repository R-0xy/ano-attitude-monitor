#pragma once
#include "ANOViewModel.hpp"
#include <windows.h>
#include <setupapi.h>
#include <atomic>
#include <chrono>
#include <map>
#include <mutex>
#include <thread>

namespace ano {
using String = std::wstring;
inline double clockSeconds() {
  using namespace std::chrono;
  return duration<double>(steady_clock::now().time_since_epoch()).count();
}
struct Port {
  String name, label;
  bool usb;
};
inline int portNumber(const String &s) {
  if (s.size() < 4 || s.size() > 8 || s.substr(0, 3) != L"COM" ||
      s.find_first_not_of(L"0123456789", 3) != String::npos)
    return 0;
  return _wtoi(s.c_str() + 3);
}
inline std::vector<Port> enumeratePorts(bool system) {
  std::map<int, Port> ports;
  const GUID portsClass = {0x4d36e978, 0xe325, 0x11ce, {0xbf, 0xc1, 0x08, 0x00, 0x2b, 0xe1, 0x03, 0x18}};
  HDEVINFO devices = SetupDiGetClassDevsW(&portsClass, nullptr, nullptr, DIGCF_PRESENT);
  if (devices != INVALID_HANDLE_VALUE) {
    SP_DEVINFO_DATA info{};
    info.cbSize = sizeof(info);
    for (DWORD i = 0; SetupDiEnumDeviceInfo(devices, i, &info); ++i) {
      HKEY k = SetupDiOpenDevRegKey(devices, &info, DICS_FLAG_GLOBAL, 0, DIREG_DEV, KEY_READ);
      if (k == INVALID_HANDLE_VALUE)
        continue;
      wchar_t name[32]{};
      DWORD n = sizeof(name);
      auto result = RegGetValueW(k, nullptr, L"PortName", RRF_RT_REG_SZ, nullptr, name, &n);
      RegCloseKey(k);
      if (result != ERROR_SUCCESS || !portNumber(name))
        continue;
      auto property = [&](DWORD id) {
        wchar_t buf[1024]{};
        if (!SetupDiGetDeviceRegistryPropertyW(devices, &info, id, nullptr,
                                               reinterpret_cast<BYTE *>(buf), sizeof(buf) - 2, nullptr))
          return String{};
        return String(buf);
      };
      String friendly = property(SPDRP_FRIENDLYNAME);
      if (friendly.empty())
        friendly = property(SPDRP_DEVICEDESC);
      String id = property(SPDRP_HARDWAREID) + L" " + friendly;
      CharUpperBuffW(id.data(), DWORD(id.size()));
      auto has = [&](const wchar_t *tag) { return id.find(tag) != String::npos; };
      String hint;
      if (has(L"VID_1A86") || has(L"CH340"))
        hint = L"CH340 / CH34x";
      else if (has(L"VID_10C4") || has(L"CP210"))
        hint = L"CP210x";
      else if (has(L"VID_0403") || has(L"FTDI"))
        hint = L"FTDI";
      else if (has(L"ST-LINK") || has(L"STLINK") || has(L"VID_0483&PID_37"))
        hint = L"ST-Link";
      bool usb = has(L"USB") || !hint.empty();
      ports[portNumber(name)] = {
          name, String(name) + L"   " + (hint.empty() ? L"" : hint + L" · ") + friendly, usb};
    }
    SetupDiDestroyDeviceInfoList(devices);
  }
  // Include active virtual COM pairs which may not have a Ports class entry.
  HKEY key;
  if (RegOpenKeyExW(HKEY_LOCAL_MACHINE, L"HARDWARE\\DEVICEMAP\\SERIALCOMM", 0, KEY_READ, &key) ==
      ERROR_SUCCESS) {
    for (DWORD i = 0;; i++) {
      wchar_t path[512]{}, name[64]{};
      DWORD size = sizeof(name) - 2, len = 512, type = 0;
      LONG result =
          RegEnumValueW(key, i, path, &len, nullptr, &type, reinterpret_cast<BYTE *>(name), &size);
      if (result == ERROR_MORE_DATA)
        continue;
      if (result != ERROR_SUCCESS)
        break;
      int num = portNumber(name);
      if (type == REG_SZ && num && !ports.count(num)) {
        CharUpperBuffW(path, len);
        ports[num] = {name, String(name) + L"   " + path,
                      wcsstr(path, L"USB") != nullptr || wcsstr(path, L"VCP") != nullptr};
      }
    }
    RegCloseKey(key);
  }
  std::vector<Port> out;
  for (auto &entry : ports)
    if (system || entry.second.usb)
      out.push_back(entry.second);
  return out;
}
struct Line {
  DWORD baud = 115200;
  Byte bits = 8, stop = ONESTOPBIT, parity = NOPARITY;
  bool flow = false, dtr = false, rts = false;
};
struct Chunk {
  double arrival;
  Bytes bytes;
};
class Serial {
  HANDLE port = INVALID_HANDLE_VALUE, quit = nullptr;
  std::thread worker, pulseThread;
  std::atomic<bool> pulseActive{false};
  std::mutex guard;
  std::deque<Chunk> queue;
  size_t buffered = 0;
  std::atomic<DWORD> fault{0};
  void receive() {
    OVERLAPPED read{};
    read.hEvent = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (!read.hEvent) {
      fault = GetLastError();
      return;
    }
    HANDLE events[]{quit, read.hEvent};
    while (WaitForSingleObject(quit, 0) == WAIT_TIMEOUT) {
      Byte buf[4096];
      DWORD n = 0;
      ResetEvent(read.hEvent);
      if (!ReadFile(port, buf, sizeof(buf), &n, &read)) {
        DWORD err = GetLastError();
        if (err != ERROR_IO_PENDING) {
          fault = err;
          break;
        }
        if (WaitForMultipleObjects(2, events, FALSE, INFINITE) != WAIT_OBJECT_0 + 1) {
          CancelIoEx(port, &read);
          GetOverlappedResult(port, &read, &n, TRUE);
          break;
        }
        if (!GetOverlappedResult(port, &read, &n, FALSE)) {
          fault = GetLastError();
          break;
        }
      }
      if (n) {
        Chunk chunk{clockSeconds(), Bytes(buf, buf + n)};
        std::lock_guard<std::mutex> lock(guard);
        if (buffered + n > 4 * 1024 * 1024) {
          fault = ERROR_BUFFER_OVERFLOW;
          break;
        }
        buffered += n;
        queue.push_back(std::move(chunk));
      }
    }
    CloseHandle(read.hEvent);
  }

public:
  ~Serial() { close(); }
  bool active() const { return port != INVALID_HANDLE_VALUE; }
  DWORD error() const { return fault.load(); }
  std::deque<Chunk> take() {
    std::lock_guard<std::mutex> lock(guard);
    std::deque<Chunk> out;
    out.swap(queue);
    buffered = 0;
    return out;
  }
  void close() {
    if (!active())
      return;
    if (quit)
      SetEvent(quit);
    CancelIoEx(port, nullptr);
    if (pulseThread.joinable())
      pulseThread.join();
    if (worker.joinable())
      worker.join();
    if (quit)
      CloseHandle(quit);
    quit = nullptr;
    CloseHandle(port);
    port = INVALID_HANDLE_VALUE;
    take();
    fault = 0;
  }
  DWORD open(const String &name, Line line) {
    close();
    if (!portNumber(name))
      return ERROR_INVALID_NAME;
    port = CreateFileW((L"\\\\.\\" + name).c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr,
                       OPEN_EXISTING, FILE_FLAG_OVERLAPPED, nullptr);
    if (!active())
      return GetLastError();
    auto fail = [&]() {
      DWORD err = GetLastError();
      close();
      return err;
    };
    DCB d{};
    d.DCBlength = sizeof d;
    if (!GetCommState(port, &d))
      return fail();
    d.BaudRate = line.baud;
    d.ByteSize = line.bits;
    d.Parity = line.parity;
    d.StopBits = line.stop;
    d.fBinary = TRUE;
    d.fParity = line.parity != NOPARITY;
    d.fOutxCtsFlow = line.flow;
    d.fOutxDsrFlow = FALSE;
    d.fDsrSensitivity = d.fOutX = d.fInX = d.fNull = d.fAbortOnError = d.fErrorChar = FALSE;
    d.fDtrControl = line.dtr ? DTR_CONTROL_ENABLE : DTR_CONTROL_DISABLE;
    d.fRtsControl =
        line.flow ? RTS_CONTROL_HANDSHAKE : (line.rts ? RTS_CONTROL_ENABLE : RTS_CONTROL_DISABLE);
    COMMTIMEOUTS timeout{2, 0, 12, 0, 400};
    if (!SetCommState(port, &d) || !SetCommTimeouts(port, &timeout))
      return fail();
    quit = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (!quit)
      return fail();
    try {
      worker = std::thread(&Serial::receive, this);
    } catch (...) {
      close();
      return ERROR_NOT_ENOUGH_MEMORY;
    }
    return ERROR_SUCCESS;
  }
  bool control(bool dtr, bool high) {
    return active() &&
           EscapeCommFunction(port, dtr ? (high ? SETDTR : CLRDTR) : (high ? SETRTS : CLRRTS));
  }
  bool pulsing() const { return pulseActive.load(); }
  bool pulse(bool original) {
    if (!active() || pulsing())
      return false;
    if (pulseThread.joinable())
      pulseThread.join();
    if (!control(true, !original))
      return false;
    pulseActive = true;
    try {
      pulseThread = std::thread([this, original] {
        WaitForSingleObject(quit, 120);
        if (!control(true, original))
          fault = GetLastError();
        pulseActive = false;
      });
    } catch (...) {
      control(true, original);
      pulseActive = false;
      return false;
    }
    return true;
  }
  DWORD send(const Bytes &b) {
    if (!active() || b.empty())
      return 0;
    OVERLAPPED write{};
    write.hEvent = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (!write.hEvent)
      return 0;
    DWORD n = 0;
    if (!WriteFile(port, b.data(), DWORD(b.size()), &n, &write) && GetLastError() == ERROR_IO_PENDING) {
      if (!GetOverlappedResult(port, &write, &n, TRUE))
        n = 0;
    }
    CloseHandle(write.hEvent);
    return n;
  }
};
} // namespace ano
