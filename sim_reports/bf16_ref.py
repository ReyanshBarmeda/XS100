#!/usr/bin/env python3
"""Bit-accurate reference for the XS100 BF16 dot2 -> FP32 accumulate lane, plus test-vector generator.

lane result = RNE( RNE(a_lo*b_lo + a_hi*b_hi) + acc )  with FTZ and canonical NaN 0x7FC00000.
Independent implementation (float64 arithmetic + struct rounding), not a port of the RTL algorithm.
Usage: bf16_ref.py            -> writes sim_reports/bf16_vectors.hex
"""
import math, os, random, struct

NAN32 = 0x7FC00000
MIN_NORM = 2.0 ** -126

def bf16_val(x):
    if ((x >> 7) & 0xFF) == 0:                     # exp==0 (zero or subnormal) -> signed zero
        return -0.0 if (x >> 15) else 0.0
    return struct.unpack('>f', struct.pack('>I', x << 16))[0]

def f32_val(x):
    if ((x >> 23) & 0xFF) == 0:
        return -0.0 if (x >> 31) else 0.0
    return struct.unpack('>f', struct.pack('>I', x))[0]

def f32_bits(v):
    if math.isnan(v):
        return NAN32
    if v != 0.0 and abs(v) < MIN_NORM:             # FTZ
        v = math.copysign(0.0, v)
    try:
        return struct.unpack('>I', struct.pack('>f', v))[0]
    except OverflowError:
        return 0xFF800000 if v < 0 else 0x7F800000

def mul(a, b):
    p = bf16_val(a) * bf16_val(b) if not (math.isinf(bf16_val(a)) and bf16_val(b) == 0 or
                                          math.isinf(bf16_val(b)) and bf16_val(a) == 0) else math.nan
    return p

def lane(a32, b32, acc):
    p0 = f32_val(f32_bits(mul(a32 & 0xFFFF, b32 & 0xFFFF)))
    p1 = f32_val(f32_bits(mul(a32 >> 16, b32 >> 16)))
    s = f32_val(f32_bits(p0 + p1)) if not (math.isinf(p0) and math.isinf(p1) and p0 != p1) else math.nan
    if math.isnan(s) or math.isnan(p0) or math.isnan(p1):
        return NAN32
    acc_v = f32_val(acc) if ((acc >> 23) & 0xFF) != 0xFF else struct.unpack('>f', struct.pack('>I', acc))[0]
    if math.isnan(acc_v):
        return NAN32
    if math.isinf(s) and math.isinf(acc_v) and s != acc_v:
        return NAN32
    return f32_bits(s + acc_v)

def rand_bf16(rng, mode):
    sign = rng.getrandbits(1)
    if mode == 0:   exp = rng.randint(118, 136)
    elif mode == 1: exp = rng.randint(1, 254)
    elif mode == 2: exp = rng.choice([0, 255, 127, 1, 254])
    else:           exp = rng.randint(124, 130)
    mant = rng.getrandbits(7)
    if mode == 2 and exp in (0, 255) and rng.random() < 0.5:
        mant = 0
    return (sign << 15) | (exp << 7) | mant

def rand_f32(rng, mode):
    sign = rng.getrandbits(1)
    exp = rng.randint(100, 150) if mode != 1 else rng.randint(1, 254)
    if mode == 2: exp = rng.choice([0, 255, 1, 254, 127])
    mant = rng.getrandbits(23)
    if mode == 2 and rng.random() < 0.5: mant = 0
    return (sign << 31) | (exp << 23) | mant

def generate(n_ops=96, seed=0xB16B16):
    rng = random.Random(seed)
    words = []
    for op in range(n_ops):
        mode = op % 4
        for l in range(32):
            a = (rand_bf16(rng, mode) << 16) | rand_bf16(rng, mode)
            b = (rand_bf16(rng, mode) << 16) | rand_bf16(rng, mode)
            r = rng.random()
            if r < 0.25:       # force (near-)exact cancellation
                p = f32_bits(f32_val(f32_bits(mul(a & 0xFFFF, b & 0xFFFF))) + f32_val(f32_bits(mul(a >> 16, b >> 16))))
                acc = p ^ 0x80000000
            elif r < 0.30:
                acc = 0
            else:
                acc = rand_f32(rng, mode)
            words += [a, b, acc, lane(a, b, acc)]
    return words

KERNEL_ITERS = 64

def generate_kernel(seed=0xC0DE):
    """32-lane operands a,b (v1,v2) and expected v3 after KERNEL_ITERS chained vdot2 (acc starts at 0)."""
    rng = random.Random(seed)
    a = [(rand_bf16(rng, 3) << 16) | rand_bf16(rng, 3) for _ in range(32)]
    b = [(rand_bf16(rng, 3) << 16) | rand_bf16(rng, 3) for _ in range(32)]
    exp = []
    for l in range(32):
        acc = 0
        for _ in range(KERNEL_ITERS):
            acc = lane(a[l], b[l], acc)
        exp.append(acc)
    return a + b + exp

if __name__ == "__main__":
    kd = os.path.dirname(os.path.abspath(__file__))
    with open(os.path.join(kd, "bf16_kernel_vectors.hex"), "w") as f:
        f.write("\n".join("%08x" % x for x in generate_kernel()) + "\n")
    w = generate()
    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "bf16_vectors.hex")
    with open(out, "w") as f:
        f.write("\n".join("%08x" % x for x in w) + "\n")
    print("wrote", out, len(w) // 4, "lane vectors")
