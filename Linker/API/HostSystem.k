/// --- The Kairo Project ----------------------------- API/HostSystem.k --- ///
///
///   What the build machine has: C library, system dirs, pkg-config.
///
///     A default build on a Linux host compiles against the bundled glibc
///     2.31 sysroot (the "floor") and only then searches the host's system
///     dirs, so a header or library the floor lacks (zlib.h, libcurl.so)
///     comes from the host while <stdio.h> and libc never do. A host shared
///     library was built against the host's own, newer glibc; after the link
///     its DT_VERNEED says which glibc the program now needs to run, which is
///     what lib_needs reads (a small in-process ELF reader: section
///     headers, .gnu.version_r, .dynamic).
///
///     Only what EXISTS is returned, deduplicated by real path: on a merged-
///     /usr host /lib, /lib64 and /usr/lib64 are all /usr/lib, and a
///     multiarch dir is a Debian-ism other distros do not have.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/StringRef.h"
ffi "c++" import "llvm/Support/Program.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"

import API::FS::LinkFS
import API::RunProgram::RunProgram
import API::Text::LinkText
import API::Toolchain::Toolchain
import Config::Target::ObjectFormat

/// What lib_needs found in one shared library.
pub struct HostLibNeeds {
    var ok:        bool     = false ///< an ELF shared object that could be read
    var soname:    string           ///< DT_SONAME, else the file's real basename
    var max_glibc: string           ///< highest GLIBC_<v> it needs, "" for none
    var needed:    [string]         ///< each DT_NEEDED
    var libcxx:    bool     = false ///< one of them is the shared libc++
}

/// Why `HostSystem::pkg_config` could not answer: pkg-config is missing or
/// failed. The message is complete; the caller prefixes the package's flag.
pub struct PkgConfigError {
    pub var message: string

    fn op panic(const self) -> string {
        return self.message.copy()
    }
}

pub class HostSystem {
    /// # The host's C library

    /// "glibc", "musl" or "" for the Linux host's C library, by its dynamic
    /// loader: the compiler's own process triple is fixed when it is built
    /// and says nothing about the machine it runs on. glibc wins when both
    /// are installed (a glibc distro with musl-gcc beside it). `arch` is
    /// Toolchain's canonical spelling, `hf` whether 32-bit ARM is hard-float.
    pub static fn host_libc(const arch: string, hf: bool) -> string {
        var env_g = if (hf) => ("gnueabihf") else => "gnu"
        var env_m = if (hf) => ("musleabihf") else => "musl"
        var gl    = Toolchain::dynamic_linker_for(arch, "linux", env_g, "glibc")
        if !gl.is_empty() && LinkFS::exists(gl) {
            return "glibc"
        }

        var ml = Toolchain::dynamic_linker_for(arch, "linux", env_m, "musl")
        if !ml.is_empty() && LinkFS::exists(ml) {
            return "musl"
        }

        return ""
    }

    /// # System dirs, in clang's Linux order

    /// /usr/local/include, /usr/include/<multiarch>, /usr/include, under
    /// `root` ("" for the machine's own /, see EnvNames::kairo_host_root).
    pub static fn include_dirs(const root: string,
                               const arch: string,
                               const env:  string) -> [string] {
        var out:  [string]
        var seen: [string]
        var ma             = Toolchain::multiarch(arch, "linux", env)
        HostSystem::add_dir(&out, &seen, f"{root}/usr/local/include")
        if !ma.is_empty() {
            HostSystem::add_dir(&out, &seen, f"{root}/usr/include/{ma}")
        }

        HostSystem::add_dir(&out, &seen, f"{root}/usr/include")
        return out
    }

