#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Wraps colorbars.elf in a PS2-style disc image (SYSTEM.CNF + boot ELF), so the PS2 emulator boots it the way
# it boots a real game disc. Needs: pip install pycdlib
import io, os, sys
import pycdlib

here = os.path.dirname(os.path.abspath(__file__))
elf = open(os.path.join(here, 'colorbars.elf'), 'rb').read()
cnf = b'BOOT2 = cdrom0:\\SLUS_999.99;1\r\nVER = 1.00\r\nVMODE = NTSC\r\n'
iso = pycdlib.PyCdlib()
iso.new(interchange_level=1, vol_ident='MAXPS2_COLORBARS', sys_ident='PLAYSTATION')
iso.add_fp(io.BytesIO(cnf), len(cnf), '/SYSTEM.CNF;1')
iso.add_fp(io.BytesIO(elf), len(elf), '/SLUS_999.99;1')
out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(here, 'colorbars.iso')
iso.write(out)
iso.close()
print(out, os.path.getsize(out))
