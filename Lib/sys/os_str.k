/// --- The Kairo Project --------------------------- Lib/sys/os_str.k --- ///
///
///   sys::os_str: text as the host names things. On Linux, macOS, the BSDs
///   and WASI the bytes are what the OS stores, with no encoding promised.
///   On Windows they are WTF-8: UTF-8 that may also hold an unpaired
///   surrogate, so every UTF-16 name the OS returns comes back unchanged.
///   A `string` is valid in both forms.
///
///   The path buffers live here too. An os call takes a terminated string:
///   `CPath` and `WPath` give one for the length of the call, with no copy
///   when the text is already terminated and no allocation for a short one.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import builtin::ctypes::c_char
import builtin::ctypes::c_wchar
import module::text

eval if defined!(_WIN32) && !defined!(__UEFI__) {
    import os::windows::sys as win
}

// what a pointer to an empty string points at
const EMPTY: [u8; 2] = [0, 0]

/// Bytes a path is copied into before the heap is used.
pub eval PATH_STACK: usize = 384
/// UTF-16 units a path is converted into before the heap is used.
pub eval WIDE_STACK: usize = 260

/// The index of the first zero byte of `b`, or its size.
prot inline fn nul_at(b: [const u8;]) -> usize {
    return text::find_byte(b, 0)
}

/// Appends `s`, UTF-16 up to its first zero unit, to `out` as WTF-8. An
/// unpaired surrogate is kept as its own three bytes.
prot fn push_wtf8(@inout out: [u8], s: [const u16;]) {
    const n        = s.size()
    var   i: usize = 0
    while i < n {
        var c = s[i] as u32
        if c == 0 {
            break
        }

        ++i
        if c >= 0xD800 && c < 0xDC00 && i < n {
            const lo = s[i] as u32
            if lo >= 0xDC00 && lo < 0xE000 {
                c = 0x10000 + ((c - 0xD800) << 10) + (lo - 0xDC00)
                ++i
            }
        }

        match c {
            case 0..0x80 {
                out.push(c as u8)
            } case 0x80..0x800 {
                out.push((0xC0 | (c >> 6)) as u8)
                out.push((0x80 | (c & 0x3F)) as u8)
            } case 0x800..0x10000 {
                out.push((0xE0 | (c >> 12)) as u8)
                out.push((0x80 | ((c >> 6) & 0x3F)) as u8)
                out.push((0x80 | (c & 0x3F)) as u8)
            } default {
                out.push((0xF0 | (c >> 18)) as u8)
                out.push((0x80 | ((c >> 12) & 0x3F)) as u8)
                out.push((0x80 | ((c >> 6) & 0x3F)) as u8)
                out.push((0x80 | (c & 0x3F)) as u8)
            }
        }
    }
}

/// A borrowed platform string. It owns nothing and is valid while the text
/// it views is.
pub struct OsStr {
    priv var _bytes: [const u8;]
    // a zero byte follows the bytes and none is among them: an os call reads them in place
    priv var _term: bool = false
    //@ raw linux, posix, wasi: unsafe *const c_char = CPath(self).c_ptr() <- unsafe OsStr::from_c(r)
    //@ raw windows: unsafe *const c_wchar = WPath(self).c_ptr() <- OsStr::from_bytes(EMPTY[0..0])
    //@ raw windows: unsafe *const c_char = CPath(self).c_ptr() <- unsafe OsStr::from_c(r)
}

extend OsStr {
    /// A view of `s`. No copy. A literal or an owned string keeps a zero
    /// byte after its text, so an os call reads it in place unless the text
    /// holds a zero byte itself.
    pub static inline fn of(const s: string) -> OsStr {
        const b = s.bytes()
        return OsStr { _bytes: b, _term: !s.is_view() && nul_at(b) == b.size() }
    }

    /// A view of `b`. No copy.
    pub static inline fn from_bytes(b: [const u8;]) -> OsStr {
        return OsStr { _bytes: b, _term: false }
    }

    /// A view of the C string at `p`, valid while that string is. Unsafe:
    /// `p` must point at a terminated string.
    pub static fn from_c(p: unsafe *const c_char) unsafe -> OsStr {
        var n: usize = 0
        unsafe {
            const unsafe *b = p as unsafe *const u8
            while *(b + n) != 0 {
                ++n
            }

            return OsStr { _bytes: Slice<const u8>(b, n), _term: true }
        }
    }

    /// The number of bytes.
    pub inline fn size(const self) -> usize {
        return self._bytes.size()
    }

    /// The bytes, without a terminator.
    pub inline fn bytes(const self) -> [const u8;] {
        return self._bytes
    }

    /// Whether an os call can read the bytes in place.
    prot inline fn terminated(const self) -> bool {
        return self._term
    }
}

