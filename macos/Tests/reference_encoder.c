#include <unistd.h>
#include <util.h>
#include <math.h>
#include <stdio.h>
#include <errno.h>
#include <stdlib.h>
#include "reference_encoder.h"
#include <string.h>
#include <termios.h>
static int master, slave;
static char path[128];
const char *start_pty(void) {
    if (openpty(&master, &slave, path, NULL, NULL)) abort();
    return path;
}
void hangup_pty(void) {
    close(master);
    close(slave);
}
static void transmit(const uint8_t *data, size_t length) {
    while (length) {
        ssize_t n = write(master, data, length);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) abort();
        data += n;
        length -= n;
    }
}

// Independent wire fixtures. No native struct packing or host byte-order assumptions.
static size_t frame(uint8_t *dst, int v4, uint8_t code, const uint8_t *data, size_t n) {
    size_t i = 0;
    if (v4) dst[i++] = 0xaa;
    dst[i++] = v4 ? 0xaa : 0x88;
    dst[i++] = code;
    dst[i++] = (uint8_t)n;
    memcpy(dst + i, data, n);
    i += n;
    uint8_t sum = 0;
    for (size_t j = 0; j < i; ++j) sum += dst[j];
    dst[i] = sum;
    return i + 1;
}

static size_t words(uint8_t *dst, int v4, uint8_t code, const int *values, size_t n) {
    uint8_t b[28];
    if (n > sizeof b / 2) abort();
    for (size_t i = 0; i < n; ++i) {
        uint16_t u = (uint16_t)values[i];
        b[2*i] = (uint8_t)(u >> 8);
        b[2*i+1] = (uint8_t)u;
    }
    return frame(dst, v4, code, b, 2*n);
}

static size_t channels(uint8_t *dst, int v4, const float values[8]) {
    uint8_t b[32];
    _Static_assert(sizeof(float) == 4, "requires binary32");
    for (int i = 0; i < 8; ++i) {
        uint32_t bits;
        memcpy(&bits, values + i, sizeof bits);
        for (int j = 0; j < 4; ++j) b[4*i+j] = (uint8_t)(bits >> (8*j));
    }
    return frame(dst, v4, v4 ? 0xf1 : 0xa1, b, sizeof b);
}

static int clamp16(double value) {
    return (int)fmin(32767, fmax(-32768, value));
}

static size_t af(uint8_t *dst, int pitch_first, const int imu[9],
                 double pitch, double roll, double yaw) {
    if (!isfinite(pitch) || !isfinite(roll) || !isfinite(yaw)) return 0;
    int fields[14] = {0};
    memcpy(fields, imu, 9 * sizeof(int));
    fields[pitch_first ? 9 : 10] = clamp16(pitch * 100);
    fields[pitch_first ? 10 : 9] = clamp16(roll * 100);
    fields[11] = clamp16(yaw * 10);
    return words(dst, 0, 0xaf, fields, 14);
}

