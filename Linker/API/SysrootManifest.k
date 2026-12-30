/// --- The Kairo Project ------------------------ API/SysrootManifest.k --- ///
///
///   Reads a ksys SYSROOT.toml and the flat TOML subset it uses.
///
///   The flat TOML subset it needs: `key = "string"`, `key = true|false`,
///   `key = ["a", "b"]` (arrays may span lines), `#` comments. Table headers
///   are skipped; the manifest is flat. Unknown keys are ignored: they belong
///   to kbld or ksys, not the linker. Three such keys are written by ksys's
///   SDK staging (Sysroot/Sdk.k) and the release scripts for other readers:
///   `redistributable = false` and `local_only = [...]` are what
///   Scripts/release/package.py (redistributable()) refuses to ship, and
///   `msvc_crt = "static"` records for a human the CRT the root's libraries
///   were built against (/MT, the COFF flavour's default, Flavor/COFF.k);
///   nothing reads it.
///
///   Relative paths in the manifest resolve against the manifest's own
///   directory (`sysroot = "."` is that directory), and every other path
///   against the resolved sysroot. Toolchain does the resolving; this file only
///   reads.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Shims.hh"
ffi "c++" import "vector"

import API::FS::LinkFS
import API::Text::LinkText
import std

pub struct TomlValue {
    pub var kind: u8       = 0     ///< 0 none, 1 string, 2 bool, 3 string array, 4 other scalar
    pub var text: string
    pub var flag: bool     = false
    pub var list: [string]
}

/// `v.list`, moved out and left empty: the caller's TomlValue is read again
/// by the next TomlLite::next, which replaces it whole.
extend TomlValue {
    pub fn copy(const self) -> TomlValue {
        return TomlValue {
            kind: self.kind,
            text: self.text.copy(),
            flag: self.flag,
            list: LinkText::copy_list(self.list),
        }
    }

    pub fn take_list(self) -> [string] {
        var out = std::move(self.list)
        self.list = Vector<string>()
        return out
    }
}

pub class TomlLite {
    priv var _s:    string
    priv var _i:    usize  = 0
    pub var  error: string
    /// The last `[table]` header seen ("" before the first), dots kept:
    /// `[quirk.wasm-bf16]` is "quirk.wasm-bf16". SYSROOT.toml is flat and
    /// ignores it; ksys's registry and recipes are not.
    pub var table: string

    pub fn TomlLite(self, const text: string) {
        self._s = text.copy()
    }

    /// Next key/value pair. False at end of input or on error (check error).
    pub fn next(self, @inout key: string, @inout val: TomlValue) -> bool {
        while true {
            self._skip(true)
            if self._i >= self._s.size() {
                return false
            }

            if self._s.data()[self._i] != ('[' as u8) {
                break
            }

            var hb = self._i + 1
            while self._i < self._s.size() && self._s.data()[self._i] != ('\n' as u8) {
                self._i += 1
            }

            var he = hb
            while he < self._i && self._s.data()[he] != (']' as u8) {
                he += 1
            }

            self.table = LinkText::trim(LinkText::slice(self._s, hb, he))
        }

        // A quoted key: registry.toml's input dirs hold `/` and `.`, which a
        // bare TOML key cannot.
        if self._s.data()[self._i] == ('\x22' as u8) {
            if !self._string(&key) {
                return false
            }

            return self._after_key(key, &val)
        }

        var b = self._i
        while self._i < self._s.size() {
            var c = self._s.data()[self._i]
            if c == ('=' as u8) || c == (' ' as u8) || c == ('\t' as u8) || c == ('\n' as u8) {
                break
            }

            self._i += 1
        }

        key = LinkText::slice(self._s, b, self._i)
        return self._after_key(key, &val)
    }

    priv fn _after_key(self, const key: string, @inout val: TomlValue) -> bool {
        self._skip(false)
        if self._i >= self._s.size() || self._s.data()[self._i] != ('=' as u8) {
            return self._fail(f"expected = after {key}")
        }

        self._i += 1
        self._skip(false)

        val = TomlValue{}
        if !self._value(&val) {
            return false
        }

        self._skip(false)
        if self._i < self._s.size() && self._s.data()[self._i] != ('\n' as u8) {
            return self._fail(f"unexpected text after the value of {key}")
        }

        return true
    }

