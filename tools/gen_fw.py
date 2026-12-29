#!/usr/bin/env python3
"""Generate the five role firmwares (RV32I) for the Tensix-style tile.

Roles:
  BRISC  (core 0): waits for packers, sends 4 result words over NoC0 (dst 1,1)
  NCRISC (core 1): receives 4 flits from NoC0 and stores them into L1
  TRISC0 (core 2): configures + starts both unpackers, waits for done
  TRISC1 (core 3): starts FPU matmul, then SFPU op, waits for done
  TRISC2 (core 4): starts 4 packers, waits for done

CPU memory map used by firmware:
  L1 byte addresses 0x0000..0x3FFF (word address = byte/4)
  L1 layout: A at word 0, B at word TILE*TILE/2, C at word TILE*TILE,
             RX landing zone at word 3840 (0xF00)
  MMIO at 0xFF000000 (see rtl/tile_ctrl.v)
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from rv32as import Asm  # noqa: E402

MMIO = 0xFF000000


def reg_off(base, off):
    return base + off


def fw_brisc(TILE):
    nelems = TILE * TILE
    c_base = nelems            # word address of output tile C
    a = Asm()
    a.li(10, MMIO)
    a.label("wait_pack")
    a.lw(11, 0xD8, 10)
    a.andi(11, 11, 4)
    a.beq(11, 0, "wait_pack")
    # arm NoC0 packet: dst_x=1, dst_y=1 -> {y[1:0], x[1:0]} = 0b0101
    a.li(11, 5)
    a.sw(11, 0xBC, 10)
    a.li(16, c_base * 4)       # byte address of first result word
    a.li(17, 4)                # flits in packet
    a.label("send")
    a.label("tx_wait")
    a.lw(12, 0xB8, 10)
    a.andi(12, 12, 1)
    a.beq(12, 0, "tx_wait")
    a.lw(13, 0, 16)
    a.addi(17, 17, -1)
    a.beq(17, 0, "send_tail")
    a.sw(13, 0xC0, 10)
    a.addi(16, 16, 4)
    a.j("send")
    a.label("send_tail")
    a.sw(13, 0xC4, 10)
    a.li(15, 8)
    a.sw(15, 0xD8, 10)
    a.label("end")
    a.j("end")
    return a


def fw_ncrisc(TILE):
    rx_word = 3840
    a = Asm()
    a.li(10, MMIO)
    a.li(16, rx_word * 4)
    a.li(17, 4)
    a.label("rx")
    a.label("rx_wait")
    a.lw(12, 0xB0, 10)
    a.andi(12, 12, 1)
    a.beq(12, 0, "rx_wait")
    a.lw(13, 0xB4, 10)
    a.sw(13, 0, 16)
    a.addi(16, 16, 4)
    a.addi(17, 17, -1)
    a.bne(17, 0, "rx")
    a.li(15, 16)
    a.sw(15, 0xD8, 10)
    a.label("end")
    a.j("end")
    return a


def fw_trisc0(TILE):
    nelems = TILE * TILE
    a_word = 0
    b_word = nelems // 2
    a = Asm()
    a.li(10, MMIO)
    # unpacker 0 -> SrcA, format 0 (bf16 pairs)
    a.sw(0, 0x10, 10)
    a.sw(0, 0x14, 10)
    a.li(11, 1)
    a.sw(11, 0x18, 10)
    # unpacker 1 -> SrcB
    a.li(11, b_word)
    a.sw(11, 0x20, 10)
    a.sw(0, 0x24, 10)
    a.li(11, 1)
    a.sw(11, 0x28, 10)
    a.label("wait")
    a.lw(12, 0xD4, 10)
    a.andi(12, 12, 3)
    a.li(13, 3)
    a.bne(12, 13, "wait")
    a.li(15, 1)
    a.sw(15, 0xD8, 10)
    a.label("end")
    a.j("end")
    return a


def fw_trisc1(TILE, sfpu_op=4):
    a = Asm()
    a.li(10, MMIO)
    a.label("wait_unpack")
    a.lw(11, 0xD8, 10)
    a.andi(11, 11, 1)
    a.beq(11, 0, "wait_unpack")
    # FPU: Dst = SrcA x SrcB
    a.li(11, 1)
    a.sw(11, 0x70, 10)
    a.label("wait_fpu")
    a.lw(12, 0xD4, 10)
    a.andi(12, 12, 4)
    a.beq(12, 0, "wait_fpu")
    # SFPU: unary op on Dst (4 = GELU)
    a.li(11, sfpu_op)
    a.sw(11, 0x80, 10)
    a.li(11, 1)
    a.sw(11, 0x84, 10)
    a.label("wait_sfpu")
    a.lw(12, 0xD4, 10)
    a.andi(12, 12, 8)
    a.beq(12, 0, "wait_sfpu")
    a.li(15, 2)
    a.sw(15, 0xD8, 10)
    a.label("end")
    a.j("end")
    return a


def fw_trisc2(TILE):
    nelems = TILE * TILE
    c_base = nelems
    rows_per_packer = TILE // 4
    words_per_packer = rows_per_packer * TILE // 2
    a = Asm()
    a.li(10, MMIO)
    a.label("wait_sfpu")
    a.lw(11, 0xD8, 10)
    a.andi(11, 11, 2)
    a.beq(11, 0, "wait_sfpu")
    a.li(12, 1)
    for p in range(4):
        base = c_base + p * words_per_packer
        a.li(11, base)
        a.sw(11, 0x30 + 0x10 * p, 10)
        a.sw(0, 0x34 + 0x10 * p, 10)
        a.sw(12, 0x38 + 0x10 * p, 10)
    a.label("wait_pack")
    a.lw(13, 0xD4, 10)
    a.srli(13, 13, 4)
    a.andi(13, 13, 15)
    a.li(14, 15)
    a.bne(13, 14, "wait_pack")
    a.li(15, 4)
    a.sw(15, 0xD8, 10)
    a.label("end")
    a.j("end")
    return a


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tile", type=int, default=8)
    ap.add_argument("--out", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "firmware"))
    ap.add_argument("--suffix", default="")
    args = ap.parse_args()
    out = os.path.normpath(args.out)
    os.makedirs(out, exist_ok=True)
    progs = {
        "brisc": fw_brisc(args.tile),
        "ncrisc": fw_ncrisc(args.tile),
        "trisc0": fw_trisc0(args.tile),
        "trisc1": fw_trisc1(args.tile),
        "trisc2": fw_trisc2(args.tile),
    }
    for name, asm in progs.items():
        n = asm.write_hex(os.path.join(out, f"{name}{args.suffix}.hex"))
        print(f"{name}{args.suffix}: {n} instructions")


if __name__ == "__main__":
    main()
