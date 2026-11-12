/*
 * fbcolour -- inspect and drive /dev/graphics/fb0 from a root shell on the
 * B8000-F, for pinning down where a channel swap happens.
 *
 * Build (host has no 32-bit libc, so link statically with the NDK 4.6):
 *
 *   CC=$HOME/android/android-ndk-r9b/toolchains/arm-linux-androideabi-4.6/\
 *      prebuilt/linux-x86_64/bin/arm-linux-androideabi-gcc
 *   $CC --sysroot=$HOME/android/android-ndk-r9b/platforms/android-19/arch-arm \
 *       -std=gnu99 -static -O2 -o fbcolour fbcolour.c
 *
 * Usage:
 *   fbcolour info                     dump fb_var / fb_fix
 *   fbcolour fill <r> <g> <b> [secs]  paint a solid colour (honours bpp)
 *   fbcolour mode <roff> <boff> <r> <g> <b> [secs]
 *                                     declare a different channel order via
 *                                     FBIOPUT_VSCREENINFO, force the overlay
 *                                     layer to be reprogrammed with
 *                                     FBIOPAN_DISPLAY, then paint
 *
 * Why it exists: pushing a known colour through fb0 and reading the glass is
 * the only way to tell a userspace channel swap from a panel/DSI one.  What it
 * measured on this unit is written up in AGENTS.md §13.
 *
 * Note: `fill` uses plain write() calls, because the TWRP userspace is 16bpp
 * and mmap()+ioctl paths differ between the two; write() works in both.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/ioctl.h>
#include <linux/fb.h>

#define CHUNK (64 * 1024)

static int fb_bpp(void)
{
    int fd = open("/sys/class/graphics/fb0/bits_per_pixel", O_RDONLY);
    char b[16] = {0};
    if (fd < 0) return 32;
    if (read(fd, b, sizeof(b) - 1) < 0) { close(fd); return 32; }
    close(fd);
    return atoi(b);
}

static int paint(int secs, unsigned r, unsigned g, unsigned b, int bpp)
{
    unsigned char p[CHUNK];
    if (bpp == 16) {
        unsigned v = ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3);
        for (size_t i = 0; i < sizeof(p); i += 2) { p[i] = v & 0xff; p[i + 1] = v >> 8; }
    } else {
        for (size_t i = 0; i < sizeof(p); i += 4) {
            p[i] = r; p[i + 1] = g; p[i + 2] = b; p[i + 3] = 0xff;
        }
    }
    /* both pages: 1280 x 1600 x bytes-per-pixel */
    size_t total = (size_t)1280 * 1600 * (bpp / 8);
    for (int s = 0; s < secs; s++) {
        int fd = open("/dev/graphics/fb0", O_WRONLY);
        if (fd < 0) { perror("open"); return 1; }
        for (size_t done = 0; done < total; done += CHUNK) {
            size_t n = (total - done < CHUNK) ? total - done : CHUNK;
            if (write(fd, p, n) != (ssize_t)n) { perror("write"); close(fd); return 1; }
        }
        close(fd);
        fprintf(stderr, "bpp=%d painted R=%u G=%u B=%u (second %d)\n", bpp, r, g, b, s + 1);
        if (s + 1 < secs) usleep(1000000);
    }
    return 0;
}

static int info(void)
{
    int fd = open("/dev/graphics/fb0", O_RDWR);
    struct fb_var_screeninfo v;
    struct fb_fix_screeninfo f;
    if (fd < 0) { perror("open"); return 1; }
    if (ioctl(fd, FBIOGET_VSCREENINFO, &v) || ioctl(fd, FBIOGET_FSCREENINFO, &f)) {
        perror("ioctl"); close(fd); return 1;
    }
    printf("var: %ux%u virt %ux%u bpp=%u\n", v.xres, v.yres, v.xres_virtual, v.yres_virtual,
           v.bits_per_pixel);
    printf("red:   offset=%u length=%u\n", v.red.offset, v.red.length);
    printf("green: offset=%u length=%u\n", v.green.offset, v.green.length);
    printf("blue:  offset=%u length=%u\n", v.blue.offset, v.blue.length);
    printf("transp: offset=%u length=%u\n", v.transp.offset, v.transp.length);
    printf("fix: line_length=%u smem_len=%u id=%s\n", f.line_length, f.smem_len, f.id);
    close(fd);
    return 0;
}

int main(int argc, char **argv)
{
    if (argc >= 2 && !strcmp(argv[1], "info"))
        return info();

    if (argc >= 5 && !strcmp(argv[1], "fill"))
        return paint(argc > 5 ? atoi(argv[5]) : 1,
                     strtoul(argv[2], 0, 0), strtoul(argv[3], 0, 0), strtoul(argv[4], 0, 0),
                     fb_bpp());

    if (argc >= 7 && !strcmp(argv[1], "mode")) {
        unsigned ro = strtoul(argv[2], 0, 0), bo = strtoul(argv[3], 0, 0);
        int fd = open("/dev/graphics/fb0", O_RDWR);
        if (fd < 0) { perror("open"); return 1; }
        struct fb_var_screeninfo v;
        if (ioctl(fd, FBIOGET_VSCREENINFO, &v) < 0) { perror("FBIOGET_VSCREENINFO"); return 1; }
        v.bits_per_pixel = 32;
        v.red.offset = ro;    v.red.length = 8;
        v.green.offset = 8;   v.green.length = 8;
        v.blue.offset = bo;   v.blue.length = 8;
        v.transp.offset = 24; v.transp.length = 8;
        v.activate = FB_ACTIVATE_NOW;
        if (ioctl(fd, FBIOPUT_VSCREENINFO, &v) < 0) { perror("FBIOPUT_VSCREENINFO"); return 1; }
        /* mtkfb only marks the overlay dirty in set_par; a pan applies it */
        if (ioctl(fd, FBIOGET_VSCREENINFO, &v) == 0 && ioctl(fd, FBIOPAN_DISPLAY, &v) < 0)
            perror("FBIOPAN_DISPLAY");
        close(fd);
        return paint(argc > 7 ? atoi(argv[7]) : 1,
                     strtoul(argv[4], 0, 0), strtoul(argv[5], 0, 0), strtoul(argv[6], 0, 0), 32);
    }

    fprintf(stderr,
            "usage: %s info\n"
            "       %s fill <r> <g> <b> [secs]\n"
            "       %s mode <red_off> <blue_off> <r> <g> <b> [secs]\n",
            argv[0], argv[0], argv[0]);
    return 2;
}