    /// /usr/local/lib, /usr/lib/<multiarch>, /usr/lib64, /usr/lib,
    /// /lib/<multiarch>, /lib64, /lib, then the newest GCC install dir,
    /// all under `root` as include_dirs. lib64 only for a 64-bit target: it
    /// is where Fedora and SUSE keep 64-bit libraries, and the wrong class
    /// for 32-bit ones. The GCC dir is the only place Debian and Ubuntu put
    /// the unversioned libatomic.so and libstdc++.so (the multiarch dir has
    /// just the .so.N), so -latomic fails without it; last, so it never
    /// shadows a library a system dir has.
    pub static fn lib_dirs(const root: string,
                           const arch: string,
                           const env:  string,
                           is64:       bool) -> [string] {
        var out:  [string]
        var seen: [string]
        var ma             = Toolchain::multiarch(arch, "linux", env)
        HostSystem::add_dir(&out, &seen, f"{root}/usr/local/lib")
        if !ma.is_empty() {
            HostSystem::add_dir(&out, &seen, f"{root}/usr/lib/{ma}")
        }

        if is64 {
            HostSystem::add_dir(&out, &seen, f"{root}/usr/lib64")
        }

        HostSystem::add_dir(&out, &seen, f"{root}/usr/lib")
        if !ma.is_empty() {
            HostSystem::add_dir(&out, &seen, f"{root}/lib/{ma}")
        }

        if is64 {
            HostSystem::add_dir(&out, &seen, f"{root}/lib64")
        }

        HostSystem::add_dir(&out, &seen, f"{root}/lib")

        var bases: [string]
        bases.push(f"{root}/usr")
        bases.push(if (root.is_empty()) => ("/") else => root.copy())
        HostSystem::add_dir(
            &out,
            &seen,
            Toolchain::find_gcc_dir(bases, arch, arch, env),
        )

        return out
    }

    /// Appends `d` to `out` when it is a directory whose real path is not
    /// in `seen` yet.
    pub static fn add_dir(@inout out: [string], @inout seen: [string], const d: string) {
        if d.is_empty() || !LinkFS::is_dir(d) {
            return
        }

        var r = LinkFS::real(d.copy())
        for *s in seen {
            if *s == r {
                return
            }
        }

        seen.push(r)
        out.push(d.copy())
    }

    /// An environment search-path list (CPATH, LIBRARY_PATH), split on ':'
    /// as clang's driver splits it: an empty element is the current
    /// directory. "" when unset.
    pub static fn env_list(const name: string) -> [string] {
        var out: [string]
        var v             = LinkFS::env(name)
        if v.is_empty() {
            return out
        }

        var b: usize = 0
        for var i: usize = 0; i <= v.size(); ++i {
            if i == v.size() || v.data()[i] == (':' as u8) {
                var part = LinkText::slice(v, b, i)
                if part.is_empty() {
                    part = "."
                }

                out.push(part)
                b = i + 1
            }
        }

        return out
    }

    /// # pkg-config