// A function and not a method of `OsStr`: a method returning `string?` makes
// `OsStr?` need `string` complete in a program that never names it, which
// the backend rejects.

/// The text of `s` as a new `string` when its bytes are UTF-8, else null.
///
/// \example
/// ```kairo
/// import std::io::println
/// import sys::os_str
/// import sys::os_str::OsStr
///
/// fn main() {
///     var raw: [u8] = [0x41, 0xFF]
///     println(os_str::to_string(OsStr::of("notes.txt")) ?? "(not UTF-8)")   // notes.txt
///     println(os_str::to_string(OsStr::from_bytes(raw)) ?? "(not UTF-8)")   // (not UTF-8)
/// }
/// ```
pub fn to_string(s: OsStr) -> string? {
    const b = s.bytes()
    if !text::utf8_valid(b) {
        return null
    }

    if b.size() == 0 {
        return string()
    }

    return string::from_bytes_unchecked(&b[0], b.size())
}

/// An owned platform string: what sys returns for a name the OS produced.
/// Moves, never copies. A zero byte follows its bytes, so an os call reads
/// it in place.
pub class OsString {
    // empty, or the bytes and one zero byte
    priv var _buf: [u8]
    // no zero byte among the bytes
    priv var _clean: bool = true
    //@ raw linux, posix, wasi: unsafe *c_char = self <- unsafe OsString::from_c(r)
    //@ raw linux, posix, wasi: [u8;] = self <- OsString::from_c_bytes(r)
    //@ raw windows: [u16;] = self <- OsString::from_wide(r)

    /// An empty string.
    pub fn OsString(self) { }

    /// Takes the bytes of `other`.
    @move
    pub fn OsString(self, other: Self) {
        self._buf   = other._buf
        self._clean = other._clean
    }

    /// Owns a copy of `b`.
    pub static fn from_bytes(b: [const u8;]) -> OsString {
        var   s = OsString()
        const n = b.size()
        // the zero byte after the copy comes from with_size
        s._buf   = [u8]::with_size(n + 1)
        s._clean = nul_at(b) == n
        if n != 0 {
            unsafe __builtin_copy(
                unsafe (&s._buf[0] as unsafe *u8),
                unsafe (&b[0] as unsafe *const u8),
                n,
            )
        }

        return s
    }

    /// Owns a copy of the C string at `p`. Unsafe: `p` must point at a
    /// terminated string.
    pub static fn from_c(p: unsafe *const c_char) unsafe -> OsString {
        return OsString::from_bytes(unsafe OsStr::from_c(p).bytes())
    }

    /// Owns a copy of `b` up to its first zero byte: what a C call left in a buffer.
    pub static fn from_c_bytes(b: [const u8;]) -> OsString {
        return OsString::from_bytes(b[0..nul_at(b)])
    }

    /// Owns `s`, UTF-16 up to its first zero unit, as WTF-8. An unpaired
    /// surrogate is kept as its own three bytes.
    pub static fn from_wide(s: [const u16;]) -> OsString {
        var   out = OsString()
        const n   = s.size()
        if n == 0 {
            return out
        }

        // an all-ASCII name in one kernel call, into one byte per unit
        var buf        = [u8]::with_size(n + 1)
        var len: usize = 0
        var i:   usize = 0
        if s[0] != 0 && s[0] < 0x80 {
            var rest: [u8;] = buf[0..n]
            i   = text::narrow_ascii(s, rest)
            len = i
        }

        // the rest has room for its longest form: two bytes below U+0800,
        // three above (a surrogate pair, four bytes for two units, fits);
        // one pass the optimizer vectorizes, and none of the writes below can
        // then pass the end
        var room = len + 1
        for var k: usize = i; k < n; ++k {
            const u = s[k]
            room += 1
            if u >= 0x80 {
                room += 1
            }

            if u >= 0x800 {
                room += 1
            }
        }

        if room > buf.size() {
            buf.resize(room)
        }

        unsafe {
            const unsafe *d = &buf[0] as unsafe *u8
            while i < n {
                // the kernel only where an ASCII run starts: inside a run of
                // other characters it would stop at once, a call per character
                if s[i] != 0 && s[i] < 0x80 {
                    var   rest: [u8;] = buf[len..room]
                    const run         = text::narrow_ascii(s[i..n], rest)
                    i += run
                    len += run
                    if i == n {
                        break
                    }
                }

                var c = s[i] as u32
                if c == 0 {
                    break
                }

                ++i
                if c >= 0xD800 && c < 0xDC00 && i < n {
                    const lo = s[i] as u32
                    if lo >= 0xDC00 && lo < 0xE000 {
                        c = 0x10000 + ((c - 0xD800) << 10) + (lo - 0xDC00)
                        ++i
                    }
                }

                match c {
                    case 0..0x80 {
                        d[len] = c as u8
                        len += 1
                    } case 0x80..0x800 {
                        d[len]     = (0xC0 | (c >> 6)) as u8
                        d[len + 1] = (0x80 | (c & 0x3F)) as u8
                        len += 2
                    } case 0x800..0x10000 {
                        d[len]     = (0xE0 | (c >> 12)) as u8
                        d[len + 1] = (0x80 | ((c >> 6) & 0x3F)) as u8
                        d[len + 2] = (0x80 | (c & 0x3F)) as u8
                        len += 3
                    } default {
                        d[len]     = (0xF0 | (c >> 18)) as u8
                        d[len + 1] = (0x80 | ((c >> 12) & 0x3F)) as u8
                        d[len + 2] = (0x80 | ((c >> 6) & 0x3F)) as u8
                        d[len + 3] = (0x80 | (c & 0x3F)) as u8
                        len += 4
                    }
                }
            }
        }

        if len != 0 {
            // the zero byte after the text: with_size zeroed it
            buf.truncate(len + 1)
            out._buf = buf
        }

        return out
    }

