/// --- The Kairo Project --------------------------- Support/Spelling.k --- ///
///
///   How far one spelling is from another, for every "did you mean": an
///   unknown flag, attribute, name, member or import path. One distance and
///   one cap, so each of those suggests by the same rule.
///
///   Bytes, not codepoints: a multibyte character costs one edit per byte.
///   Only ever run on a failed lookup, so the O(n*m) is free in practice.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "vector"

/// `c` in lower case when it is an ASCII capital, else `c`.
pub inline fn ascii_lower(c: u8) -> u8 {
    if c >= ('A' as u8) && c <= ('Z' as u8) {
        return c + 32
    }

    return c
}

/// Edits from `a` to `b`: insert, delete, substitute, and swap two adjacent
/// bytes (optimal string alignment), each one edit. `fold`: ASCII case is
/// not a difference.
pub fn edit_distance(const a: string, const b: string, fold: bool = false) -> usize {
    var n = a.size()
    var m = b.size()
    if n == 0 {
        return m
    }

    if m == 0 {
        return n
    }

    // three rows: the swap reads two rows back
    var prev2: [usize]
    var prev:  [usize]
    var cur:   [usize]
    prev2.resize(m + 1, 0 as usize)
    prev.resize(m + 1, 0 as usize)
    cur.resize(m + 1, 0 as usize)
    for var j: usize = 0; j <= m; ++j {
        prev[j] = j
    }

    for var i: usize = 1; i <= n; ++i {
        cur[0] = i
        var ca = a.data()[i - 1]
        if fold {
            ca = ascii_lower(ca)
        }

        for var j: usize = 1; j <= m; ++j {
            var cb = b.data()[j - 1]
            if fold {
                cb = ascii_lower(cb)
            }

            var cost: usize = if (ca == cb) => (0) else => (1)
            var best        = prev[j] + 1                      // deletion
            var ins         = cur[j - 1] + 1                   // insertion
            var sub         = prev[j - 1] + cost               // substitution
            if ins < best {
                best = ins
            }

            if sub < best {
                best = sub
            }

            if i > 1 && j > 1 {
                var pa = a.data()[i - 2]
                var pb = b.data()[j - 2]
                if fold {
                    pa = ascii_lower(pa)
                    pb = ascii_lower(pb)
                }

                if ca == pb && pa == cb && ca != cb && prev2[j - 2] + 1 < best {
                    best = prev2[j - 2] + 1
                }
            }

            cur[j] = best
        }

        for var j: usize = 0; j <= m; ++j {
            prev2[j] = prev[j]
            prev[j]  = cur[j]
        }
    }

    return prev[m]
}

/// The most edits a candidate may be from a name `len` bytes long and still
/// be offered: a third of it, at least one. Past that a suggestion is a
/// different word, not a typo.
pub fn suggest_cap(len: usize) -> usize {
    var cap = len / 3
    if cap < 1 {
        cap = 1
    }

    return cap
}

/// `s` lowered, with its underscores dropped: two names equal under this
/// differ only in case or in where the words are cut (`get_name`,
/// `getName`, `getname`).
pub fn spelling_key(const s: string) -> string {
    var out = ""
    for var i: usize = 0; i < s.size(); ++i {
        var c = s.data()[i]
        if c == ('_' as u8) {
            continue
        }

        out.push(ascii_lower(c))
    }

    return out
}

/// No suggestion: the score spelling_score gives a candidate past the cap.
pub fn no_spelling_match() -> usize {
    return usize::MAX
}

/// How close `cand` is to what was typed, lower is closer: 0 when the two
/// differ only in case or underscores, else one more than the case-blind
/// edit distance; no_spelling_match() past suggest_cap, for an identical
/// spelling, and for any edit to a one-byte name (every other one-byte
/// name is one edit from it, so the edit says nothing).
pub fn spelling_score(const typed: string, const cand: string) -> usize {
    if typed == cand || typed.size() == 0 || cand.size() == 0 {
        return no_spelling_match()
    }

    var cap = suggest_cap(typed.size())
    // a length gap past the cap is past it whatever the letters are, unless
    // underscores make it up: the common reject, before any allocation
    var gap = if (typed.size() > cand.size()) => (typed.size() - cand.size())
              else => (cand.size() - typed.size())
    if gap > cap && !("_" in typed) && !("_" in cand) {
        return no_spelling_match()
    }

    if spelling_key(typed) == spelling_key(cand) {
        return 0
    }

    if typed.size() < 2 || gap > cap {
        return no_spelling_match()
    }

    var d = edit_distance(typed, cand, true)
    if d > cap {
        return no_spelling_match()
    }

    return d + 1
}

/// The names of `names` closest to `typed` by spelling_score, best first:
/// the one best, or every name tied at the best score, at most three and
/// in name order. Empty when none is within the cap.
pub fn closest_spellings(const typed: string, const names: [string]) -> [string] {
    var best          = no_spelling_match()
    var out: [string]
    for var i: usize = 0; i < names.size(); ++i {
        var s = spelling_score(typed, names[i])
        if s == no_spelling_match() || s > best {
            continue
        }

        if s < best {
            best = s
            out.clear()
        }

        var dup = false
        for var k: usize = 0; k < out.size(); ++k {
            if out[k] == names[i] {
                dup = true
                break
            }
        }

        if !dup {
            out.push(names[i].copy())
        }
    }

    out.sort()
    while out.size() > 3 {
        out.pop()
    }

    return out
}

/// `names` as a list a note reads: `'a'`, `'a' or 'b'`, `'a', 'b' or 'c'`.
pub fn quoted_alternatives(const names: [string]) -> string {
    var out = ""
    for var i: usize = 0; i < names.size(); ++i {
        if i > 0 && i + 1 == names.size() {
            out += " or "
        } else if i > 0 {
            out += ", "
        }

        out += "'" + names[i] + "'"
    }

    return out
}
