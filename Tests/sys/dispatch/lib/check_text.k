/// sys::text's kernels against their scalar forms, for the kernel tests: every
/// length to 300 at every start offset within 64 bytes, random and edge-case
/// contents, and for UTF-8 every pair of bytes and every three- and four-byte
/// lead with its second byte, at each place a vector block can cut them.
/// UTF-8 validity is also checked against the builtin string's own
/// validation, a second oracle.

import std::io
import module::os_str::*
import module::text

priv static seed: u64 = 0x9E3779B97F4A7C15

priv fn next() -> u64 {
    seed = seed * 6364136223846793005 + 1442695040888963407
    return seed >> 33
}

priv static bad: u32 = 0

priv fn fail(what: string, n: usize, at: usize) {
    if bad < 10 {
        io::println(f"FAIL {what} len {n} offset {at}")
    }

    bad += 1
}

// random bytes: mostly ASCII letters, with zeros, high bytes or both mixed in by `kind`
priv fn fill(buf: [u8;], kind: u64) {
    for var i: usize = 0; i < buf.size(); ++i {
        const r = next()
        var   c = (0x20 + r % 0x5F) as u8
        if kind == 1 && r % 61 == 0 {
            c = 0
        } else if kind == 2 && r % 47 == 0 {
            c = (0x80 + (r >> 8) % 0x80) as u8
        } else if kind == 3 {
            c = (r >> 8) as u8
        }

        buf[i] = c
    }
}

priv fn utf8_agree(b: [const u8;], at: usize) {
    const want = text::utf8_valid_scalar(b)
    if text::utf8_valid(b) != want {
        fail("utf8_valid", b.size(), at)
    }

    if (string::from_utf8(b) != null) != want {
        fail("utf8_valid_scalar against string::from_utf8", b.size(), at)
    }
}

// appends the UTF-8 form of `c` (a scalar value) at `at`; returns the new end
priv fn put(buf: [u8;], at: usize, c: u32) -> usize {
    if c < 0x80 {
        buf[at] = c as u8
        return at + 1
    }

    if c < 0x800 {
        buf[at]     = (0xC0 | (c >> 6)) as u8
        buf[at + 1] = (0x80 | (c & 0x3F)) as u8
        return at + 2
    }

    if c < 0x10000 {
        buf[at]     = (0xE0 | (c >> 12)) as u8
        buf[at + 1] = (0x80 | ((c >> 6) & 0x3F)) as u8
        buf[at + 2] = (0x80 | (c & 0x3F)) as u8
        return at + 3
    }

    buf[at]     = (0xF0 | (c >> 18)) as u8
    buf[at + 1] = (0x80 | ((c >> 12) & 0x3F)) as u8
    buf[at + 2] = (0x80 | ((c >> 6) & 0x3F)) as u8
    buf[at + 3] = (0x80 | (c & 0x3F)) as u8
    return at + 4
}

// WTF-8 of `s` up to its first zero unit, unit by unit: the reference for from_wide
priv fn wide_ref(s: [const u16;]) -> [u8] {
    var out: [u8]
    var i: usize = 0
    while i < s.size() {
        var c = s[i] as u32
        if c == 0 {
            break
        }

        ++i
        if c >= 0xD800 && c < 0xDC00 && i < s.size() && s[i] >= 0xDC00 && s[i] < 0xE000 {
            c = 0x10000 + ((c - 0xD800) << 10) + (s[i] as u32 - 0xDC00)
            ++i
        }

        var   tmp: [u8; 4]
        var   v:   [u8;] = tmp[0..4]
        const end        = put(v, 0, c)
        for var k: usize = 0; k < end; ++k {
            out.push(tmp[k])
        }
    }

    return out
}

// from_wide and WPath (its WTF-8 to UTF-16 half, which every target runs) against unit-by-unit references
priv fn wide_agree(s: [const u16;], at: usize) {
    const want = wide_ref(s)
    const got  = OsString::from_wide(s)
    const b    = got.as_os_str().bytes()
    var   same = b.size() == want.size()
    for var i: usize = 0; same && i < b.size(); ++i {
        same = b[i] == want[i]
    }

    if !same {
        fail("from_wide", s.size(), at)
        return
    }

    const w = WPath(got.as_os_str(), true)
    if w.invalid() {
        fail("WPath invalid", s.size(), at)
        return
    }

    var n: usize = 0
    while n < s.size() && s[n] != 0 {
        ++n
    }

    // a lone surrogate's three bytes come back as that unit
    var ok = w.size() == n
    unsafe {
        const unsafe *u = w.c_ptr() as unsafe *const u16
        for var i: usize = 0; ok && i < n; ++i {
            ok = u[i] == s[i]
        }
    }

    if !ok {
        fail("WPath units", s.size(), at)
    }
}