    priv fn _value(self, @inout val: TomlValue) -> bool {
        if self._i >= self._s.size() {
            return self._fail("missing value")
        }

        var c = self._s.data()[self._i]

        if c == ('\x22' as u8) || c == ('\x27' as u8) {
            val.kind = 1
            return self._string(&val.text)
        }

        if c == ('[' as u8) {
            val.kind = 3
            self._i += 1
            while true {
                self._skip(true)
                if self._i >= self._s.size() {
                    return self._fail("unterminated array")
                }

                if self._s.data()[self._i] == (']' as u8) {
                    self._i += 1
                    return true
                }

                var q = self._s.data()[self._i]
                if q != ('\x22' as u8) && q != ('\x27' as u8) {
                    return self._fail("arrays may only hold strings")
                }

                var item = ""
                if !self._string(&item) {
                    return false
                }

                val.list.push(item)
                self._skip(true)
                if self._i < self._s.size() && self._s.data()[self._i] == (',' as u8) {
                    self._i += 1
                }
            }
        }

        var b = self._i
        while self._i < self._s.size() {
            var d = self._s.data()[self._i]
            if d == ('\n' as u8)
                || d == ('#' as u8)
                || d == (' ' as u8)
                || d == ('\t' as u8)
                || d == ('\r' as u8) {
                break
            }

            self._i += 1
        }

        val.text = LinkText::slice(self._s, b, self._i)
        if val.text == "true" {
            val.kind = 2
            val.flag = true
        } else if val.text == "false" {
            val.kind = 2
            val.flag = false
        } else {
            val.kind = 4
        }

        return true
    }

    /// Basic ("...", with \" \\ \n \t) or literal ('...', no escapes).
    priv fn _string(self, @inout out: string) -> bool {
        var q = self._s.data()[self._i]
        self._i += 1
        var b   = self._i
        var res = ""
        while self._i < self._s.size() {
            var c = self._s.data()[self._i]
            if c == ('\n' as u8) {
                break
            }

            if c == q {
                res += LinkText::slice(self._s, b, self._i)
                self._i += 1
                out = res.copy()
                return true
            }

            if q == ('\x22' as u8) && c == ('\\' as u8) && self._i + 1 < self._s.size() {
                res += LinkText::slice(self._s, b, self._i)
                var e = self._s.data()[self._i + 1]
                if e == ('n' as u8) {
                    res += "\n"
                } else if e == ('t' as u8) {
                    res += "\t"
                } else {
                    res += LinkText::slice(self._s, self._i + 1, self._i + 2)
                }

                self._i += 2
                b = self._i
                continue
            }

            self._i += 1
        }

        return self._fail("unterminated string")
    }

    priv fn _skip(self, newlines: bool) {
        while self._i < self._s.size() {
            var c = self._s.data()[self._i]
            if c == (' ' as u8) || c == ('\t' as u8) || c == ('\r' as u8) {
                self._i += 1
                continue
            }

            if newlines && c == ('\n' as u8) {
                self._i += 1
                continue
            }

            if c == ('#' as u8) {
                while self._i < self._s.size() && self._s.data()[self._i] != ('\n' as u8) {
                    self._i += 1
                }

                continue
            }

            break
        }
    }

    priv fn _fail(self, const what: string) -> bool {
        var line: usize = 1
        for var i: usize = 0; i < self._i && i < self._s.size(); ++i {
            if self._s.data()[i] == ('\n' as u8) {
                line += 1
            }
        }

        self.error = f"line {line}: {what}"
        return false
    }
}

pub class SysrootManifest {
    pub var path:  string ///< the SYSROOT.toml itself
    pub var dir:   string ///< its directory: the base for `sysroot`
    pub var error: string

    pub var triple: string
    /// The triple clang is handed (`armv7-unknown-linux-musleabihf` for the
    /// sysroot named armv7-linux-musl). "" in roots older than ksys: the
    /// driver then derives it (FlagTranslator::clang_triple).
    pub var clang_triple: string
    /// The LLVM the root's runtimes were built by. load() refuses a major
    /// other than the toolchain's; "" (a root of the user's own) is not checked.
    pub var llvm_version: string
    pub var family:       string
    /// glibc_version: the glibc the sysroot's libc is (its "floor"), "" for
    /// any other C library. A host shared library that needs a newer
    /// GLIBC_ symbol version raises what the program needs to run.
    pub var glibc_version: string
    pub var sysroot:       string = "."
    pub var resource_dir:  string
    pub var rtlib:         string
    pub var unwindlib:     string
    pub var linker:        string
    pub var has_libcxx:    bool   = false
    pub var is_static:     bool   = false ///< `static` in the file

    pub var include_dirs: [string]
    pub var lib_dirs:     [string]
    pub var crt_startup:  [string]
    pub var crt_end:      [string]
    pub var libc_link:    [string]
    pub var libcxx_link:  [string]
    pub var cc_isolation: [string]
    pub var cc_defines:   [string] ///< -D names the prebuilt libc++ was built with
    /// clang driver words every C/C++ input compiled for this root needs
    /// (-fwasm-exceptions for a root whose libc++ throws as Wasm EH). The
    /// compiler places them before the user's own flags, so a later
    /// conflicting user flag wins where clang takes the last one.
    pub var extra_cflags: [string]

    /// The manifest's name inside a sysroot: what marks a directory as one.
    pub static fn file_name() -> string {
        return "SYSROOT.toml"
    }

