"""Measure a foreground ANO-Mac process on a private 20 Hz AF stream."""
import math
import os
from pathlib import Path
import struct
import subprocess
import sys
import termios
import time


def cpu_seconds(pid):
    elapsed = subprocess.check_output(['ps', '-p', str(pid), '-o', 'time='], text=True)
    minutes, seconds = elapsed.strip().split(':')
    return int(minutes) * 60 + float(seconds)


def measure(app):
    master, slave = os.openpty()
    path = os.ttyname(slave)
    proc = subprocess.Popen([app, '--mode', 'pry', '--no-prefs', '--port', path])
    try:
        deadline = time.monotonic() + 10
        while termios.tcgetattr(slave)[3] & termios.ICANON:
            if time.monotonic() > deadline or proc.poll() is not None:
                raise RuntimeError('PTY did not open')
            time.sleep(.02)
        os.set_blocking(master, False)
        start = time.monotonic()
        for i in range(260):
            if i == 60:
                t0, cpu0 = time.monotonic(), cpu_seconds(proc.pid)
            packet = b'\x88\xaf\x1c' + struct.pack('>18xhhh4x', int(-2477*math.cos(i*.09)),
                                                   int(1662*math.sin(i*.08)), 0)
            if proc.poll() is not None or os.write(master, packet + bytes([sum(packet) % 256])) != 32:
                raise RuntimeError('PTY stream interrupted')
            time.sleep(max(0, start + (i+1)*.05 - time.monotonic()))
        duration = time.monotonic() - t0
        used = cpu_seconds(proc.pid) - cpu0
        print(f'{path} 200 frames / {duration:.3f}s = {200/duration:.2f} Hz, '
              f'process CPU {used:.2f}s ({100*used/duration:.2f}% of one core)')
    finally:
        proc.terminate()
        proc.wait(timeout=5)
        os.close(master)
        os.close(slave)


if __name__ == '__main__':
    measure(sys.argv[1] if len(sys.argv)>1 else
            Path(__file__).resolve().parents[2] / 'build/ANO-Mac.app/Contents/MacOS/ANO-Mac')