    /// `pkg-config --cflags --libs <name>`, split into words. The child gets
    /// this process's environment untouched: PKG_CONFIG_PATH,
    /// PKG_CONFIG_LIBDIR and PKG_CONFIG_SYSROOT_DIR are pkg-config's to read.
    /// $PKG_CONFIG names the program, as for autotools and meson.
    ///
    /// \panic PkgConfigError: no pkg-config, or it failed (an unknown
    ///        package; its own first line of stderr is appended). A user
    ///        error the caller reports, so a panic and not an ICE; `words`
    ///        is untouched then.
    pub static fn pkg_config(const name: string, @inout words: [string]) panic(PkgConfigError) {
        var prog_name = LinkFS::env("PKG_CONFIG")
        if prog_name.is_empty() {
            prog_name = "pkg-config"
        }

        var prog = prog_name.copy()
        if !LinkText::contains(prog_name, "/") {
            var found = llvm::sys::findProgramByName(kairo::sref(prog_name))
            if found.getError().value() != 0 {
                panic PkgConfigError { message: f"{prog_name} was not found on PATH" }
            }

            prog = string::from_bytes_unchecked(
                unsafe ((found.get().data() as unsafe *const u8) as *const u8),
                found.get().size(),
            )
        } else if !LinkFS::is_file(prog_name) {
            panic PkgConfigError { message: f"{prog_name} does not exist" }
        }

        var out_path = LinkFS::temp_file("kairo-pkgconfig-out", "txt")
        var err_path = LinkFS::temp_file("kairo-pkgconfig-err", "txt")
        finally {
            if !out_path.is_empty() {
                LinkFS::remove(out_path)
            }

            if !err_path.is_empty() {
                LinkFS::remove(err_path)
            }
        }

        if out_path.is_empty() || err_path.is_empty() {
            panic PkgConfigError {
                message: "cannot create a temporary file for pkg-config's output",
            }
        }

        var args: [string]
        args.push(prog.copy())
        args.push("--cflags")
        args.push("--libs")
        args.push(name.copy())

        var res = RunProgram::run(args, out_path, err_path, 0)
        if res.failed {
            panic PkgConfigError { message: f"cannot run {prog}: {res.error}" }
        }

        var rc   = res.rc
        var text = ""
        if rc != 0 {
            LinkFS::read(err_path, &text)
            var lines = LinkText::split_lines(text.copy())
            var why   = ""
            for *l in lines {
                var t = LinkText::trim(*l)
                if !t.is_empty() {
                    why = t.copy()
                    break
                }
            }

            var msg = f"pkg-config does not know the package '{name}\x27"
            if !why.is_empty() {
                msg = msg.copy() + f" ({why})"
            }

            panic PkgConfigError { message: msg.copy() }
        }

        LinkFS::read(out_path, &text)
        words = HostSystem::split_words(text.copy())
    }

    /// Shell-style words: whitespace separates, a backslash escapes the next
    /// character (pkg-config's spelling of a space in a path), and single or
    /// double quotes group.
    pub static fn split_words(text: string) -> [string] {
        var out:     [string]
        var cur               = ""
        var have              = false
        var in_quote          = false
        var quote             = (' ' as u8)
        var i:       usize    = 0
        var run:     usize    = 0           ///< the first byte of `text` not yet in `cur`
        while i < text.size() {
            var c = text.data()[i]
            if in_quote {
                if c == quote {
                    cur += text[run..i]
                    run      = i + 1
                    in_quote = false
                }

                i += 1
                continue
            }

            // The escaped byte starts the next run; every cut is at an ASCII
            // byte, so a run never splits a character.
            if c == ('\\' as u8) && i + 1 < text.size() {
                cur += text[run..i]
                run  = i + 1
                have = true
                i += 2
                continue
            }

            var code = ((c) as u32)
            if code == ('"' as u32) || code == ('\'' as u32) {
                cur += text[run..i]
                run      = i + 1
                quote    = c
                in_quote = true
                have     = true
                i += 1
                continue
            }

            if c == (' ' as u8) || c == ('\t' as u8) || c == ('\n' as u8) || c == ('\r' as u8) {
                cur += text[run..i]
                if have {
                    out.push(cur)
                }

                cur  = ""
                have = false
                run  = i + 1
                i += 1
                continue
            }

            have = true
            i += 1
        }

        cur += text[run..]
        if have {
            out.push(cur)
        }

        return out
    }

    /// # Library resolution