    /// The `llvm_version` a root this toolchain writes records: the LLVM it
    /// is built against (llvm-config.h), so no copy of the number can lag
    /// a toolchain bump. The share tree's templates spell it in
    /// Scripts/sysroot/inputs.py; Tests/cli/sysroot/llvm_version_drift.k
    /// holds the two together.
    pub static fn toolchain_llvm_version() -> string {
        return string(
            unsafe ((kairo::llvm_version_string() as unsafe *const u8) as *const u8),
        )
    }

    pub static fn load(const path: string, @inout out: SysrootManifest) -> bool {
        out      = SysrootManifest()
        out.path = path.copy()
        out.dir  = LinkFS::parent(path)

        var text = ""
        if !LinkFS::read(path, &text) {
            out.error = "cannot read the file"
            return false
        }

        var toml = TomlLite(text)
        var key  = ""
        var val  = TomlValue{}
        while toml.next(&key, &val) {
            if !out._set(key, &val) {
                return false
            }
        }

        if !toml.error.is_empty() {
            out.error = toml.error.copy()
            return false
        }

        if out.triple.is_empty() {
            out.error = "no triple key: a sysroot manifest must name its target"
            return false
        }

        // a root's prebuilt libc++, libunwind and compiler-rt builtins come from
        // the LLVM it records; from another major they link without a word and
        // compute garbage (f128 libcalls on windows-gnu). a root that records
        // none is the user's own and is taken as is
        var want = SysrootManifest::toolchain_llvm_version()
        if !out.llvm_version.is_empty()
            && SysrootManifest::_major(out.llvm_version) != SysrootManifest::_major(
                want,
            ) {
            out.error = f"llvm_version {out.llvm_version} does not match this toolchain's LLVM {want}: the sysroot's runtimes were built by another LLVM; rebuild it with `ksys build {out.triple} --out <dir>`"
            return false
        }

        return true
    }

    // "23.1.6" -> "23"
    priv static fn _major(const v: string) -> string {
        return LinkText::slice(v, 0, LinkText::find(v, ".", 0))
    }

    priv fn _set(self, const key: string, @inout v: TomlValue) -> bool {
        if key == "triple" {
            return self._str(key, v, &self.triple)
        }

        if key == "clang_triple" {
            return self._str(key, v, &self.clang_triple)
        }

        if key == "llvm_version" {
            return self._str(key, v, &self.llvm_version)
        }

        if key == "family" {
            return self._str(key, v, &self.family)
        }

        if key == "glibc_version" {
            return self._str(key, v, &self.glibc_version)
        }

        if key == "sysroot" {
            return self._str(key, v, &self.sysroot)
        }

        if key == "resource_dir" {
            return self._str(key, v, &self.resource_dir)
        }

        if key == "rtlib" {
            return self._str(key, v, &self.rtlib)
        }

        if key == "unwindlib" {
            return self._str(key, v, &self.unwindlib)
        }

        if key == "linker" {
            return self._str(key, v, &self.linker)
        }

        if key == "has_libcxx" {
            return self._flag(key, v, &self.has_libcxx)
        }

        if key == "static" {
            return self._flag(key, v, &self.is_static)
        }

        if key == "include_dirs" {
            return self._list(key, &v, &self.include_dirs)
        }

        if key == "lib_dirs" {
            return self._list(key, &v, &self.lib_dirs)
        }

        if key == "crt_startup" {
            return self._list(key, &v, &self.crt_startup)
        }

        if key == "crt_end" {
            return self._list(key, &v, &self.crt_end)
        }

        if key == "libc_link" {
            return self._list(key, &v, &self.libc_link)
        }

        if key == "libcxx_link" {
            return self._list(key, &v, &self.libcxx_link)
        }

        if key == "cc_isolation" {
            return self._list(key, &v, &self.cc_isolation)
        }

        if key == "cc_defines" {
            return self._list(key, &v, &self.cc_defines)
        }

        if key == "extra_cflags" {
            return self._list(key, &v, &self.extra_cflags)
        }

        return true
    }

    priv fn _str(self, const key: string, const v: TomlValue, @inout dst: string) -> bool {
        if v.kind != 1 {
            self.error = f"{key} must be a string"
            return false
        }

        dst = v.text.copy()
        return true
    }

    priv fn _flag(self, const key: string, const v: TomlValue, @inout dst: bool) -> bool {
        if v.kind != 2 {
            self.error = f"{key} must be true or false"
            return false
        }

        dst = v.flag
        return true
    }

    priv fn _list(self, const key: string, @inout v: TomlValue, @inout dst: [string]) -> bool {
        if v.kind != 3 {
            self.error = f"{key} must be an array of strings"
            return false
        }

        dst.clear()
        for *s in v.list {
            dst.push(s->copy())
        }

        v.list.clear()
        return true
    }
}
