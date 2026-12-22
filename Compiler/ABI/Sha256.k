/// --- The Kairo Project -------------------------------- ABI/Sha256.k --- ///
///
/// SHA-256 (FIPS 180-4) over the bytes of one or more strings.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval ROUND: [u32; 64] = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
]

/// The 32 bytes of a hash, big-endian words as FIPS 180-4 writes them.
pub struct Digest {
    pub var bytes: [u8; 32] ///< the digest
}

/// A hash being fed: any number of `update`s, then one `finish`.
pub class Sha256 {
    priv var state: [u32; 8]
    priv var block: [u8; 64]
    priv var fill:  usize
    priv var bytes: u64

    /// A hash of nothing yet.
    pub fn Sha256(self) {
        self.state = [
            0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab,
            0x5be0cd19,
        ]

        self.fill  = 0
        self.bytes = 0
    }

    /// Feeds the bytes of `data`, split anywhere.
    pub fn update(self, const data: string) {
        for var i: usize = 0; i < data.size(); ++i {
            self._push(data.data()[i])
        }

        self.bytes += data.size() as u64
    }

    /// Pads and returns the digest. The object is spent afterwards.
    pub fn finish(self) -> Digest {
        var bits: u64 = self.bytes * 8
        self._push(0x80)
        while self.fill != 56 {
            self._push(0)
        }

        for var shift: u64 = 64; shift != 0; shift -= 8 {
            self._push((bits >> (shift - 8)) as u8)
        }

        var out: Digest
        for var i: usize = 0; i < 32; ++i {
            out.bytes[i] = (self.state[i / 4] >> (24 - 8 * (i % 4) as u32)) as u8
        }

        return out
    }

    priv fn _push(self, b: u8) {
        self.block[self.fill] = b
        self.fill += 1
        if self.fill == 64 {
            self._compress()
            self.fill = 0
        }
    }

    priv fn _compress(self) {
        var w: [u32; 64] // zeroed, the shifts below start from 0
        for var i: usize = 0; i < 16; ++i {
            for var j: usize = 0; j < 4; ++j {
                w[i] = w[i] << 8 | self.block[4 * i + j]
            }
        }

        for var i: usize = 16; i < 64; ++i {
            var s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
            var s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
            w[i] = w[i - 16] + s0 + w[i - 7] + s1
        }

        var a = self.state[0]
        var b = self.state[1]
        var c = self.state[2]
        var d = self.state[3]
        var e = self.state[4]
        var f = self.state[5]
        var g = self.state[6]
        var h = self.state[7]
        for var i: usize = 0; i < 64; ++i {
            var big1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
            var t1   = h + big1 + ((e & f) ^ (~e & g)) + ROUND[i] + w[i]
            var big0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
            var t2   = big0 + ((a & b) ^ (a & c) ^ (b & c))
            h = g
            g = f
            f = e
            e = d + t1
            d = c
            c = b
            b = a
            a = t1 + t2
        }

        self.state[0] += a
        self.state[1] += b
        self.state[2] += c
        self.state[3] += d
        self.state[4] += e
        self.state[5] += f
        self.state[6] += g
        self.state[7] += h
    }
}

priv fn rotr(x: u32, n: u32) -> u32 {
    return (x >> n) | (x << (32 - n))
}