    /// A view of the bytes, valid while this string is unchanged.
    pub fn as_os_str(const self) -> OsStr {
        if self._buf.size() == 0 {
            return OsStr::from_bytes(EMPTY[0..0])
        }

        var v: [const u8;] = self._buf
        return OsStr { _bytes: v[0..(v.size() - 1)], _term: self._clean }
    }

    /// The number of bytes.
    pub fn size(const self) -> usize {
        const n = self._buf.size()
        if n == 0 {
            return 0
        }

        return n - 1
    }

    /// The bytes, without the terminator.
    pub fn bytes(const self) -> [const u8;] {
        return self.as_os_str().bytes()
    }

    /// The text when the bytes are UTF-8, else null.
    pub fn to_string(const self) -> string? {
        return string::from_utf8(self.bytes())
    }
}

/// A path as a C library call takes it: the bytes and a zero byte, for the
/// length of the call. Text that is already terminated is read in place;
/// other text is copied to the stack, or to the heap past PATH_STACK bytes.
/// A zero byte inside the text makes the path `invalid()`: the call must not
/// be made, since the OS would read a shorter name than the caller gave.
prot class CPath {
    priv var _stack: [u8; 384]
    priv var _heap:  [u8]
    priv var _src:   [const u8;]
    // 0 in place, 1 stack, 2 heap, 3 invalid
    priv var _where: u8 = 0

    // inline so the stack copy is the whole cost on the path every call takes;
    // the heap and the invalid case are out of line
    pub inline fn CPath(self, s: OsStr) {
        self._src = s.bytes()
        if s.terminated() {
            return
        }

        const n = self._src.size()
        @likely
        if n < PATH_STACK && nul_at(self._src) == n {
            unsafe __builtin_copy(
                unsafe (&self._stack[0] as unsafe *u8),
                unsafe (self._src.data() as unsafe *const u8),
                n,
            )

            self._stack[n] = 0
            self._where    = 1
            return
        }

        self.spill(n)
    }

    @cold_path @no_inline
    priv fn spill(self, n: usize) {
        if nul_at(self._src) != n {
            self._where = 3
            return
        }

        self._heap.reserve(n + 1)
        for var i: usize = 0; i < n; ++i {
            self._heap.push(self._src[i])
        }

        self._heap.push(0)
        self._where = 2
    }

    @copy fn CPath(self, const other: Self) = delete

    /// Whether the text held a zero byte.
    pub inline fn invalid(const self) -> bool {
        return self._where == 3
    }

    /// Why the text is `invalid()`: a zero byte, the only reason here.
    pub fn nul(const self) -> bool {
        return true
    }

    /// The terminated bytes; an empty string when `invalid()`. Unsafe: the
    /// pointer is valid only while this object is.
    pub inline fn c_ptr(const self) unsafe -> unsafe *const c_char {
        unsafe {
            if self._where == 1 {
                return &self._stack[0] as unsafe *const u8 as unsafe *const c_char
            }

            if self._where == 2 {
                return &self._heap[0] as unsafe *const u8 as unsafe *const c_char
            }

            if self._where == 3 || self._src.size() == 0 {
                return &EMPTY[0] as unsafe *const u8 as unsafe *const c_char
            }

            return self._src.data() as unsafe *const u8 as unsafe *const c_char
        }
    }
}