    /// The files lld opens for `words`, what a flavour writes for a link's
    /// -l options, with `dirs` its search path. `stat` is whether lld passes
    /// over shared libraries at the first word. A library that is not found
    /// is left out, and `all` is false then.
    pub static fn find_libs(const words: [string],
                            const dirs:  [string],
                            stat:        bool,
                            const tc:    Toolchain,
                            @inout all:  bool) -> [string] {
        var search: [string]
        for const *d in dirs {
            search.push(HostSystem::search_dir(*d, tc))
        }

        // lld-link looks for any file it is given, the MinGW driver's too, in
        // the working directory and then in the search path
        var inputs: [string] = [""]
        if tc.format == ObjectFormat::Coff {
            for const *d in search {
                inputs.push(d->copy())
            }
        }

        var found:        [string]
        var only_archives          = stat
        for const *w in words {
            if *w == "-Bstatic" || *w == "-Bdynamic" {
                only_archives = *w == "-Bstatic"
                continue
            }

            // where the name of a -l starts
            var at: usize = 0
            if LinkText::starts_with(w->copy(), "-weak-l") {
                at = 7
            } else if LinkText::starts_with(w->copy(), "-l") {
                at = 2
            }

            var p = ""
            if at == 0 {
                p = HostSystem::_first_file(inputs, [w->copy()])
            } else {
                var name  = LinkText::slice(*w, at, w->size())
                var files = HostSystem::_lib_files(name, only_archives, tc)
                p = HostSystem::_first_file(search, files)
            }

            // a word that is no option names a file on lld-link's line too
            var file = tc.format == ObjectFormat::Coff
                && !LinkText::starts_with(w->copy(), "-")
                && !LinkText::starts_with(w->copy(), "/")
            if !p.is_empty() {
                found.push(p)
            } else if at != 0 || file {
                all = false
            }
        }

        return found
    }

    /// The first of `files` in the first of `dirs` that has one; "" for none.
    priv static fn _first_file(const dirs: [string], const files: [string]) -> string {
        for const *d in dirs {
            for const *f in files {
                var p = LinkText::join(d->copy(), f->copy())
                if LinkFS::is_file(p) {
                    return p
                }
            }
        }

        return ""
    }

    /// The file ld64.lld opens for `name`, the install name of a library that the
    /// Mach-O library `from` re-exports; "" when it finds none. `dirs` are the
    /// link's library directories and `rpaths` those of `from` and the link.
    /// shortcut: a framework directory of the link (-F) and an
    /// @executable_path are not looked in; add them when a library needs one.
    pub static fn find_reexport(const name:   string,
                                const from:   string,
                                const dirs:   [string],
                                const rpaths: [string],
                                const tc:     Toolchain) -> string {
        var stem            = LinkFS::stem(name)
        var bases: [string]
        if !LinkText::contains(name, f"/{stem}.framework/") {
            for const *d in dirs {
                var base = LinkText::join(
                    HostSystem::search_dir(*d, tc),
                    stem.copy(),
                )

                for const *ext in [".tbd", ".dylib", ".so"] {
                    bases.push(base.copy() + *ext)
                }
            }
        }

        if LinkText::starts_with(name.copy(), "/") {
            var root = LinkText::strip_slash(tc.sysroot.copy())
            bases.push(if (root == "/") => (name.copy()) else => root + name)
        }

        var own  = LinkFS::parent(LinkFS::real(from.copy()))
        var here = "@loader_path/"
        if LinkText::starts_with(name.copy(), here.copy()) {
            bases.push(
                LinkText::join(
                    own.copy(),
                    LinkText::slice(name, here.size(), name.size()),
                ),
            )
        }

        var run = "@rpath/"
        if LinkText::starts_with(name.copy(), run.copy()) {
            for const *r in rpaths {
                var dir = r->copy()
                if LinkText::starts_with(dir.copy(), here.copy()) {
                    dir = LinkText::join(
                        own.copy(),
                        LinkText::slice(dir, here.size(), dir.size()),
                    )
                }

                bases.push(
                    LinkText::join(
                        dir,
                        LinkText::slice(name, run.size(), name.size()),
                    ),
                )
            }
        }

        bases.push(name.copy())
        for const *b in bases {
            // the library's stub stands ahead of it
            var stub = LinkText::join(
                LinkFS::parent(*b),
                LinkFS::stem(*b) + ".tbd",
            )

            for const *p in [stub, b->copy()] {
                if LinkFS::is_file(*p) {
                    return p->copy()
                }
            }
        }

        return ""
    }

