#!/usr/bin/env python3
"""Minimal RV32I assembler (subset needed by the tile firmware).

Pseudo-instructions: li, j, nop. Labels are resolved in a second pass.
Encodings follow the RISC-V unprivileged ISA specification (RV32I).
"""
import struct


class Asm:
    def __init__(self):
        self.items = []
        self.labels = {}

    # ---- layout ----
    def label(self, name):
        if name in self.labels:
            raise ValueError(f"duplicate label {name}")
        self.labels[name] = len(self.items) * 4

    def pc(self):
        return len(self.items) * 4

    # ---- helpers ----
    def _emit(self, word):
        self.items.append(word & 0xFFFFFFFF)

    def _r(self, f7, rs2, rs1, f3, rd, op=0x33):
        self._emit((f7 << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op)

    def _i(self, imm, rs1, f3, rd, op=0x13):
        self._emit(((imm & 0xFFF) << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op)

    def _s(self, imm, rs2, rs1, f3=2):
        self._emit((((imm >> 5) & 0x7F) << 25) | (rs2 << 20) | (rs1 << 15) |
                   (f3 << 12) | ((imm & 0x1F) << 7) | 0x23)

    # ---- instructions ----
    def lui(self, rd, imm20):
        self._emit(((imm20 & 0xFFFFF) << 12) | (rd << 7) | 0x37)

    def auipc(self, rd, imm20):
        self._emit(((imm20 & 0xFFFFF) << 12) | (rd << 7) | 0x17)

    def addi(self, rd, rs1, imm):
        if rd == 0:
            rd = 0
        self._i(imm, rs1, 0, rd)

    def andi(self, rd, rs1, imm):
        self._i(imm, rs1, 7, rd)

    def ori(self, rd, rs1, imm):
        self._i(imm, rs1, 6, rd)

    def xori(self, rd, rs1, imm):
        self._i(imm, rs1, 4, rd)

    def slli(self, rd, rs1, shamt):
        self._i(shamt & 0x1F, rs1, 1, rd)

    def srli(self, rd, rs1, shamt):
        self._i(shamt & 0x1F, rs1, 5, rd)

    def add(self, rd, rs1, rs2):
        self._r(0x00, rs2, rs1, 0, rd)

    def sub(self, rd, rs1, rs2):
        self._r(0x20, rs2, rs1, 0, rd)

    def or_(self, rd, rs1, rs2):
        self._r(0x00, rs2, rs1, 6, rd)

    def and_(self, rd, rs1, rs2):
        self._r(0x00, rs2, rs1, 7, rd)

    def mul(self, rd, rs1, rs2):
        self._r(0x01, rs2, rs1, 0, rd)

    def div(self, rd, rs1, rs2):
        self._r(0x01, rs2, rs1, 4, rd)

    def rem(self, rd, rs1, rs2):
        self._r(0x01, rs2, rs1, 6, rd)

    def lw(self, rd, off, rs1):
        self._i(off, rs1, 2, rd, 0x03)

    def sw(self, rs2, off, rs1):
        self._s(off, rs2, rs1)

    def _br(self, f3, rs1, rs2, label):
        self.items.append(("B", f3, rs1, rs2, label))

    def beq(self, rs1, rs2, label):
        self._br(0, rs1, rs2, label)

    def bne(self, rs1, rs2, label):
        self._br(1, rs1, rs2, label)

    def blt(self, rs1, rs2, label):
        self._br(4, rs1, rs2, label)

    def bge(self, rs1, rs2, label):
        self._br(5, rs1, rs2, label)

    def jal(self, rd, label):
        self.items.append(("J", rd, label))

    def j(self, label):
        self.jal(0, label)

    def nop(self):
        self.addi(0, 0, 0)

    def li(self, rd, val):
        """Load a 32-bit constant (lui + addi)."""
        val &= 0xFFFFFFFF
        sval = val - (1 << 32) if val >= (1 << 31) else val
        if -2048 <= sval <= 2047:
            self.addi(rd, 0, sval)
        else:
            hi = ((val + 0x800) >> 12) & 0xFFFFF
            lo = val - ((hi << 12) & 0xFFFFFFFF)
            if lo >= 0x800:
                lo -= 0x1000
            if lo < -0x800:
                lo += 0x1000
            self.lui(rd, hi)
            if lo != 0:
                self.addi(rd, rd, lo)

    # ---- assembly ----
    def assemble(self):
        words = []
        for idx, it in enumerate(self.items):
            pc = idx * 4
            if isinstance(it, tuple):
                kind = it[0]
                if kind == "B":
                    _, f3, rs1, rs2, label = it
                    if label not in self.labels:
                        raise ValueError(f"undefined label {label}")
                    imm = self.labels[label] - pc
                    if imm < -4096 or imm > 4094:
                        raise ValueError(f"branch out of range: {label} ({imm})")
                    imm &= 0x1FFF
                    w = (((imm >> 12) & 1) << 31) | (((imm >> 5) & 0x3F) << 25) | \
                        (rs2 << 20) | (rs1 << 15) | (f3 << 12) | \
                        (((imm >> 1) & 0xF) << 8) | (((imm >> 11) & 1) << 7) | 0x63
                    words.append(w)
                elif kind == "J":
                    _, rd, label = it
                    if label not in self.labels:
                        raise ValueError(f"undefined label {label}")
                    imm = self.labels[label] - pc
                    if imm < -(1 << 20) or imm > (1 << 20) - 2:
                        raise ValueError(f"jal out of range: {label} ({imm})")
                    imm &= 0x1FFFFF
                    w = (((imm >> 20) & 1) << 31) | (((imm >> 1) & 0x3FF) << 21) | \
                        (((imm >> 11) & 1) << 20) | (((imm >> 12) & 0xFF) << 12) | \
                        (rd << 7) | 0x6F
                    words.append(w)
                else:
                    raise ValueError(f"unknown item {it}")
            else:
                words.append(it)
        assert len(words) <= 512, "firmware does not fit in 512-word IMEM"
        return words

    def write_hex(self, path):
        words = self.assemble()
        with open(path, "w") as f:
            for w in words:
                f.write(f"{w:08x}\n")
        return len(words)


def write_hex_words(path, words, width=8):
    with open(path, "w") as f:
        for w in words:
            f.write(f"{w & ((1 << (4 * width)) - 1):0{width}x}\n")
