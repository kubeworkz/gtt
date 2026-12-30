#!/usr/bin/env python3
"""Generate test vectors for the FPU, SFPU and full-tile testbenches.

Outputs (under sim/vectors/):
  fpu_a.hex, fpu_b.hex, fpu_c.hex   - TILE=4 bf16 matmul (c is fp32)
  fpu32_a.hex, fpu32_b.hex, fpu32_c.hex - TILE=4 native fp32 matmul
  sfpu_in.hex, sfpu_exp_<op>.hex    - 16 fp32 inputs and expected outputs
  tile_a.hex, tile_b.hex, tile_c.hex - TILE x TILE bf16 matmul, GELU, bf16 out
  tile32_*.hex, tile64_*.hex - same for TILE=32 and the scaled TILE=64 tile
"""
import os
import struct
import numpy as np

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "sim", "vectors")
os.makedirs(OUT, exist_ok=True)


def f32_to_u32(x):
    return struct.unpack("<I", struct.pack("<f", np.float32(x)))[0]


def u32_to_f32(u):
    return struct.unpack("<f", struct.pack("<I", u & 0xFFFFFFFF))[0]


def f32_to_bf16(x):
    """Round-to-nearest-even fp32 -> bf16 (as integer bits)."""
    u = f32_to_u32(x)
    s = u & 0x80000000
    e = (u >> 23) & 0xFF
    if e == 0xFF:
        m = (u >> 16) & 0x7F
        return (s >> 16) | 0xFF00 | (0x40 if (u & 0xFFFFF) else 0)
    if e == 0:
        return (s >> 16)
    m = u & 0x7FFFFF
    rb = (m >> 15) & 1
    sticky = 1 if (m & 0x7FFF) else 0
    lsb = (m >> 16) & 1
    em = (e << 7) | (m >> 16)
    if rb and (sticky or lsb):
        em += 1
    return (s >> 16) | (em & 0x7FFF)


def bf16_to_f32(b):
    return u32_to_f32((b & 0xFFFF) << 16)


def rand_bf16(rng, lo=-3.0, hi=3.0):
    v = rng.uniform(lo, hi)
    return f32_to_bf16(v)


def matmul_seq(a, b, n):
    """fp32 sequential accumulation in k order, matching the RTL."""
    c = np.zeros((n, n), dtype=np.float32)
    for i in range(n):
        for j in range(n):
            acc = np.float32(0.0)
            for k in range(n):
                p = np.float32(bf16_to_f32(a[i * n + k])) * np.float32(bf16_to_f32(b[k * n + j]))
                acc = np.float32(acc + np.float32(p))
            c[i, j] = acc
    return c


def matmul_seq_fp32(a, b, n):
    """fp32 sequential accumulation in k order, matching the RTL fp32 path."""
    c = np.zeros((n, n), dtype=np.float32)
    for i in range(n):
        for j in range(n):
            acc = np.float32(0.0)
            for k in range(n):
                p = np.float32(a[i * n + k]) * np.float32(b[k * n + j])
                acc = np.float32(acc + np.float32(p))
            c[i, j] = acc
    return c


def gelu(x):
    # exact GELU via erf
    import math
    return 0.5 * x * (1.0 + math.erf(x / math.sqrt(2.0)))


def write_hex(name, words, width=8):
    with open(os.path.join(OUT, name), "w") as f:
        for w in words:
            f.write(f"{w & ((1 << (4 * width)) - 1):0{width}x}\n")