/// Runs every check; prints the first failures and returns how many there were.
pub fn run() -> u32 {
    var units: [u16; 300]
    for var n: usize = 0; n <= 300; ++n {
        for var kind: u64 = 0; kind < 5; ++kind {
            for var i: usize = 0; i < n; ++i {
                const r = next()
                var   u = (0x20 + r % 0x5F) as u16
                if kind == 1 && r % 9 == 0 {
                    u = (0x80 + (r >> 8) % 0x780) as u16
                } else if kind == 2 {
                    u = (0x800 + (r >> 8) % 0xF000) as u16
                } else if kind == 3 && r % 5 == 0 {
                    u = (0xD800 + (r >> 8) % 0x800) as u16
                } else if kind == 4 && r % 97 == 0 {
                    u = 0
                }

                units[i] = u
            }

            wide_agree(units[0..n], kind as usize)
        }
    }

    var store: [u8; 512]
    var wide:  [u16; 512]
    var out:   [u16; 512]
    var out2:  [u16; 512]
    var nar:   [u8; 512]
    var nar2:  [u8; 512]
    for var n: usize = 0; n <= 300; ++n {
        for var at: usize = 0; at < 64; ++at {
            var buf: [u8;] = store[at..(at + n)]
            for var kind: u64 = 0; kind < 4; ++kind {
                fill(buf, kind)
                // find_byte: a needle that is there, one that may be, and zero
                const needle = if (n != 0) => (buf[(next() as usize) % n]) else => 7
                if text::find_byte(buf, needle) != text::find_byte_scalar(buf, needle) {
                    fail("find_byte", n, at)
                }

                const other = next() as u8
                if text::find_byte(buf, other) != text::find_byte_scalar(buf, other) {
                    fail("find_byte", n, at)
                }

                if text::find_byte(buf, 0) != text::find_byte_scalar(buf, 0) {
                    fail("find_byte zero", n, at)
                }

                // widen_ascii, into room for all of it and into less
                const room = if (kind == 0 && n > 3) => (n - 3) else => n
                var   d1: [u16;] = out[0..room]
                var   d2: [u16;] = out2[0..room]
                const k1         = text::widen_ascii(buf, d1)
                const k2         = text::widen_ascii_scalar(buf, d2)
                if k1 != k2 {
                    fail("widen_ascii count", n, at)
                } else {
                    for var i: usize = 0; i < k1; ++i {
                        if out[i] != out2[i] {
                            fail("widen_ascii units", n, at)
                            break
                        }
                    }
                }

                // narrow_ascii, from units of the same bytes and some above 0xFF
                for var i: usize = 0; i < n; ++i {
                    wide[i] = buf[i]
                    if kind == 3 && next() % 50 == 0 {
                        wide[i] = 0x100 + (next() % 0xFF00) as u16
                    }
                }

                var   s1: [u8;] = nar[0..room]
                var   s2: [u8;] = nar2[0..room]
                const w         = wide[0..n]
                const j1        = text::narrow_ascii(w, s1)
                const j2        = text::narrow_ascii_scalar(w, s2)
                if j1 != j2 {
                    fail("narrow_ascii count", n, at)
                } else {
                    for var i: usize = 0; i < j1; ++i {
                        if nar[i] != nar2[i] {
                            fail("narrow_ascii bytes", n, at)
                            break
                        }
                    }
                }

                utf8_agree(buf, at)
            }

            // valid UTF-8 of every length, then each byte of it broken in turn
            var end: usize = 0
            while end < n {
                var c = (next() % 0x110000) as u32
                if c >= 0xD800 && c < 0xE000 {
                    c = 0x41
                }

                if n - end < 4 {
                    c = 0x61
                }

                end = put(buf, end, c)
            }

            const v = buf[0..end]
            utf8_agree(v, at)
            if end != 0 && at < 8 {
                for var i: usize = 0; i < end; ++i {
                    const keep = buf[i]
                    buf[i] = (next() >> 3) as u8
                    utf8_agree(v, at)
                    buf[i] = keep
                }
            }
        }
    }

    // every byte pair, and every lead with every second byte and a continuation
    // or two, placed across a block boundary of every width: at 64 in a long
    // line, and at 16 in one too short for a 32-byte vector
    var line: [u8; 160]
    for var a: u32 = 0; a < 256; ++a {
        for var b: u32 = 0; b < 256; ++b {
            for var k: usize = 0; k < 6; ++k {
                const pos = if (k < 3) => (61 + k) else => (10 + k)
                const len = if (k < 3) => (160 as usize) else => 24
                for var i: usize = 0; i < 160; ++i {
                    line[i] = 0x41
                }

                line[pos]     = a as u8
                line[pos + 1] = b as u8
                line[pos + 2] = 0x80 | ((a + b) & 0x3F) as u8
                line[pos + 3] = 0x80 | (b & 0x3F) as u8
                utf8_agree(line[0..len], pos)
                utf8_agree(line[0..(pos + 2)], pos)
                utf8_agree(line[0..(pos + 3)], pos)
                line[pos + 3] = 0x41
                utf8_agree(line[0..len], pos)
            }
        }
    }

    return bad
}
