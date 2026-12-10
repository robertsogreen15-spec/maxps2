// SPDX-License-Identifier: GPL-3.0-or-later
// Maxps2 PS2 boot test: a tiny bare-metal PS2 program (no SDK, no BIOS calls except SetGsCrt) that turns on
// the display and draws moving colour bars with the GS every frame. Built with clang for MIPS.
#include <stdint.h>

#define REG32(a) (*(volatile uint32_t *)(a))
// GS privileged registers (64-bit, written as two 32-bit halves: low first)
#define GS_PMODE 0x12000000
#define GS_SMODE2 0x12000020
#define GS_DISPFB1 0x12000070
#define GS_DISPLAY1 0x12000080
#define GS_BGCOLOR 0x120000E0
#define GS_CSR 0x12001000
// DMA channel 2 (GIF)
#define D2_CHCR 0x1000A000
#define D2_MADR 0x1000A010
#define D2_QWC 0x1000A020
#define D_CTRL 0x1000E000

static void W64(uint32_t a, uint32_t lo, uint32_t hi) { REG32(a) = lo; REG32(a + 4) = hi; }

typedef struct { uint32_t w[4]; } __attribute__((aligned(16))) qword;
static qword packet[64];

static int Ad(int i, uint32_t reg, uint32_t lo, uint32_t hi) {
	packet[i].w[0] = lo; packet[i].w[1] = hi; packet[i].w[2] = reg; packet[i].w[3] = 0;
	return i + 1;
}

static void SetGsCrt(int interlace, int mode, int ffmd) {
	register int v1 __asm__("$3") = 2;
	register int a0 __asm__("$4") = interlace;
	register int a1 __asm__("$5") = mode;
	register int a2 __asm__("$6") = ffmd;
	__asm__ volatile("syscall" : "+r"(v1) : "r"(a0), "r"(a1), "r"(a2) : "memory");
}

static void Send(int qwc) {
	REG32(D2_MADR) = (uint32_t)packet & 0x0FFFFFFF;
	REG32(D2_QWC) = qwc;
	REG32(D2_CHCR) = 0x101; // From memory, normal mode, start
	while (REG32(D2_CHCR) & 0x100) {
	}
}

static uint32_t Xy(int x, int y) { return ((uint32_t)(x * 16) & 0xFFFF) | ((uint32_t)(y * 16) << 16); }

void Main(void) {
	SetGsCrt(1, 2, 0); // Interlaced NTSC, field mode
	W64(GS_PMODE, 0xFF25, 0);           // Circuit 1 on, alpha from ALP
	W64(GS_SMODE2, 1, 0);
	W64(GS_DISPFB1, 10 << 9, 0);        // FBP 0, width 640, PSMCT32
	W64(GS_DISPLAY1, 0x01832290, 0x1BF9FF); // 640x448 NTSC
	W64(GS_BGCOLOR, 0, 0);
	REG32(D_CTRL) = 1;

	static const uint32_t colors[] = {0x80FFFFFF, 0x8000FFFF, 0x80FFFF00, 0x8000FF00,
	                                  0x80FF00FF, 0x800000FF, 0x80FF0000, 0x80101010};
	for (uint32_t frame = 0;; frame++) {
		int i = 1;
		i = Ad(i, 0x4C, 10 << 16, 0);                 // FRAME_1: FBP 0, FBW 10, PSMCT32
		i = Ad(i, 0x40, 639 << 16, 447 << 16);        // SCISSOR_1
		i = Ad(i, 0x18, 0, 0);                        // XYOFFSET_1
		i = Ad(i, 0x47, 0x30000, 0);                  // TEST_1: z test always
		i = Ad(i, 0x4E, 0x100, 1);                    // ZBUF_1: no z writes
		i = Ad(i, 0x00, 6, 0);                        // PRIM: sprite
		for (int b = 0; b < 8; b++) {
			int x0 = (b * 80 + frame * 2) % 640;
			i = Ad(i, 0x01, colors[b], 0);            // RGBAQ
			i = Ad(i, 0x05, Xy(x0, 0), 0);            // XYZ2
			i = Ad(i, 0x05, Xy(x0 + 80 > 640 ? 640 : x0 + 80, 448), 0);
		}
		const int n = i - 1;
		packet[0].w[0] = (uint32_t)n | 0x8000;        // NLOOP, EOP
		packet[0].w[1] = 1u << 28;                    // NREG 1, PACKED
		packet[0].w[2] = 0xE;                         // A+D
		packet[0].w[3] = 0;
		Send(i);
		W64(GS_DISPFB1, 10 << 9, 0);                  // Re-latch the display each frame like a game
		REG32(GS_CSR) = 8;                            // Clear vsync flag, then wait for the next one
		while (!(REG32(GS_CSR) & 8)) {
		}
	}
}

__asm__(".section .text.start\n.globl _start\n_start:\n"
        "  la $sp, stack_top\n  jal Main\n  nop\n1: b 1b\n  nop\n");
static uint8_t stack[16384] __attribute__((aligned(16), used));
__asm__(".data\n.globl stack_top\n.set stack_top, stack + 16384\n");