/// Decodes the WTF-8 character at `b[at]` into `c` and returns its length
/// in bytes, or 0 when the bytes there are not WTF-8 (a surrogate's three
/// bytes are taken).
prot fn decode_wtf8(b: [const u8;], at: usize, @inout c: u32) -> usize {
    const n           = b.size()
    var   v           = b[at] as u32
    var   more: usize = 0
    match v {
        case 0..0x80 {
            more = 0
        } case 0xC2..0xE0 {
            v    = v & 0x1F
            more = 1
        } case 0xE0..0xF0 {
            v    = v & 0x0F
            more = 2
        } case 0xF0..0xF5 {
            v    = v & 0x07
            more = 3
        } default {
            return 0
        }
    }

    if at + more >= n && more != 0 {
        return 0
    }

    for var k: usize = 1; k <= more; ++k {
        const t = b[at + k] as u32
        if (t & 0xC0) != 0x80 {
            return 0
        }

        v = (v << 6) | (t & 0x3F)
    }

    if v > 0x10FFFF {
        return 0
    }

    c = v
    return more + 1
}

// Units of a path Win32 opens without the long-path prefix: MAX_PATH less
// the 12 that CreateDirectoryW keeps for an 8.3 name.
priv eval LONG_PATH: usize = 248

priv inline fn is_sep(u: u16) -> bool {
    return u == 0x5C || u == 0x2F
}

