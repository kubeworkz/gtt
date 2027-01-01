#!/usr/bin/env python3
"""Generate the RV64 test program for tb_rv64_host.v.

The program is a small RV64I sequence that runs on rv64_core through the
big_riscv_host cache hierarchy. It uses only the instructions needed here:
ADDI, ADD, LD, SD, SB, LBU, BNE, JAL, JALR and EBREAK.

Memory layout (byte addresses, 8-byte memory words):
  0x0000..0x006F : near code, two 64-byte instruction lines (0..63, 64..127)
  0x0200..0x020F : data words (word 64 and 65); x4 = 0x200
  0x4000..0x4007 : far code at word 2048, same L1I set as 0x0000 but a
                   different tag; it jumps to far2
  0x8000..0x800F : far2 code at word 4096, also in the same L1I set; filling
                   its line evicts line 0 from the 2-way L1I set

Flow:
  - setup values and store/load through L1D (write-through invalidates)
  - count loop 4 times (branches, L1I hits)
  - store, byte store and loads at data words 64 and 65
  - first pass jumps to far code at 0x4000 and then far2 at 0x8000;
    those two lines fill both ways and evict line 0 from the 2-way L1I
    set. far2 returns to address 8, so the return fetch misses L1I and
    hits L2. far sets x20 = 1 so the second pass skips the jump and
    halts with EBREAK.

The output file has 64-bit words in $readmemh form with @word addresses.
"""
import os

def r(op, f3, f7, rd, rs1, rs2):
    return ((f7 & 0x7f) << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op

def i(op, f3, rd, rs1, imm):
    return ((imm & 0xfff) << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op

def s(op, f3, rs1, rs2, imm):
    imm &= 0xfff
    return (((imm >> 5) & 0x7f) << 25) | (rs2 << 20) | (rs1 << 15) | \
           (f3 << 12) | ((imm & 0x1f) << 7) | op

def b(op, f3, rs1, rs2, imm):
    imm &= 0x1fff
    return (((imm >> 12) & 1) << 31) | (((imm >> 5) & 0x3f) << 25) | \
           (rs2 << 20) | (rs1 << 15) | (f3 << 12) | \
           (((imm >> 1) & 0xf) << 8) | (((imm >> 11) & 1) << 7) | op

def j(op, rd, imm):
    imm &= 0x1fffff
    return (((imm >> 20) & 1) << 31) | (((imm >> 1) & 0x3ff) << 21) | \
           (((imm >> 11) & 1) << 20) | (((imm >> 12) & 0xff) << 12) | \
           (rd << 7) | op

def addi(rd, rs1, imm): return i(0x13, 0, rd, rs1, imm)
def add(rd, rs1, rs2):  return r(0x33, 0, 0, rd, rs1, rs2)
def ld(rd, rs1, imm):   return i(0x03, 3, rd, rs1, imm)
def lbu(rd, rs1, imm):  return i(0x03, 4, rd, rs1, imm)
def sd(rs2, rs1, imm):  return s(0x23, 3, rs1, rs2, imm)
def sb(rs2, rs1, imm):  return s(0x23, 0, rs1, rs2, imm)
def bne(rs1, rs2, imm): return b(0x63, 1, rs1, rs2, imm)
def jal(rd, imm):       return j(0x6f, rd, imm)
def jalr(rd, rs1, imm): return i(0x67, 0, rd, rs1, imm)

EBREAK = 0x00100073

def build():
    near = [
        addi(1, 0, 5),        # 0x00: x1 = 5
        addi(2, 0, 3),        # 0x04: x2 = 3
        # 0x08: resume point after the far routine
        add(3, 1, 2),         # 0x08: x3 = 8
        addi(4, 0, 512),      # 0x0C: x4 = 0x200 (data byte address)
        addi(8, 0, 4),        # 0x10: loop count
        addi(9, 0, 0),        # 0x14: loop counter
        sd(3, 4, 0),          # 0x18: data[0] = 8
        ld(5, 4, 0),          # 0x1C: x5 = 8
        add(6, 5, 1),         # 0x20: x6 = 13
        sd(6, 4, 0),          # 0x24: data[0] = 13
        ld(7, 4, 0),          # 0x28: x7 = 13
        addi(16, 0, 100),     # 0x2C
        addi(17, 0, 200),     # 0x30
        addi(18, 0, 300),     # 0x34
        addi(19, 0, 400),     # 0x38
        addi(0, 0, 0),        # 0x3C: nop
        # 0x40: second 64-byte instruction line
        addi(9, 9, 1),        # 0x40: loop: x9 += 1
        addi(8, 8, -1),       # 0x44: x8 -= 1
        bne(8, 0, -8),        # 0x48: branch to 0x40
        sd(9, 4, 8),          # 0x4C: data[1] = 4
        ld(10, 4, 8),         # 0x50: x10 = 4
        sb(3, 4, 1),          # 0x54: byte 1 of data[0] = 8 -> 0x080D
        lbu(11, 4, 1),        # 0x58: x11 = 8
        ld(12, 4, 0),         # 0x5C: x12 = 0x080D
        bne(20, 0, 8),        # 0x60: second pass -> 0x68 (done)
        jal(21, 0x4000 - 0x64), # 0x64: first pass -> far code
        EBREAK,               # 0x68: done
    ]
    far = [
        addi(20, 0, 1),       # 0x4000: mark far routine as run
        jal(0, 0x8000 - 0x4004),  # 0x4004: jump to far2 (same L1I set)
    ]
    far2 = [
        addi(14, 0, 291),     # 0x8000: x14 = 0x123
        addi(13, 0, 8),       # 0x8004: return to address 8
        jalr(0, 13, 0),       # 0x8008: jump back to near line 0
    ]
    return near, far, far2

def pack_words(insns):
    words = []
    for k in range(0, len(insns), 2):
        lo = insns[k] & 0xFFFFFFFF
        hi = insns[k + 1] & 0xFFFFFFFF if k + 1 < len(insns) else 0
        words.append(lo | (hi << 32))
    return words

def main():
    out = os.path.normpath(os.path.join(
        os.path.dirname(os.path.abspath(__file__)), "..", "firmware",
        "rv64_host_prog.hex"))
    near, far, far2 = build()
    near_words = pack_words(near)
    far_words = pack_words(far)
    far2_words = pack_words(far2)
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, "w") as f:
        f.write("@0\n")
        for w in near_words:
            f.write(f"{w:016x}\n")
        f.write("@800\n")
        for w in far_words:
            f.write(f"{w:016x}\n")
        f.write("@1000\n")
        for w in far2_words:
            f.write(f"{w:016x}\n")
    print(f"rv64_host_prog: {len(near)} near + {len(far)} far + {len(far2)} far2 instructions")

if __name__ == "__main__":
    main()