def main():
    rng = np.random.default_rng(12345)

    # ---- FPU unit test: TILE=4 ----
    n = 4
    a = [rand_bf16(rng) for _ in range(n * n)]
    b = [rand_bf16(rng) for _ in range(n * n)]
    c = matmul_seq(a, b, n)
    write_hex("fpu_a.hex", a, 4)
    write_hex("fpu_b.hex", b, 4)
    write_hex("fpu_c.hex", [f32_to_u32(v) for v in c.ravel()], 8)

    # ---- Native fp32 FPU test: TILE=4 ----
    a32 = np.array([np.float32(rng.uniform(-2.0, 2.0)) for _ in range(n * n)],
                   dtype=np.float32)
    b32 = np.array([np.float32(rng.uniform(-2.0, 2.0)) for _ in range(n * n)],
                   dtype=np.float32)
    c32 = matmul_seq_fp32(a32, b32, n)
    write_hex("fpu32_a.hex", [f32_to_u32(v) for v in a32], 8)
    write_hex("fpu32_b.hex", [f32_to_u32(v) for v in b32], 8)
    write_hex("fpu32_c.hex", [f32_to_u32(v) for v in c32.ravel()], 8)

    # ---- SFPU unit test ----
    xs = [0.0, 0.5, -0.5, 1.0, -1.0, 2.0, -2.0, 3.0, -3.0, 5.0, -5.0,
          0.25, 0.75, 1.5, 2.5, -4.0]
    xf = np.array(xs, dtype=np.float32)
    inp = [f32_to_u32(v) for v in xf]
    ops = {}
    ops[0] = [f32_to_u32(max(v, 0.0)) for v in xf]
    ops[1] = [f32_to_u32(np.exp(v)) if v < 11 else 0x7F800000 for v in xf]
    ops[2] = [f32_to_u32(np.sqrt(v)) if v >= 0 else 0x7FC00000 for v in xf]
    ops[3] = [f32_to_u32(np.sin(v)) for v in xf]
    ops[4] = [f32_to_u32(gelu(float(v))) for v in xf]
    ops[5] = [f32_to_u32(-v) for v in xf]
    ops[6] = [f32_to_u32(abs(v)) for v in xf]
    write_hex("sfpu_in.hex", inp, 8)
    for op, vals in ops.items():
        write_hex(f"sfpu_exp_{op}.hex", vals, 8)

    # ---- Full tile test: TILE=8 ----
    n = 8
    a = [rand_bf16(rng, -1.5, 1.5) for _ in range(n * n)]
    b = [rand_bf16(rng, -1.5, 1.5) for _ in range(n * n)]
    c = matmul_seq(a, b, n)
    g = np.array([np.float32(gelu(float(v))) for v in c.ravel()], dtype=np.float32)
    cg = [f32_to_bf16(v) for v in g]
    write_hex("tile_a.hex", a, 4)
    write_hex("tile_b.hex", b, 4)
    write_hex("tile_c.hex", cg, 4)

    # ---- Full-size tile test: TILE=32 ----
    n = 32
    a = [rand_bf16(rng, -1.0, 1.0) for _ in range(n * n)]
    b = [rand_bf16(rng, -1.0, 1.0) for _ in range(n * n)]
    c = matmul_seq(a, b, n)
    g = np.array([np.float32(gelu(float(v))) for v in c.ravel()], dtype=np.float32)
    cg = [f32_to_bf16(v) for v in g]
    write_hex("tile32_a.hex", a, 4)
    write_hex("tile32_b.hex", b, 4)
    write_hex("tile32_c.hex", cg, 4)

    # ---- Scaled-up tile test: TILE=64 ----
    n = 64
    a = [rand_bf16(rng, -1.0, 1.0) for _ in range(n * n)]
    b = [rand_bf16(rng, -1.0, 1.0) for _ in range(n * n)]
    c = matmul_seq(a, b, n)
    g = np.array([np.float32(gelu(float(v))) for v in c.ravel()], dtype=np.float32)
    cg = [f32_to_bf16(v) for v in g]
    write_hex("tile64_a.hex", a, 4)
    write_hex("tile64_b.hex", b, 4)
    write_hex("tile64_c.hex", cg, 4)
    print(f"wrote vectors to {os.path.normpath(OUT)}")


if __name__ == "__main__":
    main()