    /// The directory lld searches for `-L <dir>`. ld.lld puts the --sysroot
    /// it is given in place of a leading `=`; ld64.lld takes an absolute
    /// directory from the SDK when the SDK has it.
    pub static fn search_dir(const dir: string, const tc: Toolchain) -> string {
        if tc.format == ObjectFormat::Elf && LinkText::starts_with(dir.copy(), "=") {
            var root = if (tc.pass_sysroot) => (tc.sysroot.copy()) else => ""
            return root + LinkText::slice(dir, 1, dir.size())
        }

        if tc.format == ObjectFormat::MachO && LinkText::starts_with(dir.copy(), "/") {
            var in_sdk = LinkText::strip_slash(tc.sysroot.copy()) + dir
            if LinkFS::is_dir(in_sdk) {
                return in_sdk
            }
        }

        return dir.copy()
    }

    /// What lld looks for in one directory for `-l<name>`, in its order; for
    /// a name that starts with `:`, the file so named.
    priv static fn _lib_files(const name:    string,
                              only_archives: bool,
                              const tc:      Toolchain) -> [string] {
        if LinkText::starts_with(name.copy(), ":") {
            return [LinkText::slice(name, 1, name.size())]
        }

        if tc.format == ObjectFormat::MachO {
            if LinkText::ends_with(name.copy(), ".o") {
                return [name.copy()]
            }

            return [f"lib{name}.tbd", f"lib{name}.dylib", f"lib{name}.so", f"lib{name}.a"]
        }

        if tc.format == ObjectFormat::Coff {
            if only_archives {
                return [f"lib{name}.a", f"{name}.lib"]
            }

            return [
                f"lib{name}.dll.a",
                f"{name}.dll.a",
                f"lib{name}.a",
                f"{name}.lib",
                f"lib{name}.dll",
                f"{name}.dll",
            ]
        }

        if only_archives {
            return [f"lib{name}.a"]
        }

        return [f"lib{name}.so", f"lib{name}.a"]
    }

    /// Whether `path` names a shared object: foo.so or foo.so.1.2.
    pub static fn is_shared(const path: string) -> bool {
        var base = LinkFS::filename(path)
        return LinkText::ends_with(base.copy(), ".so") || LinkText::contains(base, ".so.")
    }

    /// Whether `path` lies under directory `root` (both made real).
    static fn under(const path: string, const root: string) -> bool {
        if root.is_empty() || root == "/" {
            return false
        }

        var p = LinkFS::real(path.copy())
        var r = LinkText::strip_slash(LinkFS::real(root.copy()))
        return LinkText::starts_with(p.copy(), r.copy() + "/")
    }

    /// Whether `bytes` are printable ASCII and line breaks only, as a GNU ld
    /// script is; an ELF object or an ar archive is not.
    priv static fn _is_text(const bytes: [u8]) -> bool {
        if bytes.is_empty() {
            return false
        }

        for var i: usize = 0; i < bytes.size(); ++i {
            var c = bytes[i]
            if c >= (0x7f as u8) {
                return false
            }

            if c < (' ' as u8) && c != ('\n' as u8) && c != ('\t' as u8) && c != ('\r' as u8) {
                return false
            }
        }

        return true
    }

    /// Whether `c` ends a word of a GNU ld script.
    priv static fn _script_sep(c: u8) -> bool {
        return c == (' ' as u8)
            || c == ('\t' as u8)
            || c == ('\n' as u8)
            || c == ('\r' as u8)
            || c == (',' as u8)
            || c == ('(' as u8)
            || c == (')' as u8)
    }