/// A path as a Win32 or UEFI call takes it: WTF-8 converted to UTF-16 and a
/// zero unit, on the stack up to WIDE_STACK units, else on the heap; UEFI
/// gets backslashes for slashes. A zero byte inside the text, or bytes that
/// are not WTF-8, make it `invalid()`.
///
/// A path too long for the Win32 limit (MAX_PATH, 248 units for a
/// directory) is made absolute with GetFullPathNameW, which resolves ".",
/// ".." and "/", and then given the `\\?\` prefix that lifts the limit:
/// `\\?\C:\...` for a drive, `\\?\UNC\server\share\...` for a share. A
/// path that already starts with `\\?\` or `\??\` is passed as written.
prot class WPath {
    priv var _stack:   [u16; 260]
    priv var _heap:    [u16]
    priv var _len:     usize      = 0
    priv var _on_heap: bool       = false
    priv var _bad:     bool       = false
    // _bad because of a zero byte, not bad WTF-8
    priv var _nul: bool = false

    pub fn WPath(self, s: OsStr) {
        self.convert(s)
        self.lengthen()
    }

    /// Text for a console, not a path: converted, never made absolute.
    pub fn WPath(self, s: OsStr, text: bool) {
        self.convert(s)
        if !text {
            self.lengthen()
        }
    }

    priv fn convert(self, s: OsStr) {
        const b = s.bytes()
        const n = b.size()
        // a UTF-16 form never has more units than the WTF-8 form has bytes
        if n >= WIDE_STACK {
            self._heap    = [u16]::with_size(n + 1)
            self._on_heap = true
        }

        var i: usize = 0
        while i < n {
            // an ASCII run in bulk, straight into the units; the kernel only
            // where one starts, not once per character of another run
            if b[i] != 0 && b[i] < 0x80 {
                var run: usize = 0
                if self._on_heap {
                    var room: [u16;] = self._heap[self._len..self._heap.size()]
                    run = text::widen_ascii(b[i..n], room)
                } else {
                    var room: [u16;] = self._stack[self._len..WIDE_STACK]
                    run = text::widen_ascii(b[i..n], room)
                }

                i += run
                self._len += run
                if i == n {
                    break
                }
            }

            var   c:   u32 = 0
            const used     = decode_wtf8(b, i, &c)
            if used == 0 || c == 0 {
                // a zero byte is bad input, anything else here is not WTF-8
                self._nul = used != 0
                self._bad = true
                break
            }

            i += used
            if c >= 0x10000 {
                c -= 0x10000
                self.put((0xD800 + (c >> 10)) as u16)
                self.put((0xDC00 + (c & 0x3FF)) as u16)
            } else {
                self.put(c as u16)
            }
        }

        if self._bad {
            self._len = 0
        }

        self.put(0)
    }

    @copy fn WPath(self, const other: Self) = delete

    priv fn unit(const self, i: usize) -> u16 {
        if self._on_heap {
            return self._heap[i]
        }

        return self._stack[i]
    }

    // The long-path rule of Rust std's get_long_path
    // (library/std/src/sys/path/windows.rs).
    priv fn lengthen(self) {
        eval if defined!(_WIN32) && !defined!(__UEFI__) {
            const n = self._len - 1
            if self._bad || n == 0 {
                return
            }

            const a = self.unit(0)
            // \\?\ and \??\ are verbatim already
            if n >= 4
                && a == 0x5C
                && self.unit(3) == 0x5C
                && ((self.unit(1) == 0x5C && self.unit(2) == 0x3F)
                    || (self.unit(1) == 0x3F && self.unit(2) == 0x3F)) {
                return
            }

            // short, and absolute already: a drive path, or one starting with two separators
            if n < LONG_PATH {
                if n >= 2
                    && self.unit(1) == 0x3A
                    && !is_sep(a)
                    && (n == 2 || is_sep(self.unit(2))) {
                    return
                }

                if n >= 2 && is_sep(a) && is_sep(self.unit(1)) {
                    return
                }
            }

            // the absolute form goes after 8 free units, room for the longest prefix
            var cap: u32 = 300
            loop {
                var full = [u16]::with_size((cap as usize) + 8)
                const got = unsafe win::GetFullPathNameW(
                    unsafe self.c_ptr(),
                    cap,
                    unsafe (&full[8] as unsafe *u16 as unsafe *c_wchar),
                    &null,
                )

                if got == 0 {
                    // a path Windows cannot make absolute: the call it is for reports why
                    return
                }

                if got >= cap {
                    cap = got
                    continue
                }

                // where the result starts in `full`, and whether \\?\ goes there
                var   start: usize = 8
                var   mark         = false
                const m            = got as usize
                if m + 1 >= LONG_PATH {
                    if m >= 3 && full[9] == 0x3A && full[10] == 0x5C {
                        start = 4
                        mark  = true
                    } else if m >= 4
                        && full[8] == 0x5C
                        && full[9] == 0x5C
                        && full[10] == 0x2E
                        && full[11] == 0x5C {
                        // \\.\ becomes \\?\
                        mark = true
                    } else if m >= 4
                        && full[8] == 0x5C
                        && (full[9] == 0x5C || full[9] == 0x3F)
                        && full[10] == 0x3F
                        && full[11] == 0x5C {
                        // verbatim already
                    } else if m >= 2 && full[8] == 0x5C && full[9] == 0x5C {
                        // \\server becomes \\?\UNC\server: UNC\ takes the place of the two separators
                        start   = 2
                        mark    = true
                        full[6] = 0x55
                        full[7] = 0x4E
                        full[8] = 0x43
                        full[9] = 0x5C
                    }

                    if mark {
                        full[start]     = 0x5C
                        full[start + 1] = 0x5C
                        full[start + 2] = 0x3F
                        full[start + 3] = 0x5C
                    }
                }

                const end = 8 + m
                const len = end - start
                for var i: usize = 0; i < len; ++i {
                    full[i] = full[start + i]
                }

                full[len]     = 0
                self._heap    = full
                self._on_heap = true
                self._len     = len + 1
                return
            }
        } else if defined!(__UEFI__) {
            // the firmware's separator is the backslash alone
            for var i: usize = 0; i + 1 < self._len; ++i {
                if self.unit(i) == 0x2F {
                    if self._on_heap {
                        self._heap[i] = 0x5C
                    } else {
                        self._stack[i] = 0x5C
                    }
                }
            }
        }
    }

    priv fn put(self, u: u16) {
        if self._on_heap {
            self._heap[self._len] = u
        } else {
            self._stack[self._len] = u
        }

        ++self._len
    }

    /// Whether the text held a zero byte or was not WTF-8.
    pub fn invalid(const self) -> bool {
        return self._bad
    }

    /// Why the text is `invalid()`: a zero byte (InvalidInput), else bytes
    /// that are not WTF-8 (InvalidFilename on Windows).
    pub fn nul(const self) -> bool {
        return self._nul
    }

    /// The units before the terminator.
    pub fn size(const self) -> usize {
        return self._len - 1
    }

    /// The terminated units; an empty string when `invalid()`. Unsafe: the
    /// pointer is valid only while this object is.
    pub fn c_ptr(const self) unsafe -> unsafe *const c_wchar {
        unsafe {
            if self._on_heap {
                return &self._heap[0] as unsafe *const u16 as unsafe *const c_wchar
            }

            return &self._stack[0] as unsafe *const u16 as unsafe *const c_wchar
        }
    }
}
