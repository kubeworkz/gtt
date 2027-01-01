#!/usr/bin/env python3
"""Generate the five role firmwares (RV32I) for the Tensix-style tile.

Roles:
  BRISC  (core 0, NoC0): waits for packers, sends 4 result words over NoC0
                          (dst 1,1), receives 4 NoC0 flits into L1 words
                          3840..3843, checks MUL/DIV and 8 KiB D-scratch
  NCRISC (core 1, NoC1): receives 4 NoC1 flits into L1 words 3844..3847
                          and sends the same 4 words back out on NoC1
  TRISC0 (core 2): configures + starts both unpackers, waits for done
  TRISC1 (core 3): starts FPU matmul, then SFPU op, waits for done
  TRISC2 (core 4): starts 4 packers, waits for done

CPU memory map used by firmware:
  L1 byte addresses 0x0000..0x3FFF (word address = byte/4)
  L1 layout: A at word 0, B at word TILE*TILE/2, C at word TILE*TILE,
             NoC0 RX landing zone at words 3840..3843,
             NoC1 RX landing zone at words 3844..3847,
             MUL/DIV and D-scratch results at words 3848..3849,
             128-bit SFPU vector path results at words 3850..3853,
             optional L1 boundary results at words 3854..3855
  D-scratch byte addresses 0x0000_4000..0x0000_5FFF (8 KiB, per core)
  MMIO at 0xFF000000 (see rtl/tile_ctrl.v)

With --l1-kib (for example --l1-aw 19 --l1-kib 1536 for the 1536 KiB L1
model), BRISC also writes the last L1 word, reads it back into L1 word
3854, reads the first word above the L1 size (must be 0) into word 3855,
and places D-scratch at 1<<(l1_aw+2).
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from rv32as import Asm  # noqa: E402

MMIO = 0xFF000000


def reg_off(base, off):
    return base + off


def fw_brisc(TILE, l1_aw=None, l1_kib=None):
    nelems = TILE * TILE
    c_base = nelems            # word address of output tile C
    if l1_aw is None:
        l1_aw = 14 if TILE >= 64 else 12
    rx_word = 8192 if TILE >= 64 else 3840  # NoC0 RX landing zone
    test_word0 = rx_word + 8   # MUL/DIV result word
    vec_word = rx_word + 10    # 128-bit SFPU vector results
    ds_base = 1 << (l1_aw + 2) # D-scratch byte base
    ds_top = ds_base + 0x1FFC  # D-scratch last word
    a = Asm()
    a.li(10, MMIO)
    a.label("wait_pack")
    a.lw(11, 0xD8, 10)
    a.andi(11, 11, 4)
    a.beq(11, 0, "wait_pack")
    # arm NoC0 packet: dst_x=1, dst_y=1 -> {y[3:0], x[3:0]} = 0x11
    a.li(11, 17)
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
    # receive 4 flits from NoC0 into L1 words 3840..3843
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
    # MUL/DIV check: 7*6/5 = 8, write to D-scratch and read back
    a.li(18, 7)
    a.li(19, 6)
    a.mul(20, 18, 19)
    a.li(21, 5)
    a.div(22, 20, 21)
    a.li(23, ds_base)          # D-scratch byte base
    a.sw(22, 0, 23)
    a.lw(24, 0, 23)
    a.li(25, test_word0 * 4)
    a.sw(24, 0, 25)
    # D-scratch upper bank: word 2047
    a.li(23, ds_top)
    a.li(26, 0x5A5A_5A5A)
    a.sw(26, 0, 23)
    a.lw(27, 0, 23)
    a.sw(27, 4, 25)
    # 128-bit SFPU vector path check: NEG on 4 fp32 lanes
    a.li(18, 0x3F80_0000)      # 1.0
    a.li(19, 0xC000_0000)      # -2.0
    a.li(20, 0x3F00_0000)      # 0.5
    a.li(21, 0xC080_0000)      # -4.0
    a.sw(18, 0x90, 10)
    a.sw(19, 0x94, 10)
    a.sw(20, 0x98, 10)
    a.sw(21, 0x9C, 10)
    a.li(22, 5)                # NEG op
    a.sw(22, 0xA0, 10)
    a.li(22, 1)
    a.sw(22, 0xA4, 10)         # VEC128_START
    a.label("vec_wait")
    a.lw(23, 0xAC, 10)
    a.andi(23, 23, 1)
    a.beq(23, 0, "vec_wait")
    a.lw(24, 0x90, 10)
    a.lw(25, 0x94, 10)
    a.lw(26, 0x98, 10)
    a.lw(27, 0x9C, 10)
    a.li(16, vec_word * 4)
    a.sw(24, 0, 16)
    a.sw(25, 4, 16)
    a.sw(26, 8, 16)
    a.sw(27, 12, 16)
    if l1_kib is not None:
        # L1 boundary check: last word of L1, then the first word above it
        l1_words = l1_kib * 256
        bnd_word = vec_word + 4
        a.li(16, (l1_words - 1) * 4)
        a.li(17, 0xC0FF_EE01)
        a.sw(17, 0, 16)
        a.lw(18, 0, 16)
        a.li(19, bnd_word * 4)
        a.sw(18, 0, 19)
        a.li(16, l1_words * 4)
        a.lw(18, 0, 16)
        a.sw(18, 4, 19)
    a.li(15, 8)
    a.sw(15, 0xD8, 10)
    a.label("end")
    a.j("end")
    return a


def fw_ncrisc(TILE):
    rx1_word = 8196 if TILE >= 64 else 3844  # NoC1 RX landing zone
    a = Asm()
    a.li(10, MMIO)
    a.li(16, rx1_word * 4)
    a.li(17, 4)
    a.label("rx")
    a.label("rx_wait")
    a.lw(12, 0xE0, 10)
    a.andi(12, 12, 1)
    a.beq(12, 0, "rx_wait")
    a.lw(13, 0xE4, 10)
    a.sw(13, 0, 16)
    a.addi(16, 16, 4)
    a.addi(17, 17, -1)
    a.bne(17, 0, "rx")
    # send the same 4 words back out on NoC1 to (1,1)
    a.li(11, 17)
    a.sw(11, 0xEC, 10)
    a.li(16, rx1_word * 4)
    a.li(17, 4)
    a.label("send")
    a.label("tx_wait")
    a.lw(12, 0xE8, 10)
    a.andi(12, 12, 1)
    a.beq(12, 0, "tx_wait")
    a.lw(13, 0, 16)
    a.addi(17, 17, -1)
    a.beq(17, 0, "send_tail")
    a.sw(13, 0xF0, 10)
    a.addi(16, 16, 4)
    a.j("send")
    a.label("send_tail")
    a.sw(13, 0xF4, 10)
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


def _chip_dst(x, y, XW=4, YW=4):
    return (y << XW) | x


def _chip_req(rx, ry, body, XW=4, YW=4):
    rq_w = XW + YW
    body_w = 32 - rq_w
    return (_chip_dst(rx, ry, XW, YW) << body_w) | (body & ((1 << body_w) - 1))


CHIP_BODY_DRAM = 0xDEAD01
CHIP_BODY_ETH = 0xE7E702
CHIP_BODY_HOST0 = 0x405703
CHIP_BODY_HOST1 = 0x405704


def fw_chip_src(src=(2, 1), sink=(1, 1), dram=(0, 1), eth=(1, 0),
                host0=(3, 1), host1=(3, 2), XW=4, YW=4,
                l1_aw=None, l1_kib=None):
    """Chip test source tile BRISC (NoC0).

    Sends 4 words from L1 words 0..3 to the sink tile, receives the 4-word
    echo into L1 words 3840..3843, then sends one request flit each to the
    DRAM, Ethernet and host endpoints and receives their replies.
    """
    a = Asm()
    a.li(10, MMIO)
    # send 4 flits to the sink tile
    a.li(11, _chip_dst(sink[0], sink[1], XW, YW))
    a.sw(11, 0xBC, 10)
    a.li(16, 0)
    a.li(17, 4)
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
    # receive 4 echo flits into L1 words 3840..3843
    a.li(16, 3840 * 4)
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
    # request/response checks: reply_dst = this source tile
    a.li(16, 3854 * 4)
    # DRAM endpoint request
    a.li(11, _chip_dst(dram[0], dram[1], XW, YW))
    a.sw(11, 0xBC, 10)
    a.label("dram_wait")
    a.lw(12, 0xB8, 10)
    a.andi(12, 12, 1)
    a.beq(12, 0, "dram_wait")
    a.li(13, _chip_req(src[0], src[1], CHIP_BODY_DRAM, XW, YW))
    a.sw(13, 0xC4, 10)
    a.label("dram_rx_wait")
    a.lw(12, 0xB0, 10)
    a.andi(12, 12, 1)
    a.beq(12, 0, "dram_rx_wait")
    a.lw(13, 0xB4, 10)
    a.sw(13, 0, 16)
    a.addi(16, 16, 4)
    # Ethernet endpoint request
    a.li(11, _chip_dst(eth[0], eth[1], XW, YW))
    a.sw(11, 0xBC, 10)
    a.label("eth_wait")
    a.lw(12, 0xB8, 10)
    a.andi(12, 12, 1)
    a.beq(12, 0, "eth_wait")
    a.li(13, _chip_req(src[0], src[1], CHIP_BODY_ETH, XW, YW))
    a.sw(13, 0xC4, 10)
    a.label("eth_rx_wait")
    a.lw(12, 0xB0, 10)
    a.andi(12, 12, 1)
    a.beq(12, 0, "eth_rx_wait")
    a.lw(13, 0xB4, 10)
    a.sw(13, 0, 16)
    a.addi(16, 16, 4)
    # host 0 endpoint request
    a.li(11, _chip_dst(host0[0], host0[1], XW, YW))
    a.sw(11, 0xBC, 10)
    a.label("host_wait")
    a.lw(12, 0xB8, 10)
    a.andi(12, 12, 1)
    a.beq(12, 0, "host_wait")
    a.li(13, _chip_req(src[0], src[1], CHIP_BODY_HOST0, XW, YW))
    a.sw(13, 0xC4, 10)
    a.label("host_rx_wait")
    a.lw(12, 0xB0, 10)
    a.andi(12, 12, 1)
    a.beq(12, 0, "host_rx_wait")
    a.lw(13, 0xB4, 10)
    a.sw(13, 0, 16)
    a.addi(16, 16, 4)
    # host 1 endpoint request
    a.li(11, _chip_dst(host1[0], host1[1], XW, YW))
    a.sw(11, 0xBC, 10)
    a.label("host1_wait")
    a.lw(12, 0xB8, 10)
    a.andi(12, 12, 1)
    a.beq(12, 0, "host1_wait")
    a.li(13, _chip_req(src[0], src[1], CHIP_BODY_HOST1, XW, YW))
    a.sw(13, 0xC4, 10)
    a.label("host1_rx_wait")
    a.lw(12, 0xB0, 10)
    a.andi(12, 12, 1)
    a.beq(12, 0, "host1_rx_wait")
    a.lw(13, 0xB4, 10)
    a.sw(13, 0, 16)
    a.addi(16, 16, 4)
    if (l1_aw is not None) and (l1_kib is not None):
        # Big-L1 chip checks. D-scratch moves to 1<<(l1_aw+2); check its
        # first word and last word of the 8 KiB range at words 3848..3849.
        # Then write the last L1 word and check that the first word above
        # the L1 size reads 0, stored at words 3850..3851.
        ds_base = 1 << (l1_aw + 2)
        l1_words = l1_kib * 256
        a.li(18, ds_base)
        a.li(19, 0x5A5A_5A5A)
        a.sw(19, 0, 18)
        a.lw(20, 0, 18)
        a.li(21, 3848 * 4)
        a.sw(20, 0, 21)
        a.li(18, ds_base + 0x1FFC)
        a.li(19, 0xA5A5_5A5A)
        a.sw(19, 0, 18)
        a.lw(20, 0, 18)
        a.sw(20, 4, 21)
        a.li(18, (l1_words - 1) * 4)
        a.li(19, 0xC0FF_EE01)
        a.sw(19, 0, 18)
        a.lw(20, 0, 18)
        a.li(21, 3850 * 4)
        a.sw(20, 0, 21)
        a.li(18, l1_words * 4)
        a.lw(20, 0, 18)
        a.sw(20, 4, 21)
    a.li(15, 8)
    a.sw(15, 0xD8, 10)
    a.label("end")
    a.j("end")
    return a


def fw_chip_sink(src=(2, 1), sink=(1, 1), XW=4, YW=4):
    """Chip test sink tile BRISC (NoC0).

    Receives 4 flits into L1 words 3840..3843 and sends them back to the
    source tile.
    """
    a = Asm()
    a.li(10, MMIO)
    a.li(16, 3840 * 4)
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
    a.li(11, _chip_dst(src[0], src[1], XW, YW))
    a.sw(11, 0xBC, 10)
    a.li(16, 3840 * 4)
    a.li(17, 4)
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


def fw_chip_src_n1(src=(2, 1), sink=(1, 1), XW=4, YW=4):
    """Chip test source tile NCRISC (NoC1).

    Sends 4 words from L1 words 4..7 to the sink tile, then receives the
    4-word echo into L1 words 3844..3847.
    """
    a = Asm()
    a.li(10, MMIO)
    a.li(11, _chip_dst(sink[0], sink[1], XW, YW))
    a.sw(11, 0xEC, 10)
    a.li(16, 4 * 4)
    a.li(17, 4)
    a.label("send")
    a.label("tx_wait")
    a.lw(12, 0xE8, 10)
    a.andi(12, 12, 1)
    a.beq(12, 0, "tx_wait")
    a.lw(13, 0, 16)
    a.addi(17, 17, -1)
    a.beq(17, 0, "send_tail")
    a.sw(13, 0xF0, 10)
    a.addi(16, 16, 4)
    a.j("send")
    a.label("send_tail")
    a.sw(13, 0xF4, 10)
    a.li(16, 3844 * 4)
    a.li(17, 4)
    a.label("rx")
    a.label("rx_wait")
    a.lw(12, 0xE0, 10)
    a.andi(12, 12, 1)
    a.beq(12, 0, "rx_wait")
    a.lw(13, 0xE4, 10)
    a.sw(13, 0, 16)
    a.addi(16, 16, 4)
    a.addi(17, 17, -1)
    a.bne(17, 0, "rx")
    a.li(15, 16)
    a.sw(15, 0xD8, 10)
    a.label("end")
    a.j("end")
    return a


def fw_chip_sink_n1(src=(2, 1), sink=(1, 1), XW=4, YW=4):
    """Chip test sink tile NCRISC (NoC1).

    Receives 4 flits into L1 words 3844..3847 and sends them back to the
    source tile.
    """
    a = Asm()
    a.li(10, MMIO)
    a.li(16, 3844 * 4)
    a.li(17, 4)
    a.label("rx")
    a.label("rx_wait")
    a.lw(12, 0xE0, 10)
    a.andi(12, 12, 1)
    a.beq(12, 0, "rx_wait")
    a.lw(13, 0xE4, 10)
    a.sw(13, 0, 16)
    a.addi(16, 16, 4)
    a.addi(17, 17, -1)
    a.bne(17, 0, "rx")
    a.li(11, _chip_dst(src[0], src[1], XW, YW))
    a.sw(11, 0xEC, 10)
    a.li(16, 3844 * 4)
    a.li(17, 4)
    a.label("send")
    a.label("tx_wait")
    a.lw(12, 0xE8, 10)
    a.andi(12, 12, 1)
    a.beq(12, 0, "tx_wait")
    a.lw(13, 0, 16)
    a.addi(17, 17, -1)
    a.beq(17, 0, "send_tail")
    a.sw(13, 0xF0, 10)
    a.addi(16, 16, 4)
    a.j("send")
    a.label("send_tail")
    a.sw(13, 0xF4, 10)
    a.li(15, 16)
    a.sw(15, 0xD8, 10)
    a.label("end")
    a.j("end")
    return a


def fw_chip_host_rx():
    """Chip test receiver tile BRISC (NoC0).

    Receives 2 flits from a host into L1 words 3840..3841 and sets
    STAGE bit 0.
    """
    a = Asm()
    a.li(10, MMIO)
    a.li(16, 3840 * 4)
    a.li(17, 2)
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
    a.li(15, 1)
    a.sw(15, 0xD8, 10)
    a.label("end")
    a.j("end")
    return a


def fw_chip_boot():
    """Boot and reset test firmware for every tile BRISC (NoC0).

    Testbench preloads L1 word 0 with the local tile ID. The core copies the
    ID to MMIO SCRATCH, writes boot signature 0xB007A000 | ID to L1 word
    3900, and sets STAGE bit 0. A second reset must clear STAGE and SCRATCH,
    and the core must run again and rewrite the L1 signature.
    """
    a = Asm()
    a.li(10, MMIO)
    a.li(16, 0)
    a.lw(11, 0, 16)            # own tile ID
    a.sw(11, 0, 10)            # SCRATCH = own tile ID
    a.li(12, 0xB007_A000)
    a.or_(12, 12, 11)
    a.li(16, 3900 * 4)
    a.sw(12, 0, 16)            # boot signature in L1 word 3900
    a.li(13, 1)
    a.sw(13, 0xD8, 10)         # STAGE bit 0
    a.label("end")
    a.j("end")
    return a


def fw_chip_traffic():
    """Many-to-many chip traffic firmware for every tile BRISC (NoC0).

    Testbench preloads L1 word 0 with the local tile ID, word 1 with the
    number of peers, and words 2..N+1 with the destination codes of all
    other tiles. The core sends a 2-flit packet to every peer, and stores
    received flits in arrival order at L1 words 3840..3909. It drains the
    receive FIFO while waiting for transmit space, then sets STAGE bit 0
    after it receives all expected flits.
    """
    rx_word = 3840
    a = Asm()
    a.li(10, MMIO)
    a.li(16, 0)
    a.lw(11, 0, 16)            # own tile ID
    a.lw(12, 4, 16)            # number of peers
    a.li(14, 8)                # peer destination list at L1 words 2..
    a.li(20, rx_word * 4)      # receive buffer byte pointer
    a.li(21, 0)                # received flit count
    a.slli(22, 12, 1)          # expected flits = 2 * peer count
    a.slli(15, 11, 8)
    a.li(23, 0xA500_0000)      # payload marker and sender ID
    a.or_(15, 15, 23)
    a.li(13, 0)                # peer index
    a.label("send_loop")
    a.beq(13, 12, "drain_loop")
    a.lw(23, 0, 14)
    a.sw(23, 0xBC, 10)         # arm head flit to this peer
    # Wait for transmit space for flit 0; drain receive FIFO while waiting.
    a.label("tx0_wait")
    a.lw(24, 0xB0, 10)
    a.andi(24, 24, 1)
    a.beq(24, 0, "tx0_norx")
    a.lw(25, 0xB4, 10)
    a.sw(25, 0, 20)
    a.addi(20, 20, 4)
    a.addi(21, 21, 1)
    a.label("tx0_norx")
    a.lw(24, 0xB8, 10)
    a.andi(24, 24, 1)
    a.beq(24, 0, "tx0_wait")
    a.sw(15, 0xC0, 10)         # flit 0
    # Wait for transmit space for flit 1; drain receive FIFO while waiting.
    a.label("tx1_wait")
    a.lw(24, 0xB0, 10)
    a.andi(24, 24, 1)
    a.beq(24, 0, "tx1_norx")
    a.lw(25, 0xB4, 10)
    a.sw(25, 0, 20)
    a.addi(20, 20, 4)
    a.addi(21, 21, 1)
    a.label("tx1_norx")
    a.lw(24, 0xB8, 10)
    a.andi(24, 24, 1)
    a.beq(24, 0, "tx1_wait")
    a.ori(25, 15, 1)
    a.sw(25, 0xC4, 10)         # flit 1 (tail)
    a.addi(13, 13, 1)
    a.addi(14, 14, 4)
    a.j("send_loop")
    # Drain remaining receive flits.
    a.label("drain_loop")
    a.beq(21, 22, "done")
    a.lw(24, 0xB0, 10)
    a.andi(24, 24, 1)
    a.beq(24, 0, "drain_loop")
    a.lw(25, 0xB4, 10)
    a.sw(25, 0, 20)
    a.addi(20, 20, 4)
    a.addi(21, 21, 1)
    a.j("drain_loop")
    a.label("done")
    a.li(26, 1)
    a.sw(26, 0xD8, 10)         # STAGE bit 0: all packets sent and received
    a.label("end")
    a.j("end")
    return a


def fw_chip_idle():
    a = Asm()
    a.label("end")
    a.j("end")
    return a


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tile", type=int, default=8)
    ap.add_argument("--out", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "firmware"))
    ap.add_argument("--suffix", default="")
    ap.add_argument("--chip", action="store_true", help="also generate chip test firmware (chip_src, chip_sink, chip_idle)")
    ap.add_argument("--l1-aw", type=int, default=None, help="L1 word address width override (default 12, or 14 for TILE>=64)")
    ap.add_argument("--l1-kib", type=int, default=None, help="L1 size in KiB for BRISC boundary checks (for example 1536 with --l1-aw 19)")
    ap.add_argument("--chip-l1big", action="store_true", help="also generate 2x2-grid chip firmware for the 1536 KiB L1 tiles (suffix _l1big)")
    args = ap.parse_args()
    out = os.path.normpath(args.out)
    os.makedirs(out, exist_ok=True)
    progs = {
        "brisc": fw_brisc(args.tile, args.l1_aw, args.l1_kib),
        "ncrisc": fw_ncrisc(args.tile),
        "trisc0": fw_trisc0(args.tile),
        "trisc1": fw_trisc1(args.tile),
        "trisc2": fw_trisc2(args.tile),
    }
    for name, asm in progs.items():
        n = asm.write_hex(os.path.join(out, f"{name}{args.suffix}.hex"))
        print(f"{name}{args.suffix}: {n} instructions")
    if args.chip:
        chip_progs = {
            "chip_src": fw_chip_src(),
            "chip_sink": fw_chip_sink(),
            "chip_src_n1": fw_chip_src_n1(),
            "chip_sink_n1": fw_chip_sink_n1(),
            "chip_host_rx": fw_chip_host_rx(),
            "chip_idle": fw_chip_idle(),
            # 8x8 cell grid (6x6 tiles): source (6,6), sink (1,1),
            # DRAM (0,6), ETH (6,0), hosts (7,1) and (7,2)
            "chip8_src": fw_chip_src(src=(6, 6), sink=(1, 1), dram=(0, 6),
                                     eth=(6, 0), host0=(7, 1), host1=(7, 2)),
            "chip8_sink": fw_chip_sink(src=(6, 6), sink=(1, 1)),
            "chip8_src_n1": fw_chip_src_n1(src=(6, 6), sink=(1, 1)),
            "chip8_sink_n1": fw_chip_sink_n1(src=(6, 6), sink=(1, 1)),
            "chip8_host_rx": fw_chip_host_rx(),
            "chip8_traffic": fw_chip_traffic(),
            "chip8_boot": fw_chip_boot(),
            "chip8_idle": fw_chip_idle(),
            # 10x10 cell grid (8x8 tiles): source (8,8), sink (1,1),
            # DRAM (0,8), ETH (8,0), hosts (9,1) and (9,2)
            "chip10_src": fw_chip_src(src=(8, 8), sink=(1, 1), dram=(0, 8),
                                      eth=(8, 0), host0=(9, 1), host1=(9, 2)),
            "chip10_sink": fw_chip_sink(src=(8, 8), sink=(1, 1)),
            "chip10_src_n1": fw_chip_src_n1(src=(8, 8), sink=(1, 1)),
            "chip10_sink_n1": fw_chip_sink_n1(src=(8, 8), sink=(1, 1)),
            "chip10_host_rx": fw_chip_host_rx(),
            "chip10_idle": fw_chip_idle(),
            # 14x14 cell grid (12x12 tiles): source (12,12), sink (1,1),
            # DRAM (0,12), ETH (12,0), hosts (13,1) and (13,2)
            "chip14_src": fw_chip_src(src=(12, 12), sink=(1, 1), dram=(0, 12),
                                      eth=(12, 0), host0=(13, 1), host1=(13, 2)),
            "chip14_sink": fw_chip_sink(src=(12, 12), sink=(1, 1)),
            "chip14_src_n1": fw_chip_src_n1(src=(12, 12), sink=(1, 1)),
            "chip14_sink_n1": fw_chip_sink_n1(src=(12, 12), sink=(1, 1)),
            "chip14_host_rx": fw_chip_host_rx(),
            "chip14_idle": fw_chip_idle(),
            # 16x16 cell grid (14x14 tiles, max with 4-bit coordinates):
            # source (14,14), sink (1,1), DRAM (0,14), ETH (14,0),
            # hosts (15,1) and (15,2)
            "chip16_src": fw_chip_src(src=(14, 14), sink=(1, 1), dram=(0, 14),
                                      eth=(14, 0), host0=(15, 1), host1=(15, 2)),
            "chip16_sink": fw_chip_sink(src=(14, 14), sink=(1, 1)),
            "chip16_src_n1": fw_chip_src_n1(src=(14, 14), sink=(1, 1)),
            "chip16_sink_n1": fw_chip_sink_n1(src=(14, 14), sink=(1, 1)),
            "chip16_host_rx": fw_chip_host_rx(),
            "chip16_idle": fw_chip_idle(),
            # 17x12 cell grid (14x10 tiles, full Blackhole die tile count,
            # 5-bit X coordinates): source (14,10), sink (1,1),
            # DRAM (0,10), ETH (14,0), hosts (15,1) and (15,2)
            "chipbh_src": fw_chip_src(src=(14, 10), sink=(1, 1), dram=(0, 10),
                                      eth=(14, 0), host0=(15, 1), host1=(15, 2),
                                      XW=5, YW=4),
            "chipbh_sink": fw_chip_sink(src=(14, 10), sink=(1, 1), XW=5, YW=4),
            "chipbh_src_n1": fw_chip_src_n1(src=(14, 10), sink=(1, 1), XW=5, YW=4),
            "chipbh_sink_n1": fw_chip_sink_n1(src=(14, 10), sink=(1, 1), XW=5, YW=4),
            "chipbh_host_rx": fw_chip_host_rx(),
            "chipbh_idle": fw_chip_idle(),
        }
        for name, asm in chip_progs.items():
            n = asm.write_hex(os.path.join(out, f"{name}.hex"))
            print(f"{name}: {n} instructions")
    if args.chip_l1big:
        # 2x2-grid chip test with 1536 KiB L1 tiles (L1_AW=19). Same map as
        # the default chip test, plus L1 boundary and D-scratch checks.
        chip_big_progs = {
            "chip_src": fw_chip_src(l1_aw=19, l1_kib=1536),
            "chip_sink": fw_chip_sink(),
            "chip_src_n1": fw_chip_src_n1(),
            "chip_sink_n1": fw_chip_sink_n1(),
            "chip_host_rx": fw_chip_host_rx(),
            "chip_idle": fw_chip_idle(),
        }
        for name, asm in chip_big_progs.items():
            n = asm.write_hex(os.path.join(out, f"{name}_l1big.hex"))
            print(f"{name}_l1big: {n} instructions")


if __name__ == "__main__":
    main()
