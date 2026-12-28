# ANO Attitude Monitor · 原生跨平台类匿名四轴 3D 姿态与 20 通道波形上位机

<p align="center">
  <a href="https://github.com/R-0xy/ano-attitude-monitor/releases/latest"><img src="https://img.shields.io/github/v/release/R-0xy/ano-attitude-monitor?label=Download%20Release&style=for-the-badge&color=2ea44f" alt="Latest Release"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B%20Swift%2FMetal-18191e?style=for-the-badge" alt="macOS 13+">
  <img src="https://img.shields.io/badge/Windows-10%2F11%20x64%20C%2B%2B17-0078d4?style=for-the-badge" alt="Windows x64">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue?style=for-the-badge" alt="MIT License"></a>
</p>

Inspect ANO V2.6 and V4 serial telemetry in a native macOS or Windows app. Rotate the 3D quadcopter, compare 20 waveform channels and inspect individual frames. Both apps have a Chinese interface.

在 macOS 或 Windows 原生客户端读取 ANO V2.6 / V4 串口遥测，旋转查看四轴 3D 姿态，对比 20 路波形并逐帧检查报文。两端均为中文界面。

| Download · 下载 v1.0.0 | After extraction · 解压后打开 |
| --- | --- |
| [macOS 13+ · Apple Silicon (arm64) ZIP](https://github.com/R-0xy/ano-attitude-monitor/releases/download/v1.0.0/ANO-Mac-v1.0.0-macos-arm64.zip) | `ANO-Mac.app` |
| [Windows 10/11 · x64 ZIP](https://github.com/R-0xy/ano-attitude-monitor/releases/download/v1.0.0/ANO-Win-v1.0.0-windows-x64.zip) | `ANO-Win.exe` |

[SHA256SUMS.txt](https://github.com/R-0xy/ano-attitude-monitor/releases/download/v1.0.0/SHA256SUMS.txt) · [Latest release & setup · 最新版本与安装说明](https://github.com/R-0xy/ano-attitude-monitor/releases/latest)

**No hardware required · 无需硬件** — Select **模拟演示** to try the dashboard offline. Choose **结束演示** before connecting to a serial port. 点击「模拟演示」即可离线体验，连接串口前请先点「结束演示」。

## Preview · 界面预览

![V4 telemetry · 含电机遥测的状态页](docs/screenshot-status.png)

The four macOS captures use synthetic data sent through a pseudo-terminal (PTY). The status page above shows V4 telemetry. The V2.6 example below receives attitude only.

四张 macOS 截图均由独立的 C 编码器通过伪终端（PTY）发送模拟数据获取。上图显示 V4 遥测，下方 V2.6 示例只接收姿态帧。未使用实体飞控。

<details>
<summary>Attitude, waveforms and frame inspector · 姿态、波形与高级收码截图</summary>

![V2.6 attitude only · 仅姿态帧](docs/screenshot-frame.png)

![Waveforms · 20 通道示波器](docs/screenshot-waveform.png)

![Frame inspector · 高级收码与最近 128 字节](docs/screenshot-inspector.png)

</details>

### Shared Blender model · 双端共用四轴模型

Both views are Cycles renders. 两图均为 Cycles 渲染图。

| Frame only · 裸机架 | With motor telemetry · 动力模式 |
| --- | --- |
| ![Carbon frame without motors](docs/quad-blender-frame.png) | ![Complete airframe with three-blade rotors](docs/quad-blender-full.png) |

## Origin, Attribution & Disclaimer · 出处、独立重写与免责声明

### Original Inspiration / 原出处与协议参考

The panel layout draws inspiration from the classic Windows ANO quadcopter ground station. Decoders follow publicly described ANO V2.6 (`0x88`) and V4 (`0xAA 0xAA`) serial frames. The [AE packet example](https://cloud.tencent.com/developer/article/2093570) informed the field order. Confirm units and axis order against your sender.

界面分区参考 Windows 经典匿名四轴地面站的交互习惯。收码器依据公开的 ANO V2.6 与 ANO V4 帧结构实现。不同发送端的轴序和量纲可能不同，接收前请核对。

### Independent Clean-Room Implementation / 独立重写声明

The macOS client (Swift, AppKit, SceneKit, Metal, IOKit and POSIX termios), Windows client (C++17, Win32, GDI+, WGL OpenGL and SetupAPI) and Blender model are independent clean-room implementations. No original Windows program, decompiled code, proprietary icons or other closed assets are included or distributed. This project has no affiliation, authorization or partnership with ANO Tech.

两端程序及 Blender 模型均为独立编写的 Clean-Room 实现。项目不包含也不分发原版 Windows 程序、反编译代码、原版图标或其他闭源资源，与匿名科创官方无隶属、授权或合作关系。

### Serial Engine Attribution / 串口层复用说明

The macOS IOKit discovery and POSIX full-duplex serial engine are adapted from [xcom-mac-serial](https://github.com/R-0xy/xcom-mac-serial) under MIT. macOS 端的串口发现与全双工收发引擎改编自该 MIT 开源项目。

### Safety & Liability Disclaimer / 安全与免责声明

**Remove all propellers before bench testing.** Check TX/RX/GND, logic levels (3.3 V or 5 V) and how DTR/RTS affect reset. Drivers can change line states when opening a port. This free MIT software is provided AS IS for embedded learning, serial visualization and desktop bench debugging only. Never use it for crewed aviation, safety-critical flight decisions or safety interlocks. Users are responsible for wiring and interpreting data. To the extent permitted by law the authors accept no liability for direct or indirect losses.

**台架调试前请拆下全部螺旋桨。** 核对 TX/RX/GND、逻辑电平（3.3 V / 5 V）及 DTR/RTS 对复位电路的影响。打开串口时驱动可能短暂改变控制线。软件按 MIT 许可证以现状免费提供，仅供嵌入式学习、串口遥测可视化与桌面台架调试。严禁用于载人航空、关键安全飞控决策或安全联锁。使用者自行负责硬件连接与数据解读。在法律允许范围内，作者不承担任何直接或间接损失。

### Verification Scope / 验证范围说明

Apple Silicon macOS verification covers compilation, ad-hoc signature checks, automated tests and GUI captures. Windows verification covers host C++17 tests, warning-free x64 cross-compilation and a PE32+ import audit with zero third-party DLL imports. Native Windows rendering, DPI, screenshots and physical COM operation await community checks on Windows 10/11.

Apple Silicon 上已验证构建、临时签名、自动化测试和界面截图。Windows 端已在 macOS 完成宿主 C++17 测试、零警告交叉编译及 PE32+ 系统 DLL 导入检查。欢迎在 Windows 10/11 复验原生界面、跨屏缩放、截图和实体 COM 收发。PTY 回环无法验证实体接线及控制线时序。

## Features · 核心特性

- **3D** — Drag to orbit, scroll to zoom and double-click to reset. Negative pitch raises the nose, positive roll lowers the right side and positive yaw turns right. 拖动旋转、滚轮缩放、双击复位。默认负俯仰抬头、正横滚右倾、正偏航右转。显示校正和反转不改变原始数据。
- **PWM** — No motor report or four zero outputs show the bare frame. A positive value in the latest AE or V4 06 reveals the motors and enables the rotor toggle. 无电机帧或四路全零时只显示裸架。最近一次电机帧中任一路大于零即显示电机。旋翼动画只反映遥测，无法判断硬件接入、真实转速或安全状态。
- **Serial · 串口** — V2.6 R-P-Y by default, optional P-R-Y and V4. 默认 115200、8N1、无流控，DTR 和 RTS 关闭。关闭串口再修改参数。支持 HEX 与 UTF-8 发送。离线模拟与串口接收互斥。
- **Scope · 波形** — Compare attitude, nine sensor axes and eight user channels. Freeze the plot while reception continues. 点击通道色块选择曲线，悬停读数。CSV 首列为秒，随后为姿态三轴、九轴原始值及 CH1～CH8，缺测值留空。
- **Inspector · 高级收码** — Filter, pause or copy up to 300 recent frames and inspect the last 128 bytes. 可分类过滤、冻结和复制收码记录。Hz 统计每秒有效帧数，同一采样可能含多帧。

## Downloads & Build · 下载与编译

[Download and verify the prebuilt ZIP · 下载与校验](https://github.com/R-0xy/ano-attitude-monitor/releases/tag/v1.0.0) · [Latest Release · 最新版本](https://github.com/R-0xy/ano-attitude-monitor/releases/latest)

### Build from source · 从源码编译

```sh
git clone https://github.com/R-0xy/ano-attitude-monitor.git
cd ano-attitude-monitor
./macos/build.sh build
./build/ANO-Mac.app/Contents/MacOS/ANO-Mac --no-prefs --mode rpy --demo
```

macOS 13+ with Apple Command Line Tools. For the Windows x64 cross-build on macOS, install [Zig](https://ziglang.org/download/) and Python 3. Put Zig on PATH or set ZIG to its executable. ANO_DISK selects a cache root. Explicit Zig cache paths take priority. Icons and meshes are included. Pillow is only needed to regenerate the Windows icon.

macOS 需安装 Apple 命令行工具。交叉构建 Windows 版另需 Zig 和 Python 3。可指定 ZIG 可执行文件及 ANO_DISK 缓存根目录。图标与模型已随仓库提供，运行时无需 Blender。将 EXE 复制到 Windows 10/11 x64 后运行。

```sh
./windows/build.sh build
```

```powershell
.\ANO-Win.exe --no-prefs --mode v4 --demo
```

Both clients accept `--mode rpy|pry|v4`, `--demo` and `--no-prefs`. 两端均可指定启动协议、离线演示和禁用偏好读写。连接前先退出演示并关闭占用串口的其他程序。

## Keyboard Shortcuts · 快捷键

| macOS | Windows | Action · 操作 |
| --- | --- | --- |
| ⌘1…5 | Ctrl+1…5 | Status, scope, inspector, serial, settings · 状态、波形、收码、基本功能、设置 |
| ⌘⇧O | Ctrl+Shift+O | Connect or disconnect · 开关串口 |
| ⌘R / ⌘D | Ctrl+R / Ctrl+D | Refresh ports / toggle demo · 刷新串口 / 切换演示 |
| Space | Space | Pause plot or log · 暂停曲线或收码视图 |
| ⌘K / ⌘E | Ctrl+K / Ctrl+E | Clear plot or counters / export CSV · 清空波形或统计 / 导出数据 |
| ⌘⇧S | Ctrl+Shift+S | Save PNG · 保存截图 |

## Wire Protocol · 协议格式

V2.6 uses `88 FUN LEN DATA SUM`, V4 uses `AA AA FUN LEN DATA SUM`. LEN counts payload bytes. SUM is the low byte of the sum of all preceding bytes. Invalid checksums log ERR and resume scanning one byte later. Only explicit tolerance allows an invalid frame to update readings.

功能码按十六进制表示，长度按十进制字节计。校验覆盖校验位之前的所有字节，取累加和低八位。校验失败后向后滑动一字节重新同步。默认丢弃错误读数。整数默认大端，V4 固定大端，浮点默认小端。

| FUN | Bytes | Payload · 载荷 |
| --- | ---: | --- |
| AF | 28 | 9 signed IMU words, Roll/Pitch ×100, Yaw ×10, two reserved words · 兼容模式交换前两个姿态角 |
| AE | 28 | 9 RC, 4 PWM, voltage ×100 · 无符号 16 位 |
| A1 / F1 | 4…32 | 1…8 IEEE 754 float32 · 自定义通道 |
| 01 | 12 | R/P/Y ×100 signed int16, altitude int32 cm, mode and armed bytes · 姿态、高度、模式、解锁 |
| 02 | 18 | ACC, GYRO, MAG · 各三轴有符号 16 位 |
| 03 | 20 | 10 unsigned words · 读取前九路遥控 |
| 05 | 4 or 6 | First uint16 in 0.01 V · 电压 |
| 06 | 8 | 4 × uint16 PWM · 四路电机 |

## Automated Tests · 自动化测试

Run from the repository root after building. The macOS tests need a logged-in graphical session. Capture refreshes the four interface PNGs using the C reference sender and two PTYs. Windows host tests compare Swift vectors, exercise the codec and mesh, cross-build and audit the executable. No external firmware is needed.

构建后在登录的 macOS 桌面会话运行。测试包含分包与重同步、方向与四元数、刻度、日志、CSV、双向回环、偏好、模型显隐和界面交互。截图命令会覆盖四张界面图。Windows 宿主测试还核对网格、对比 Swift 数据并检查 PE 资源与导入表。

```sh
codesign --verify --deep --strict build/ANO-Mac.app
./macos/Tests/run_tests.sh
./macos/Tests/run_tests.sh --capture
./windows/Tests/run_tests.sh
python3 windows/Tests/audit_pe.py build/ANO-Win.exe
```

## Project Structure · 目录结构

| Path | Contents · 内容 |
| --- | --- |
| assets/ | Blender 5.3.1 source, USDZ and indexed mesh · 两端共享模型 |
| macos/ | Swift, serial bridge, C reference encoder and AppKit tests · 原生客户端与回环测试 |
| windows/ | C++17, resources, test harness and PE audit · 原生客户端与导入审计 |
| docs/ | Two studio views and four PTY screenshots · 渲染与截图 |
| build/ · dist/ | Local binaries and release files · 本地构建和分发目录，均忽略 |

Optional model rebuild with Blender 5.3.1 and its USD Python bindings. The script writes assets beside itself. Append `-- --render` to generate Cycles views in docs. 重新导出后同步 Windows 网格头，再构建两端。默认跳过渲染。

```sh
blender --background --python-exit-code 1 --python assets/build_quad_blender.py
cp assets/quad_mesh_data.h windows/Sources/
```

## License · 开源协议

[MIT](LICENSE) · Copyright (c) 2026 R-0xy. Keep the copyright and license notice with redistributed copies. 再分发时请保留版权和许可声明。