    /// The file operands of the GROUP and INPUT commands of the GNU ld script
    /// at `path`, those of an AS_NEEDED list inside them included; /* */
    /// comments are skipped. None for a file that is no script.
    pub static fn script_operands(const path: string) -> [string] {
        // a script is a few hundred bytes of text; a library is neither and is
        // never read whole
        var bytes: [u8]
        if LinkFS::size(path) > 4096
            || !LinkFS::is_file(path)
            || !LinkFS::read_bytes(path, &bytes)
            || !HostSystem::_is_text(bytes) {
            return []
        }

        var text = ""
        if !LinkFS::read(path, &text) {
            return []
        }

        var toks: [string]
        var n              = text.size()
        var i:    usize    = 0
        while i < n {
            var c = text.data()[i]
            if c == ('/' as u8) && i + 1 < n && text.data()[i + 1] == ('*' as u8) {
                var e = LinkText::find(text, "*/", i + 2)
                i = if (e >= n) => (n) else => (e + 2)
                continue
            }

            if HostSystem::_script_sep(c) {
                if c == ('(' as u8) || c == (')' as u8) {
                    toks.push(LinkText::slice(text, i, i + 1))
                }

                i += 1
                continue
            }

            var b = i
            while i < n && !HostSystem::_script_sep(text.data()[i]) {
                i += 1
            }

            toks.push(LinkText::slice(text, b, i))
        }

        // operands sit between the "(" after GROUP or INPUT and its ")"
        var out:   [string]
        var depth: usize    = 0
        var k:     usize    = 0
        while k < toks.size() {
            if depth == 0 {
                if (toks[k] == "GROUP" || toks[k] == "INPUT")
                    && k + 1 < toks.size()
                    && toks[k + 1] == "(" {
                    depth = 1
                    k += 1
                }
            } else if toks[k] == "(" {
                depth += 1
            } else if toks[k] == ")" {
                depth -= 1
            } else if toks[k] != "AS_NEEDED" {
                out.push(toks[k].copy())
            }

            k += 1
        }

        return out
    }

    /// # DT_VERNEED

    /// The highest GLIBC_<version> `path` needs, its soname and the libraries it
    /// loads. A linker script (libc.so is one) or any non-ELF file comes back !ok; so does a
    /// truncated one, rather than reading past its end.
    static fn lib_needs(const path: string) -> HostLibNeeds {
        var r    = HostLibNeeds{}
        var real = LinkFS::real(path.copy())
        r.soname = LinkFS::filename(real)
        var d: [u8]
        if !LinkFS::read_bytes(real, &d) {
            return r
        }

        if d.size() < 64 {
            return r
        }

        if ((d[0]) as u32) != 127
            || d[1] != ('E' as u8)
            || d[2] != ('L' as u8)
            || d[3] != ('F' as u8) {
            return r
        }

        var cls = ((d[4]) as u32)
        var enc = ((d[5]) as u32)
        if cls != 1 && cls != 2 || enc != 1 && enc != 2 {
            return r
        }

        var w64 = cls == 2
        var be  = enc == 2

        var shoff: u64 = if (w64) => (HostSystem::_rd(d, 40, 8, be))
                         else => HostSystem::_rd(d, 32, 4, be)
        var shentsize: u64 = if (w64) => (HostSystem::_rd(d, 58, 2, be))
                             else => HostSystem::_rd(d, 46, 2, be)
        var shnum: u64 = if (w64) => (HostSystem::_rd(d, 60, 2, be))
                         else => HostSystem::_rd(d, 48, 2, be)
        var size = (d.size() as u64)
        if shoff == 0 || shentsize == 0 || shoff + shentsize * shnum > size {
            return r
        }

        r.ok = true

        for var i: u64 = 0; i < shnum; ++i {
            var sh = shoff + i * shentsize
            var ty = HostSystem::_rd(d, sh + 4, 4, be)
            var off: u64 = if (w64) => (HostSystem::_rd(d, sh + 24, 8, be))
                           else => HostSystem::_rd(d, sh + 16, 4, be)
            var len: u64 = if (w64) => (HostSystem::_rd(d, sh + 32, 8, be))
                           else => HostSystem::_rd(d, sh + 20, 4, be)
            var link: u64 = if (w64) => (HostSystem::_rd(d, sh + 40, 4, be))
                            else => HostSystem::_rd(d, sh + 24, 4, be)
            if off + len > size {
                continue
            }

            if link >= shnum {
                continue
            }

            var lsh = shoff + link * shentsize
            var str_off: u64 = if (w64) => (HostSystem::_rd(d, lsh + 24, 8, be))
                               else => HostSystem::_rd(d, lsh + 16, 4, be)
            var str_len: u64 = if (w64) => (HostSystem::_rd(d, lsh + 32, 8, be))
                               else => HostSystem::_rd(d, lsh + 20, 4, be)
            if str_off + str_len > size {
                continue
            }

            if ty == 1879048190 { // SHT_GNU_verneed (0x6ffffffe)
                var vn         = off
                var guard: u32 = 0
                while vn + 16 <= off + len && guard < 4096 {
                    guard += 1
                    var cnt  = HostSystem::_rd(d, vn + 2, 2, be)
                    var aux  = HostSystem::_rd(d, vn + 8, 4, be)
                    var next = HostSystem::_rd(d, vn + 12, 4, be)
                    var va   = vn + aux
                    for var k: u64 = 0; k < cnt && va + 16 <= off + len; ++k {
                        var nm = HostSystem::_cstr(
                            d,
                            str_off,
                            str_len,
                            HostSystem::_rd(d, va + 8, 4, be),
                        )

                        var v = HostSystem::glibc_version_of(nm.copy())
                        if !v.is_empty()
                            && (r.max_glibc.is_empty() || Toolchain::version_less(r.max_glibc, v)) {
                            r.max_glibc = v.copy()
                        }

                        var anext = HostSystem::_rd(d, va + 12, 4, be)
                        if anext == 0 {
                            break
                        }

                        va = va + anext
                    }

                    if next == 0 {
                        break
                    }

                    vn = vn + next
                }
            } else if ty == 6 { // SHT_DYNAMIC
                var esz: u64 = if (w64) => (16) else => 8
                var e        = off
                while e + esz <= off + len {
                    var tag = HostSystem::_rd(d, e, ((if (w64) => (8) else => 4) as u64), be)
                    if tag == 0 {
                        break
                    }

                    if tag == 1 || tag == 14 { // DT_NEEDED, DT_SONAME
                        var val = HostSystem::_rd(d, e + esz / 2, ((if (w64) => (8) else => 4) as u64), be)
                        var so = HostSystem::_cstr(d, str_off, str_len, val)
                        if tag == 1 {
                            r.libcxx = r.libcxx || LinkText::starts_with(so.copy(), "libc++.so")
                            r.needed.push(so)
                        } else if !so.is_empty() {
                            r.soname = so.copy()
                        }
                    }

                    e = e + esz
                }
            }
        }

        return r
    }

