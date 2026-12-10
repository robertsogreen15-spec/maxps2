#!/bin/sh
# Rebuilds colorbars.elf (needs clang + ld.lld with the MIPS target).
set -e
cd "$(dirname "$0")"
clang --target=mipsel-none-elf -march=mips3 -mabi=32 -O2 -ffreestanding -nostdlib -fno-pic -mno-abicalls -G0 \
	-c colorbars.c -o colorbars.o
ld.lld -T link.ld colorbars.o -o colorbars.elf
rm colorbars.o
