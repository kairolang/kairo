/// --- The Kairo Project --------------------------------- ABI/Ident.k --- ///
///
/// The text of numbers, identifiers and operator names in a Kairo symbol.
/// Only the writing side, nothing here reads a symbol back.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval BASE62: string = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"

/// A base-62 number: 0 is "_", n is the digits of n - 1 and then "_".
pub fn base62(n: u64) -> string {
    var out: string
    if n != 0 {
        var digits: [u8; 11]         // 62^11 is past u64
        var count:  usize    = 0
        var v:      u64      = n - 1
        while true {
            digits[count] = BASE62.data()[(v % 62) as usize]
            v /= 62
            count += 1
            if v == 0 {
                break
            }
        }

        while count != 0 {
            count -= 1
            out.push(digits[count])
        }
    }

    out.push('_')
    return out
}

/// The disambiguator of an identifier: nothing for 0, else "s" and dis - 1.
pub fn disambiguator(dis: u64) -> string {
    var out: string
    if dis != 0 {
        out.push('s')
        out.push_string(base62(dis - 1))
    }

    return out
}

/// An identifier: disambiguator, "u" for punycode, byte length, "_" when
/// the bytes start with a digit or "_", then the bytes. The empty name is "0".
/// Null for a name no symbol can hold: a control character, U+007F, a C1
/// code point, or bytes that are not UTF-8.
pub fn identifier(const name: string, dis: u64 = 0) -> string? {
    var points: [u32]
    var plain         = true
    var i:      usize = 0
    while i < name.size() {
        var lead:  u32   = name.data()[i]
        var extra: usize = 0
        var least: u32   = 0
        var cp:    u32   = lead
        if lead >= 0x80 {
            if lead >= 0xC2 && lead <= 0xDF {
                extra = 1
                least = 0x80
                cp    = lead & 0x1F
            } else if lead >= 0xE0 && lead <= 0xEF {
                extra = 2
                least = 0x800
                cp    = lead & 0x0F
            } else if lead >= 0xF0 && lead <= 0xF4 {
                extra = 3
                least = 0x10000
                cp    = lead & 0x07
            } else {
                return null
            }
        }

        if name.size() - i <= extra {
            return null
        }

        for var k: usize = 1; k <= extra; ++k {
            var next: u32 = name.data()[i + k]
            if (next & 0xC0) != 0x80 {
                return null
            }

            cp = (cp << 6) | (next & 0x3F)
        }

        // overlong forms, surrogates and values past U+10FFFF are not UTF-8
        if cp < least || (cp >= 0xD800 && cp <= 0xDFFF) || cp > 0x10FFFF {
            return null
        }

        // controls and C1, the C1 range is what the map below writes
        if cp < 0x20 || (cp >= 0x7F && cp <= 0x9F) {
            return null
        }

        if cp < 0x80 && is_alphabet(cp) {
            points.push(cp)
        } else {
            plain = false
            points.push(if (cp < 0x80) => (c1_of(cp)) else => cp)
        }

        i += extra + 1
    }

    var out = disambiguator(dis)
    if points.size() == 0 {
        out.push('0')
        return out
    }

    var body: string
    if plain {
        body = name.copy()
    } else {
        var coded? = punycode(points)
        if coded == null {
            return null
        }

        body = coded.copy()
        out.push('u')
    }

    out.push_string(f"{body.size()}")
    var first: u32 = body.data()[0]
    if first == '_' as u32 || (first >= '0' as u32 && first <= '9' as u32) {
        out.push('_')
    }

    out.push_string(body)
    return out
}

/// [A-Za-z0-9_], what a name holds unencoded.
pub fn is_alphabet(c: u32) -> bool {
    return (c >= 0x30 && c <= 0x39)
        || (c >= 0x41 && c <= 0x5A)
        || (c >= 0x61 && c <= 0x7A)
        || c == 0x5F
}

/// The C1 code point of a printable ASCII character outside the alphabet:
/// '#' is U+0080, the other 31 follow from U+0081 in ASCII order.
priv fn c1_of(c: u32) -> u32 {
    if c == 0x23 {
        return 0x80
    }

    var code: u32 = 0x81
    for var other: u32 = 0x20; other < c; ++other {
        if other != 0x23 && !is_alphabet(other) {
            code += 1
        }
    }

    return code
}