    /// "2.34" for "GLIBC_2.34"; "" for anything else (GLIBC_PRIVATE too).
    static fn glibc_version_of(name: string) -> string {
        if !LinkText::starts_with(name.copy(), "GLIBC_") {
            return ""
        }

        if name.size() < 7 {
            return ""
        }

        if name.data()[6] < ('0' as u8) || name.data()[6] > ('9' as u8) {
            return ""
        }

        return LinkText::slice(name, 6, name.size())
    }

    /// `n` bytes at `off` as an unsigned integer; 0 past the end.
    priv static fn _rd(const d: [u8], off: u64, n: u64, be: bool) -> u64 {
        if off + n > (d.size() as u64) {
            return 0
        }

        var v: u64 = 0
        for var i: u64 = 0; i < n; ++i {
            var idx: u64 = off + i
            if be {
                idx = off + (n - 1 - i)
            }

            var bv = ((d[idx as usize]) as u64)
            v = v | bv << 8 * i
        }

        return v
    }

    /// The NUL-terminated string at `idx` of the string table at
    /// [`base`, `base` + `len`); "" when out of range.
    priv static fn _cstr(const d: [u8], base: u64, len: u64, idx: u64) -> string {
        if idx >= len {
            return ""
        }

        var start = base + idx
        var p     = start
        var end   = base + len
        while p < end && ((d[p as usize]) as u32) != 0 {
            p += 1
        }

        // `d` is a file image, not text: copy the bytes, never a checked range.
        return string::from_bytes_unchecked(
            unsafe (((unwrap!(d.data()) as unsafe *const u8) + (start as usize)) as *const u8),
            (p - start) as usize,
        )
    }
}