size_t reference_batch(uint8_t *out, size_t capacity, int v4, int pitch_first,
                       int powered, double seconds) {
    if (!out || !isfinite(seconds) || seconds < 0) return 0;
    double t = fmin(seconds, 7.5);
    double p = 24.775 * cos(t * 2 * M_PI / 3);
    double r = 16.625 * cos(t * 8 * M_PI / 15);
    double y = powered ? 32 * sin(t * M_PI / 3) : 0;
    int imu[9] = {0};
    if (powered) {
        double a = p * M_PI / 180, b = r * M_PI / 180;
        imu[0] = (int)(-4096 * sin(b) * cos(a));
        imu[1] = (int)(-4096 * sin(a));
        imu[2] = (int)(4096 * cos(a) * cos(b));
        imu[3] = (int)(-850 * sin(t * 2 * M_PI / 3));
        imu[4] = (int)(-457 * sin(t * 8 * M_PI / 15));
        imu[5] = (int)(550 * cos(t * M_PI / 3));
        imu[6] = 128; imu[7] = 202; imu[8] = -370;
    }
    int rc[] = {1420, 1500+(int)(3*y), 1500+(int)(8*r), 1500+(int)(8*p),
                1220, 1760, 1500, 1150, 1620, 0};
    int pwm[] = {1410+(int)(3*r), 1360-(int)(4*p), 1510-(int)(3*r), 1450+(int)(4*p)};
    uint8_t batch[128];
    size_t n = 0;
    if (v4) {
        int pose[] = {clamp16(r*100), clamp16(p*100), clamp16(y*100), 0, 185, 0x0201};
        n += words(batch+n, 1, 1, pose, 6);
        if (powered) {
            n += words(batch+n, 1, 2, imu, 9);
            n += words(batch+n, 1, 3, rc, 10);
            n += words(batch+n, 1, 5, (int[]){1178, 120}, 2);
            n += words(batch+n, 1, 6, pwm, 4);
        }
    } else {
        n += af(batch, pitch_first, imu, p, r, y);
        if (powered) {
            int ae[14];
            memcpy(ae, rc, 9*sizeof(int));
            memcpy(ae+9, pwm, sizeof pwm);
            ae[13] = 1178;
            n += words(batch+n, 0, 0xae, ae, 14);
        }
    }
    if (powered) {
        float ch[] = {12*sin(4*t), p, 9*cos(5*t), r, 6*sin(6*t), y, 7*cos(t), 3*sin(9*t)};
        n += channels(batch+n, v4, ch);
    }
    if (n > capacity) return 0;
    memcpy(out, batch, n);
    return n;
}

void send_tests(void) {
    uint8_t data[100];
    int zeros[9] = {0};
    size_t n = af(data, 1, zeros, NAN, 1, 2);
    n += af(data+n, 1, zeros, -999, 999, -9999);
    n += af(data+n, 1, zeros, -24.775, 16.625, 0);
    n += channels(data+n, 0, (float[]){-1, 2, .5, -4, 5, 6, 7, 8.25});
    if (n != sizeof data) abort();
    transmit(data, n);
}

#include <poll.h>
int check_tx(void) {
    struct pollfd p = {master, POLLIN, 0};
    unsigned char b[2];
    return poll(&p, 1, 1000) > 0 && read(master, b, 2) == 2 && b[0] == 0x45 && b[1] == 0x46;
}
#ifdef CAPTURE
#include <sys/wait.h>
#include <signal.h>
#include <mach/mach_time.h>
#include <pthread/qos.h>
int main(int argc, char **argv) {
    if (argc != 4) return 2;
    int powered = !strcmp(argv[3], "full");
    const char *port = start_pty();
    pid_t pid = fork();
    if (pid < 0) return 3;
    if (!pid) {
        close(master); close(slave);
        execl(argv[1], argv[1], "--mode", powered ? "v4" : "rpy", "--no-prefs", "--port", port, "--capture", argv[2], NULL);
        _exit(4);
    }
    // Keep a 50 ms cadence even when the test runner has background QoS.
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    struct termios settings;
    for (int i=0; i<500; ++i) {
        if (!tcgetattr(slave, &settings) && !(settings.c_lflag & ICANON)) {fprintf(stderr,"PTY %s ready after %d ticks\n",port,i);break;}
        usleep(20000);
    }
    int status;
    mach_timebase_info_data_t clock;
    mach_timebase_info(&clock);
    uint64_t start = mach_absolute_time();
    double ticks_per_second = 1e9 * clock.denom / clock.numer;
    for (int i=0; i<1000; ++i) {
        if (waitpid(pid, &status, WNOHANG)==pid)
            return WIFEXITED(status) ? WEXITSTATUS(status) : 5;
        uint8_t data[128];
        size_t count = reference_batch(data, sizeof data, powered, 0, powered, i * .05);
        if (!count) abort();
        transmit(data, count);
        mach_wait_until(start + (uint64_t)((i+1)*0.05*ticks_per_second));
    }
    kill(pid, SIGTERM);
    waitpid(pid, &status, 0);
    return 6;
}
#endif