/// Punycode (RFC 3492) with lower-case digits and "_" as the delimiter.
/// `points` holds only alphabet ASCII below U+0080. Null when the delta
/// does not fit, a wrapped one would name another string.
priv fn punycode(const points: [u32]) -> string? {
    var out: string
    for var i: usize = 0; i < points.size(); ++i {
        if points[i] < 0x80 {
            out.push(points[i] as u8)
        }
    }

    var basic: u64   = out.size() as u64
    var done:  u64   = basic
    var total: u64   = points.size() as u64
    var n:     u64   = 0x80
    var delta: u64   = 0
    var bias:  u64   = 72
    var later: [u64] // the other points by value and then position
    var coded: [u32] = [u32]::filled(points.size() + 1, 0) // a Fenwick tree of the positions written
    for var i: usize = 0; i < points.size(); ++i {
        if points[i] < 0x80 {
            mark(&coded, i)
        } else {
            later.push((points[i] as u64) << 32 | i as u64)
        }
    }

    later.sort()
    if basic != 0 {
        out.push('_')
    }

    var at: usize = 0
    while at < later.size() {
        var m: u64 = later[at] >> 32
        if m - n > (u64::MAX - delta - total) / (done + 1) {
            return null
        }

        delta += (m - n) * (done + 1)
        n = m
        var smaller: u64   = done // the points below `m`, all of them written
        var passed:  u64   = 0    // how many of them stand before the last `m`
        var end:     usize = at
        while end < later.size() && later[end] >> 32 == m {
            var before = marked_before(
                coded,
                (later[end] & 0xFFFFFFFF) as usize,
            )

            delta += before - passed
            passed = before
            var q: u64 = delta
            var k: u64 = 36
            while true {
                var t: u64 = 1
                if k >= bias + 26 {
                    t = 26
                } else if k > bias {
                    t = k - bias
                }

                if q < t {
                    break
                }

                out.push(punycode_digit(t + (q - t) % (36 - t)))
                q = (q - t) / (36 - t)
                k += 36
            }

            out.push(punycode_digit(q))
            bias  = adapt(delta, done + 1, done == basic)
            delta = 0
            done += 1
            end += 1
        }

        for ; at < end; ++at {
            mark(&coded, (later[at] & 0xFFFFFFFF) as usize)
        }

        delta += smaller - passed + 1
        n += 1
    }

    return out
}

/// Adds `position` to a Fenwick tree of positions.
priv fn mark(@inout tree: [u32], position: usize) {
    for var i = position + 1; i < tree.size(); i = (i | (i - 1)) + 1 {
        tree[i] += 1
    }
}

/// How many positions below `position` the tree holds.
priv fn marked_before(const tree: [u32], position: usize) -> u64 {
    var count: u64 = 0
    for var i = position; i != 0; i = i & (i - 1) {
        count += tree[i]
    }

    return count
}

/// 0..25 are a..z, 26..35 are 0..9.
priv fn punycode_digit(d: u64) -> char {
    if d < 26 {
        return ('a' as u64 + d) as u8
    }

    return ('0' as u64 + d - 26) as u8
}

/// The bias adaptation of RFC 3492 section 6.1.
priv fn adapt(delta: u64, count: u64, first: bool) -> u64 {
    var d: u64 = delta / (if (first) => (700) else => 2)
    d += d / count
    var k: u64 = 0
    while d > 455 {
        d /= 35
        k += 36
    }

    return k + 36 * d / (d + 38)
}

/// The mnemonic of an operator as Kairo spells it, null when it has none.
/// `unary` picks the one-operand `-` and `+`; `*` and `&` have no unary
/// form, and the other operators ignore it. `++` and `--` without `l` or `r`
/// are the prefix forms, as the compiler takes a declaration that has neither.
pub fn operator_mnemonic(const spelled: string, unary: bool) -> string? {
    if unary {
        if spelled == "-" {
            return "neg"
        }

        if spelled == "+" {
            return "pos"
        }

        if spelled == "*" || spelled == "&" {
            return null
        }
    }

    match spelled {
        case "+"         { return "add" }
        case "-"         { return "sub" }
        case "*"         { return "mul" }
        case "/"         { return "div" }
        case "%"         { return "rem" }
        case "^^"        { return "pow" }
        case "&"         { return "and" }
        case "|"         { return "or" }
        case "^"         { return "xor" }
        case "<<"        { return "shl" }
        case ">>"        { return "shr" }
        case "+="        { return "add_set" }
        case "-="        { return "sub_set" }
        case "*="        { return "mul_set" }
        case "/="        { return "div_set" }
        case "%="        { return "rem_set" }
        case "^^="       { return "pow_set" }
        case "&="        { return "and_set" }
        case "|="        { return "or_set" }
        case "^="        { return "xor_set" }
        case "<<="       { return "shl_set" }
        case ">>="       { return "shr_set" }
        case "=="        { return "eq" }
        case "!="        { return "ne" }
        case "<=>"       { return "cmp" }
        case "<"         { return "lt" }
        case ">"         { return "gt" }
        case "<="        { return "le" }
        case ">="        { return "ge" }
        case "!"         { return "not" }
        case "~"         { return "inv" }
        case "&&"        { return "land" }
        case "||"        { return "lor" }
        case "[]"        { return "index" }
        case "[]="       { return "index_set" }
        case "()"        { return "call" }
        case "->"        { return "arrow" }
        case "as"        { return "as" }
        case "in"        { return "in" }
        case "panic"     { return "panic" }
        case "await"     { return "await" }
        case "spawn"     { return "spawn" }
        case "thread"    { return "thread" }
        case "++", "l++" { return "inc_pre" }
        case "r++"       { return "inc_post" }
        case "--", "l--" { return "dec_pre" }
        case "r--"       { return "dec_post" }
        default          { return null }
    }
}
