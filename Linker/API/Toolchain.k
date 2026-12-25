/// --- The Kairo Project ------------------------------ API/Toolchain.k --- ///
///
///   Toolchain: finds the libraries, crt objects and runtime a link needs.
///
///   This replaces what clang's driver reports through
///   `clang++ -###`. It reads the filesystem and the environment, nothing
///   else. What it cannot find is reported as a LinkMessage, never guessed.
///
///   \par Three sysroot shapes (ELF)
///     manifest  <sysroot>/SYSROOT.toml exists (ksys). The manifest is the
///               authority: lib dirs, crt objects, libc and libc++ link args,
///               runtime choice, static-only. lld gets --sysroot.
///     root      <sysroot>/usr/lib exists: a real root ("/", a chroot).
///               Searched as <root>/usr, then <root>.
///     prefix    anything else, e.g. --sysroot=/usr: the directory IS the
///               prefix. lld does NOT get --sysroot here. glibc's libc.so is
///               a linker script naming /usr/lib/libc.so.6, and lld re-roots
///               absolute script paths under --sysroot: /usr/usr/lib/...
///
///   \par Apple targets
///     Mach-O targets resolve against an SDK (style "sdk"), or a manifest
///     sysroot that wraps one. With no --sysroot, or "/", the SDK comes from
///     SDKROOT when it names the target's platform, then DEVELOPER_DIR, the
///     xcode-select link (/var/db/xcode_select_link), the Command Line Tools
///     and Xcode's default location. xcrun is never run: it is a process
///     spawn per link, and everything it reads is reachable from here.
///
///     The runtime is fixed. libSystem carries libc, libm, the unwinder and
///     its own copy of the builtins, so compiler-rt is linked when present
///     and its absence is not an error.
///
///     Deployment target: <PLATFORM>_DEPLOYMENT_TARGET, then the triple's OS
///     version, then the SDK version. The environment beats the triple
///     because the driver's default triple carries the host OS version,
///     which would make the variable dead for every host build.
///
///   \par Windows (COFF)
///     MinGW-w64 (<arch>-windows-gnu) links through lld's mingw driver,
///     MSVC (<arch>-windows-msvc) through lld-link. Any other Windows
///     environment is rejected. With a manifest the manifest is the
///     authority. Without one:
///       MinGW  the sysroot is searched for a mingw-w64 tree
///              (<sr>/<arch>-w64-mingw32, <sr>/usr/<arch>-w64-mingw32,
///              <sr>); a directory counts only if it holds crt2.o or
///              libmingw32.a, so --sysroot=/ never pulls in host ELF
///              libraries. GCC is looked for beside the tree.
///       MSVC   with no --sysroot, LIB (as vcvars sets it) is the search
///              path. With one, an xwin splat (crt/lib/<a>, sdk/lib/um/<a>,
///              sdk/lib/ucrt/<a>) or a Visual Studio / msvc-wine tree
///              (VC/Tools/MSVC/<v>/lib/<a>,
///              Windows Kits/10/Lib/<v>/{ucrt,um}/<a>),
///              newest version first. The SDK's mixed-case file names
///              (Kernel32.Lib) do not resolve on a case-sensitive file
///              system; xwin and msvc-wine lower-case them, a raw copy does
///              not. The runtime is vcruntime; --rtlib=compiler-rt adds
///              clang_rt.builtins on top.
///     compiler-rt is also searched in the sysroot's own library
///     directories, where llvm-mingw and ksys keep it.
///
///   \par WebAssembly
///     WASI preview 1 (wasm32-wasip1, wasm32-wasi), preview 2
///     (wasm32-wasip2, a component: Flavor/Wasm.k) and bare
///     (wasm32-unknown-unknown). emscripten owns its own link and is
///     rejected. A wasi-sdk sysroot keeps wasi-libc and libc++ in
///     <sr>/lib/<arch>-<os>[-<env>]; the builtins come from the resource
///     directory (lib/wasi or lib/<triple>) or the sysroot's library dirs.
///
///   \par Runtime choice (ELF)
///     --rtlib wins, then the manifest. With neither, a glibc target with a
///     GCC install found gets libgcc (what the host's own objects were built
///     against); everything else gets compiler-rt. --unwindlib follows the
///     same order and defaults to match rtlib.
///
///   \par libc++ outside the sysroot
///     A dev-tree or relocated toolchain keeps libc++ beside clang, not in
///     the sysroot: <resource-dir>/../.. . When it is not one of the system
///     library directories, it is searched first (as clang does) and, for
///     dynamic links, added as an rpath, because the loader will never
///     find it otherwise.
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
ffi "c++" import "llvm/TargetParser/Triple.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "vector"

import API::EnvNames::EnvNames
import API::FS::LinkFS
import API::LinkDiag::{
    LinkDiag,
    LinkMessage,
    LinkSeverity,
}
import API::SysrootManifest::SysrootManifest
import API::Text::LinkText
import Config::Linker::LinkerOptions
import Config::Target::{
    ObjectFormat,
    TargetOptions,
    object_format_name,
}
import std::env

pub class Toolchain {
    pub var ok:     bool         = false
    pub var format: ObjectFormat         ///< Elf | MachO | Coff | Wasm

    pub var triple: string        ///< effective, as the driver resolved it
    pub var arch:   string        ///< canonical: x86_64 i386 aarch64 arm riscv64 ...
    pub var os:     string        ///< as spelled: linux, freebsd14.1, macosx14.0, ...
    pub var env:    string        ///< gnu, musl, gnueabihf, simulator, "" ...
    pub var libc:   string        ///< glibc | musl | bsd | libsystem | mingw | msvc | wasi | ""
    pub var is64:   bool   = true

    pub var sysroot:      string
    pub var style:        string                  ///< manifest | root | prefix | sdk | msvc
    pub var pass_sysroot: bool            = false
    pub var has_manifest: bool            = false
    pub var manifest:     SysrootManifest
    pub var static_only:  bool            = false

    pub var lib_dirs:      [string] ///< system library search order
    pub var crt_dir:       string
    pub var gcc_dir:       string
    pub var toolchain_lib: string   ///< libc++ outside the system dirs, or ""
    /// The host's dirs, searched AFTER lib_dirs: LIBRARY_PATH, then the
    /// system defaults (TargetOptions::host_lib_dirs). Kept apart from
    /// lib_dirs so crt and libc lookups (find_lib_file) never take the
    /// host's crt1.o or libc.so over the sysroot's.
    pub var host_lib_dirs: [string]
    /// --native: the bundled sysroot whose libc++, libunwind and compiler-rt
    /// are linked by path (never by -L: its libc would win over the host's).
    pub var native_bundle: string

    pub var rtlib:     string ///< compiler-rt | libgcc | vcruntime
    pub var unwindlib: string ///< libunwind | libgcc | none | libsystem | seh
    pub var rt_dir:    string
    pub var rt_suffix: string ///< "" per-target layout, "-<arch>" old layout
    pub var builtins:  string
    /// The sanitizer runtime archives (LinkerOptions::sanitizers), in link
    /// order; empty when no sanitizer is on or the output is a shared library.
    pub var sanitizer_rt: [string]

    pub var emulation: string ///< ELF, MinGW (i386pep ...), Wasm (wasm32 | wasm64)
    /// WASI preview 2: the component linker and the wasm-ld it runs ("" when
    /// not found: the link, not the render, fails), where they were looked
    /// for, and the WIT dir that types a command's run export ("" without).
    pub var component_ld:      string
    pub var component_wasm_ld: string
    pub var component_where:   string
    pub var component_type:    string
    pub var dynamic_linker:    string ///< ELF

    pub var platform:    string ///< Mach-O: -platform_version name
    pub var darwin_arch: string ///< Mach-O: -arch spelling
    pub var min_version: string ///< Mach-O: deployment target
    pub var sdk_version: string ///< Mach-O: SDK the image was linked against

    priv var _real_dirs: [string] ///< lib_dirs, symlinks resolved, for dedup

    /// # Resolution

    /// Whether the link takes every library from its archive: --static, or a
    /// sysroot that has nothing else.
    pub fn links_static(const self, o: *LinkerOptions) -> bool {
        return o->static_link || self.static_only
    }

    pub fn resolve(self, t: *TargetOptions, o: *LinkerOptions, @inout msgs: [LinkMessage]) -> bool {
        var errs0 = LinkDiag::error_count(msgs)
        self.ok = false

        if !t->resolved {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Fatal,
                    "link: the target was never resolved; the driver fills TargetOptions before linking",
                ),
            )

            return false
        }

        var fmt = t->object_format_kind
        if fmt != ObjectFormat::Elf
            && fmt != ObjectFormat::MachO
            && fmt != ObjectFormat::Coff
            && fmt != ObjectFormat::Wasm {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Fatal,
                    f"linking {object_format_name(fmt)} output for {t->describe()} is not implemented; only ELF, Mach-O, COFF and Wasm targets link",
                ),
            )

            return false
        }

        self.format = fmt
        var darwin = fmt == ObjectFormat::MachO
        var coff   = fmt == ObjectFormat::Coff
        var wasm   = fmt == ObjectFormat::Wasm

        self.triple = t->effective_triple.copy()
        self.arch   = Toolchain::canon_arch(t->arch_name.copy())
        self.os     = t->os_name.copy()
        self.env    = t->env_name.copy()
        self.is64   = t->pointer_width == 0 || t->pointer_width == 64
        self.libc   = Toolchain::libc_of(self.os, self.env)
        // No OS, no dynamic loader: every ELF link for it is static.
        if fmt == ObjectFormat::Elf && !t->has_os {
            self.static_only = true
        }

        if t->host_mode == "native" {
            self.native_bundle = t->native_bundle.copy()
        }

        if Toolchain::is_uefi(self.triple) {
            return self._resolve_uefi(t, o, &msgs)
        }

        if darwin {
            self.libc     = "libsystem"
            self.platform = Toolchain::darwin_platform(self.os, self.env)
            self.darwin_arch = Toolchain::darwin_arch_of(
                t->arch_name.copy(),
                self.arch.copy(),
            )

            if self.platform.is_empty() {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Fatal,
                        f"{self.triple} is Mach-O but names no Apple platform this linker knows",
                    ),
                )

                return false
            }
        }

        if coff {
            if Toolchain::is_mingw(self.triple) {
                self.libc = "mingw"
            } else if Toolchain::is_msvc(self.triple) {
                self.libc = "msvc"
            } else {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Fatal,
                        f"{self.triple}: Windows targets link as MinGW-w64 (<arch>-windows-gnu) or MSVC (<arch>-windows-msvc), and this environment is neither",
                    ),
                )

                return false
            }
        }

        if wasm {
            if LinkText::starts_with(self.os.copy(), "emscripten") {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Fatal,
                        "emscripten links through emcc, which owns its JS glue and system libraries; target wasm32-wasip1",
                    ),
                )

                return false
            }

            self.libc = if (LinkText::starts_with(self.os.copy(), "wasi")) => ("wasi") else => ""
        }

        var sr = LinkText::strip_slash(t->sysroot.copy())
        // --macos-sdk names the SDK directly and beats --sysroot and the
        // bundled one: it is the more specific request, and -syslibroot must
        // agree with the SDK the version is read from.
        if darwin && !o->macos_sdk.is_empty() {
            if self.platform == "macos" {
                sr = LinkText::strip_slash(o->macos_sdk.copy())
            } else {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Warning,
                        f"--macos-sdk only selects a macOS SDK, and the target platform is {self.platform}; ignored",
                    ),
                )
            }
        }

        if darwin && (sr.is_empty() || sr == "/") {
            sr = Toolchain::find_sdk(self.platform)
            if sr.is_empty() {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Fatal,
                        f"no {self.platform} SDK found: install the Command Line Tools (xcode-select --install), set SDKROOT, or pass --sysroot",
                    ),
                )

                return false
            }
        }

        if sr.is_empty() {
            sr = "/"
        }

        self.sysroot = sr.copy()

        var mpath = LinkText::join(sr.copy(), SysrootManifest::file_name())
        if LinkFS::is_file(mpath) {
            if !SysrootManifest::load(mpath, &self.manifest) {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Fatal,
                        f"{mpath}: {self.manifest.error}",
                    ),
                )

                return false
            }

            self.has_manifest = true
            self._layout_manifest(&msgs)
        } else if darwin {
            self._layout_sdk(o->no_sysroot_files(), &msgs)
        } else if coff && self.libc == "mingw" {
            self._layout_mingw(t->arch_name, o->no_sysroot_files(), &msgs)
        } else if coff {
            self._layout_msvc(o->msvc_libs_optional(), &msgs)
        } else if wasm {
            self._layout_wasm(&msgs)
        } else {
            self._layout_host(t->arch_name)
        }

        if wasm && self.os == "wasip2" {
            self._component_tools()
        }

        self._pick_runtimes(o, &msgs)
        // A link with no default libs never links the builtins (-nostdlib, as
        // clang), so a missing one is no error there; still looked up, since
        // crt_object takes compiler-rt's crtbegin/crtend from rt_dir.
        var rt_optional = o->no_libs() || (self.libc == "msvc" && o->msvc_libs_optional())
        var rt_miss = if (rt_optional) => (LinkSeverity::Verbose) else => LinkSeverity::Error
        if darwin {
            self._find_darwin_rt(t, &msgs)
        } else if self.libc == "msvc" {
            if self.rtlib == "compiler-rt" {
                self._find_msvc_rt(t, rt_miss, &msgs)
            }
        } else if self.rtlib == "compiler-rt" {
            self._find_compiler_rt(t, rt_miss, &msgs)
        }

        if !o->sanitizers.is_empty() {
            self._find_sanitizer_rt(t, o, &msgs)
        }

        if self.native_bundle.is_empty() {
            self._find_toolchain_lib(t)
        }

        // After the sysroot's own dirs are known, so a host dir that IS one
        // of them (--native, where the sysroot is the host) is not searched
        // twice.
        for *d in t->env_lib_dirs {
            self._add_host_dir(*d)
        }

        for *d in t->host_lib_dirs {
            self._add_host_dir(*d)
        }

        if darwin {
            self._darwin_versions(o, &msgs)
        } else {
            self.emulation = o->emulation.copy()
            if self.emulation.is_empty() {
                if coff {
                    self.emulation = if (self.libc == "mingw") => (Toolchain::pe_emulation_for(
                                         self.arch,
                                     ))
                                     else => ""
                } else if wasm {
                    self.emulation = self.arch.copy()
                } else {
                    self.emulation = Toolchain::emulation_for(
                        self.arch,
                        self.os,
                        self.env,
                    )
                }
            }

            if coff && self.libc == "mingw" && self.emulation.is_empty() {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Error,
                        f"no PE emulation for {self.arch}; pass --emulation",
                    ),
                )
            }

            if !coff && !wasm {
                self.dynamic_linker = o->dynamic_linker.copy()
                if self.dynamic_linker.is_empty() {
                    self.dynamic_linker = Toolchain::dynamic_linker_for(
                        self.arch,
                        self.os,
                        self.env,
                        self.libc,
                    )
                }
            }
        }

        self.ok = LinkDiag::error_count(msgs) == errs0
        return self.ok
    }

    priv fn _layout_manifest(self, @inout msgs: [LinkMessage]) {
        var *m   = &self.manifest
        var root = m->dir.copy()
        if !m->sysroot.is_empty() && m->sysroot != "." {
            root = LinkText::join(m->dir.copy(), m->sysroot.copy())
        }

        self.sysroot      = LinkText::strip_slash(root.copy())
        self.style        = "manifest"
        self.pass_sysroot = true
        self.static_only  = m->is_static

        for *d in m->lib_dirs {
            self._add_dir(LinkText::join(self.sysroot.copy(), d->copy()))
        }

        if self.lib_dirs.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"{m->path}: none of its lib_dirs exists under {self.sysroot}",
                ),
            )
        }

        if !Toolchain::same_target(m->triple, self.triple) {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"the sysroot {self.sysroot} is for {m->triple}, but the target is {self.triple}",
                ),
            )
        }

        if !m->crt_startup.is_empty() {
            for *d in self.lib_dirs {
                if LinkFS::is_file(
                    LinkText::join(d->copy(), m->crt_startup[0].copy()),
                ) {
                    self.crt_dir = d->copy()
                    break
                }
            }
        }
    }

    /// An Apple SDK. lld searches <sdk>/usr/lib itself through -syslibroot;
    /// the directory is recorded so static archive lookups and --print-dirs
    /// see it. A link that reads nothing from the sysroot (`unused`) takes
    /// an SDK without usr/lib.
    priv fn _layout_sdk(self, unused: bool, @inout msgs: [LinkMessage]) {
        self.style        = "sdk"
        self.pass_sysroot = false
        if !LinkFS::is_dir(self.sysroot) {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"the SDK {self.sysroot} does not exist",
                ),
            )

            return
        }

        self._add_dir(LinkText::join(self.sysroot.copy(), "usr/lib"))
        if self.lib_dirs.is_empty() && !unused {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"{self.sysroot} is not an SDK: it has no usr/lib",
                ),
            )
        }
    }

    priv fn _layout_host(self, const spelled_arch: string) {
        var bases: [string]
        var usr             = LinkText::join(self.sysroot.copy(), "usr")
        if LinkFS::is_dir(LinkText::join(usr.copy(), "lib"))
            || LinkFS::is_dir(LinkText::join(usr.copy(), "lib64")) {
            self.style = "root"
            bases.push(usr.copy())
            bases.push(self.sysroot.copy())
            self.pass_sysroot = self.sysroot != "/"
        } else {
            self.style = "prefix"
            bases.push(self.sysroot.copy())
            self.pass_sysroot = false
        }

        var ma = Toolchain::multiarch(self.arch, self.os, self.env)
        for *b in bases {
            var lib = LinkText::join(b->copy(), "lib")
            if !ma.is_empty() {
                self._add_dir(LinkText::join(lib.copy(), ma.copy()))
            }

            if self.is64 {
                self._add_dir(LinkText::join(b->copy(), "lib64"))
                self._add_dir(lib)
            } else {
                // A 32-bit link on a 64-bit multilib host: lib/ is the wrong
                // class and lld would take the first libc it finds there.
                // lib32/ holds i386 beside x86_64, so x32 has its own.
                var l32 = LinkText::join(
                    b->copy(),
                    if (self.arch == "x86_64") => ("libx32") else => "lib32",
                )

                if LinkFS::is_dir(l32) {
                    self._add_dir(l32)
                } else {
                    self._add_dir(lib)
                }
            }
        }

        for *d in self.lib_dirs {
            if LinkFS::is_file(LinkText::join(d->copy(), "crt1.o"))
                || LinkFS::is_file(LinkText::join(d->copy(), "Scrt1.o")) {
                self.crt_dir = d->copy()
                break
            }
        }

        self.gcc_dir = Toolchain::find_gcc_dir(
            bases,
            spelled_arch,
            self.arch,
            self.env,
        )
    }

    /// A mingw-w64 install without a manifest: a distro's
    /// /usr/<arch>-w64-mingw32, or an llvm-mingw / MSYS2 root that keeps
    /// <arch>-w64-mingw32/ inside. A lib dir counts only if it holds the
    /// mingw runtime. A link that reads nothing from the sysroot (`unused`)
    /// needs no runtime.
    priv fn _layout_mingw(self,
                          const spelled_arch: string,
                          unused:             bool,
                          @inout msgs:        [LinkMessage]) {
        self.style        = "prefix"
        self.pass_sysroot = false

        var tris            = Toolchain::mingw_triples(spelled_arch, self.arch)
        var usr             = LinkText::join(self.sysroot.copy(), "usr")
        var bases: [string]
        for *tr in tris {
            bases.push(LinkText::join(self.sysroot.copy(), tr->copy()))
            bases.push(LinkText::join(usr.copy(), tr->copy()))
        }

        bases.push(self.sysroot.copy())

        for *b in bases {
            var lib = LinkText::join(b->copy(), "lib")
            if LinkFS::is_file(LinkText::join(lib.copy(), "crt2.o"))
                || LinkFS::is_file(LinkText::join(lib.copy(), "libmingw32.a")) {
                self._add_dir(lib)
            }
        }

        if self.lib_dirs.is_empty() && !unused {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"no mingw-w64 runtime (crt2.o, libmingw32.a) under {self.sysroot}; pass --sysroot naming a mingw-w64 install or a ksys sysroot",
                ),
            )

            return
        }

        for *d in self.lib_dirs {
            if LinkFS::is_file(LinkText::join(d->copy(), "crt2.o")) {
                self.crt_dir = d->copy()
                break
            }
        }

        // GCC sits beside the mingw tree, not in it:
        // /usr/lib/gcc/x86_64-w64-mingw32/<v> for --sysroot=/usr/x86_64-w64-mingw32.
        var groots: [string]
        groots.push(
            LinkText::join(LinkText::join(self.sysroot.copy(), "lib"), "gcc"),
        )

        groots.push(LinkText::join(LinkText::join(usr.copy(), "lib"), "gcc"))

        var up = LinkFS::parent(self.sysroot)
        if !up.is_empty() {
            groots.push(LinkText::join(LinkText::join(up.copy(), "lib"), "gcc"))
        }

        var best   = ""
        var best_v = ""
        for *g in groots {
            if LinkFS::is_dir(*g) {
                Toolchain::scan_gcc(*g, tris, "", &best, &best_v)
            }
        }

        self.gcc_dir = best.copy()
    }

    /// MSVC without a manifest. LIB first when no --sysroot was given
    /// (vcvars sets it); otherwise an xwin splat or a VS / msvc-wine tree
    /// under the sysroot. `optional`: a root without the CRT, UCRT or SDK
    /// libraries is no error (--freestanding).
    priv fn _layout_msvc(self, optional: bool, @inout msgs: [LinkMessage]) {
        self.style        = "msvc"
        self.pass_sysroot = false

        if self.sysroot == "/" {
            for *d in Toolchain::_split(LinkFS::env(EnvNames::lib()), ';' as u8) {
                if !d->is_empty() {
                    self._add_dir(LinkText::strip_slash(d->copy()))
                }
            }
        }

        if self.lib_dirs.is_empty() {
            var sr = self.sysroot.copy()
            var xw = Toolchain::xwin_arch_dir(self.arch.copy())
            var vs = Toolchain::msvc_arch_dir(self.arch.copy())

            self._add_dir(LinkText::join(sr.copy(), f"crt/lib/{xw}"))
            self._add_dir(LinkText::join(sr.copy(), f"sdk/lib/um/{xw}"))
            self._add_dir(LinkText::join(sr.copy(), f"sdk/lib/ucrt/{xw}"))

            var vcs: [string]
            vcs.push("VC/Tools/MSVC")
            vcs.push("vc/tools/msvc")
            for *vc in vcs {
                var root = LinkText::join(sr.copy(), vc->copy())
                var v    = Toolchain::newest_version(root)
                if !v.is_empty() {
                    self._add_dir(LinkText::join(root.copy(), f"{v}/lib/{vs}"))
                }
            }

            var kits: [string]
            kits.push("Windows Kits/10/Lib")
            kits.push("kits/10/Lib")
            kits.push("kits/10/lib")
            for *k in kits {
                var root = LinkText::join(sr.copy(), k->copy())
                var v    = Toolchain::newest_version(root)
                if v.is_empty() {
                    continue
                }

                self._add_dir(LinkText::join(root.copy(), f"{v}/ucrt/{vs}"))
                self._add_dir(LinkText::join(root.copy(), f"{v}/um/{vs}"))
            }
        }

        var missing = ""
        if self.find_lib_file("libcmt.lib").is_empty()
            && self.find_lib_file("msvcrt.lib").is_empty() {
            missing += " the MSVC CRT (libcmt.lib),"
        }

        if self.find_lib_file("libucrt.lib").is_empty()
            && self.find_lib_file("ucrt.lib").is_empty() {
            missing += " the UCRT (libucrt.lib),"
        }

        if self.find_lib_file("kernel32.lib").is_empty() {
            missing += " the Windows SDK (kernel32.lib),"
        }

        if !missing.is_empty() && !optional {
            var _where = if (self.sysroot == "/") => ("LIB and ") else => ""
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"MSVC libraries not found:{LinkText::slice(missing, 0, missing.size() - 1)}; searched {_where}{self.sysroot}. Pass --sysroot naming an xwin splat, a msvc-wine install, or a ksys sysroot",
                ),
            )
        }
    }

    /// The tools a WASI preview 2 link runs (Flavor/Wasm.k renders them).
    priv fn _component_tools(self) {
        self.component_ld      = Toolchain::component_linker()
        self.component_wasm_ld = LinkFS::find_tool("wasm-ld")
        self.component_where   = Toolchain::component_linker_where()
        var world = self.find_lib_file("wit/command.wit")
        if !world.is_empty() {
            self.component_type = LinkFS::parent(world)
        }
    }

    /// wasm-component-ld: $KAIRO_WASM_COMPONENT_LD when it names a file,
    /// else beside the running binary, else on PATH. "" when none has it.
    /// One lookup for the link and for ksys's validation.
    pub static fn component_linker() -> string {
        var named = LinkFS::env(EnvNames::wasm_component_ld())
        if !named.is_empty() && LinkFS::is_file(named) {
            return named
        }

        return LinkFS::find_tool("wasm-component-ld")
    }

    /// Where component_linker looked, for the error when it found nothing.
    pub static fn component_linker_where() -> string {
        var dir  = LinkFS::parent(env::exe_path())
        var path = LinkFS::env("PATH")
        return f"${EnvNames::wasm_component_ld()} (unset or not a file), {dir}, or PATH ({path})"
    }

    /// wasi-sdk layout: <sr>/lib/<arch>-<os>[-<env>]. wasip1 and the older
    /// wasi spelling find each other. A bare target has nothing to search.
    priv fn _layout_wasm(self, @inout msgs: [LinkMessage]) {
        self.style        = "prefix"
        self.pass_sysroot = false
        if self.libc.is_empty() {
            return
        }

        var env = if (self.env.is_empty()) => ("") else => f"-{self.env}"
        var lib = LinkText::join(self.sysroot.copy(), "lib")
        self._add_dir(LinkText::join(lib.copy(), f"{self.arch}-{self.os}{env}"))
        if self.os == "wasip1" {
            self._add_dir(LinkText::join(lib.copy(), f"{self.arch}-wasi{env}"))
        }

        if self.os == "wasi" {
            self._add_dir(
                LinkText::join(lib.copy(), f"{self.arch}-wasip1{env}"),
            )
        }

        if LinkFS::is_file(LinkText::join(lib.copy(), "crt1.o"))
            || LinkFS::is_file(LinkText::join(lib.copy(), "crt1-command.o")) {
            self._add_dir(lib)
        }

        if self.lib_dirs.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"no wasi-libc under {lib}/{self.arch}-{self.os}{env}; pass --sysroot naming a wasi-sdk sysroot (share/wasi-sysroot) or a ksys sysroot",
                ),
            )

            return
        }

        for *d in self.lib_dirs {
            if LinkFS::is_file(LinkText::join(d->copy(), "crt1-command.o"))
                || LinkFS::is_file(LinkText::join(d->copy(), "crt1.o")) {
                self.crt_dir = d->copy()
                break
            }
        }
    }

    priv fn _pick_runtimes(self, o: *LinkerOptions, @inout msgs: [LinkMessage]) {
        if self.format == ObjectFormat::MachO {
            if !o->rtlib.is_empty() && o->rtlib != "compiler-rt" {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Error,
                        f"--rtlib={o->rtlib}: Apple targets only use compiler-rt",
                    ),
                )
            }

            if !o->unwindlib.is_empty() && o->unwindlib != "libunwind" && o->unwindlib != "none" {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Error,
                        f"--unwindlib={o->unwindlib}: Apple targets unwind through libSystem",
                    ),
                )
            }

            self.rtlib     = "compiler-rt"
            self.unwindlib = "libsystem"
            return
        }

        if self.libc == "msvc" {
            var rt = o->rtlib.copy()
            if rt.is_empty() && self.has_manifest {
                rt = self.manifest.rtlib.copy()
            }

            if rt.is_empty() {
                rt = "vcruntime"
            }

            if rt != "vcruntime" && rt != "compiler-rt" {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Error,
                        f"--rtlib={rt}: MSVC targets use vcruntime, optionally with compiler-rt on top",
                    ),
                )
            }

            if !o->unwindlib.is_empty() && o->unwindlib != "none" {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Error,
                        f"--unwindlib={o->unwindlib}: MSVC targets unwind through SEH and vcruntime",
                    ),
                )
            }

            self.rtlib     = rt.copy()
            self.unwindlib = "seh"
            return
        }

        if self.format == ObjectFormat::Wasm {
            var rt = o->rtlib.copy()
            if rt.is_empty() && self.has_manifest {
                rt = self.manifest.rtlib.copy()
            }

            if rt.is_empty() {
                rt = "compiler-rt"
            }

            if rt != "compiler-rt" {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Error,
                        f"--rtlib={rt}: wasm targets only use compiler-rt",
                    ),
                )
            }

            var uw = o->unwindlib.copy()
            if uw.is_empty() && self.has_manifest {
                uw = self.manifest.unwindlib.copy()
            }

            if uw.is_empty() {
                uw = "none"
            }

            if uw != "none" && uw != "libunwind" {
                msgs.push(
                    LinkDiag::make(
                        LinkSeverity::Error,
                        f"--unwindlib={uw}: wasm targets take libunwind (for -fwasm-exceptions) or none",
                    ),
                )
            }

            self.rtlib     = rt.copy()
            self.unwindlib = uw.copy()
            return
        }

        var rt = o->rtlib.copy()
        if rt.is_empty() && self.has_manifest {
            rt = self.manifest.rtlib.copy()
        }

        // --native keeps the bundled compiler-rt over the host's libgcc: the
        // bundled libc++ and libunwind were built against it.
        if rt.is_empty() && !self.native_bundle.is_empty() {
            rt = "compiler-rt"
        }

        if rt.is_empty() {
            rt = if ((self.libc == "glibc" || self.libc == "mingw")
                     && !self.gcc_dir.is_empty()) => ("libgcc")
                 else => "compiler-rt"
        }

        if rt != "libgcc" && rt != "compiler-rt" {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"unknown --rtlib value {rt}; expected compiler-rt or libgcc",
                ),
            )
        }

        if rt == "libgcc" && self.gcc_dir.is_empty() && !self.has_manifest {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"--rtlib=libgcc, but no GCC installation was found under {self.sysroot}",
                ),
            )
        }

        self.rtlib = rt.copy()

        var uw = o->unwindlib.copy()
        if uw.is_empty() && self.has_manifest {
            uw = self.manifest.unwindlib.copy()
        }

        if uw.is_empty() {
            uw = if (rt == "libgcc") => ("libgcc") else => "libunwind"
        }

        if uw != "libunwind" && uw != "libgcc" && uw != "none" {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"unknown --unwindlib value {uw}; expected libunwind, libgcc or none",
                ),
            )
        }

        self.unwindlib = uw.copy()
    }

    priv fn _rt_roots(self, t: *TargetOptions) -> [string] {
        var roots: [string]
        if !self.native_bundle.is_empty() {
            roots.push(LinkText::join(self.native_bundle.copy(), "compiler-rt"))
        }

        if self.has_manifest && !self.manifest.resource_dir.is_empty() {
            roots.push(
                LinkText::join(
                    self.sysroot.copy(),
                    self.manifest.resource_dir.copy(),
                ),
            )
        }

        if !t->resource_dir.is_empty() {
            roots.push(LinkText::strip_slash(t->resource_dir.copy()))
        }

        return roots
    }

    /// `miss`: the severity of not finding them (Error unless the link takes
    /// no default libs).
    priv fn _find_compiler_rt(self,
                              t:           *TargetOptions,
                              miss:        LinkSeverity,
                              @inout msgs: [LinkMessage]) {
        var roots  = self._rt_roots(t)
        var tris   = self._rt_triples(t)
        var osdir  = Toolchain::os_dir(self.os)
        var rtarch = self.arch.copy()
        if self.arch == "arm" && LinkText::contains(self.env, "hf") {
            rtarch = "armhf"
        }

        var looked = ""
        for *root in roots {
            var lib = LinkText::join(root->copy(), "lib")
            for *tr in tris {
                var d = LinkText::join(lib.copy(), tr->copy())
                if self._try_rt(d, "") {
                    return
                }

                looked += f"\n  {d}"
            }

            if !osdir.is_empty() {
                var d = LinkText::join(lib.copy(), osdir.copy())
                if self._try_rt(d, f"-{rtarch}") {
                    return
                }

                looked += f"\n  {d}"
            }

            if self._try_rt(lib, "") {
                return
            }

            looked += f"\n  {lib}"
        }

        // llvm-mingw and ksys keep the builtins beside the CRT, old -<arch> layout.
        if self.format == ObjectFormat::Coff || self.format == ObjectFormat::Wasm {
            for *d in self.lib_dirs {
                if self._try_rt(*d, f"-{rtarch}") {
                    return
                }

                if self._try_rt(*d, "") {
                    return
                }

                looked += f"\n  {*d}"
            }
        }

        if looked.is_empty() {
            looked = "\n  (nowhere: pass --resource-dir, or give the sysroot manifest a resource_dir)"
        }

        msgs.push(
            LinkDiag::make(
                miss,
                f"compiler-rt builtins for {self.triple} not found; looked in:{looked}",
            ),
        )
    }

    /// <resource>/lib/darwin/libclang_rt.<os>.a, the only layout Apple
    /// compiler-rt uses. Missing is not an error: libSystem carries the
    /// builtins.
    priv fn _find_darwin_rt(self, t: *TargetOptions, @inout msgs: [LinkMessage]) {
        var name = f"libclang_rt.{Toolchain::darwin_rt_os(self.platform.copy())}.a"
        for *root in self._rt_roots(t) {
            var d = LinkText::join(
                LinkText::join(root->copy(), "lib"),
                "darwin",
            )

            var a = LinkText::join(d.copy(), name.copy())
            if LinkFS::is_file(a) {
                self.rt_dir   = d.copy()
                self.builtins = a.copy()
                return
            }
        }

        msgs.push(
            LinkDiag::make(
                LinkSeverity::Verbose,
                f"{name} not found under the resource directory; the builtins come from libSystem",
            ),
        )
    }

    /// clang_rt.builtins for MSVC: <resource>/lib/<triple>/clang_rt.builtins.lib,
    /// then the old <resource>/lib/windows/clang_rt.builtins-<arch>.lib.
    /// `miss` as for _find_compiler_rt.
    priv fn _find_msvc_rt(self, t: *TargetOptions, miss: LinkSeverity, @inout msgs: [LinkMessage]) {
        var looked = ""
        for *root in self._rt_roots(t) {
            var lib = LinkText::join(root->copy(), "lib")
            for *tr in self._rt_triples(t) {
                var a = LinkText::join(
                    LinkText::join(lib.copy(), tr->copy()),
                    "clang_rt.builtins.lib",
                )

                if LinkFS::is_file(a) {
                    self.rt_dir   = LinkFS::parent(a)
                    self.builtins = a.copy()
                    return
                }

                looked += f"\n  {a}"
            }

            var w = LinkText::join(
                LinkText::join(lib.copy(), "windows"),
                f"clang_rt.builtins-{self.arch}.lib",
            )

            if LinkFS::is_file(w) {
                self.rt_dir    = LinkFS::parent(w)
                self.rt_suffix = f"-{self.arch}"
                self.builtins  = w.copy()
                return
            }

            looked += f"\n  {w}"
        }

        for *d in self.lib_dirs {
            var a = LinkText::join(
                d->copy(),
                f"clang_rt.builtins-{self.arch}.lib",
            )

            if LinkFS::is_file(a) {
                self.rt_dir    = d->copy()
                self.rt_suffix = f"-{self.arch}"
                self.builtins  = a.copy()
                return
            }

            looked += f"\n  {a}"
        }

        if looked.is_empty() {
            looked = "\n  (nowhere: pass --resource-dir)"
        }

        msgs.push(
            LinkDiag::make(
                miss,
                f"--rtlib=compiler-rt: clang_rt.builtins for {self.triple} not found; looked for:{looked}",
            ),
        )
    }

    priv fn _try_rt(self, const dir: string, const suffix: string) -> bool {
        var a = LinkText::join(dir.copy(), f"libclang_rt.builtins{suffix}.a")
        if !LinkFS::is_file(a) {
            return false
        }

        self.rt_dir    = dir.copy()
        self.rt_suffix = suffix.copy()
        self.builtins  = a.copy()
        return true
    }

    /// The compiler-rt runtime of each sanitizer in `o`, the archives clang
    /// links into an executable for it: AddressSanitizer is asan_static (when
    /// the directory has one), asan and asan_cxx; ThreadSanitizer is tsan and
    /// tsan_cxx. All come from the first directory holding the main archive,
    /// by its per-target name (libclang_rt.asan.a) or the old one
    /// (libclang_rt.asan-<arch>.a). --sanitizer-runtime-dir is the only
    /// directory searched when given, so a missing runtime there is an error
    /// and not a silent pick from elsewhere; without it, the resource
    /// directories the builtins come from. A shared library links none: the
    /// executable that loads it carries the runtime.
    priv fn _find_sanitizer_rt(self,
                               t:           *TargetOptions,
                               o:           *LinkerOptions,
                               @inout msgs: [LinkMessage]) {
        if o->sanitizers.size() > 1 {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    "-fsanitize-address and -fsanitize-thread cannot be combined: their runtimes each take over the program's memory map",
                ),
            )

            return
        }

        var flag  = o->sanitizers[0].copy()
        var title = if (flag == "thread") => ("ThreadSanitizer") else => "AddressSanitizer"
        var main  = if (flag == "thread") => ("tsan") else => "asan"

        // compiler-rt builds these runtimes for glibc Linux, and neither
        // runs in a static executable: each needs the dynamic loader to
        // place its interceptors in front of libc.
        var linux = self.format == ObjectFormat::Elf
            && LinkText::starts_with(self.os.copy(), "linux")
        if !linux || self.libc != "glibc" {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"-fsanitize-{flag}: the {title} runtime needs a dynamically linked glibc Linux target, and {self.triple} is not one; pass --target=x86_64-linux-gnu (or another <arch>-linux-gnu)",
                ),
            )

            return
        }

        if self.links_static(o) {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"-fsanitize-{flag}: the {title} runtime cannot be linked into a static executable; drop --static",
                ),
            )

            return
        }

        if o->shared {
            return
        }

        var dirs: [string]
        if !o->sanitizer_runtime_dir.is_empty() {
            dirs.push(LinkText::strip_slash(o->sanitizer_runtime_dir.copy()))
        } else {
            var osdir = Toolchain::os_dir(self.os)
            for *root in self._rt_roots(t) {
                var lib = LinkText::join(root->copy(), "lib")
                for *tr in self._rt_triples(t) {
                    dirs.push(LinkText::join(lib.copy(), tr->copy()))
                }

                if !osdir.is_empty() {
                    dirs.push(LinkText::join(lib.copy(), osdir.copy()))
                }
            }
        }

        var looked = ""
        for *d in dirs {
            var sfx = ""
            if !LinkFS::is_file(
                LinkText::join(d->copy(), f"libclang_rt.{main}.a"),
            ) {
                sfx = f"-{self.arch}"
            }

            var a = LinkText::join(d->copy(), f"libclang_rt.{main}{sfx}.a")
            var c = LinkText::join(d->copy(), f"libclang_rt.{main}_cxx{sfx}.a")
            if LinkFS::is_file(a) && LinkFS::is_file(c) {
                var s = LinkText::join(
                    d->copy(),
                    f"libclang_rt.{main}_static{sfx}.a",
                )

                if main == "asan" && LinkFS::is_file(s) {
                    self.sanitizer_rt.push(s)
                }

                self.sanitizer_rt.push(a)
                self.sanitizer_rt.push(c)
                return
            }

            looked += f"\n  {*d}"
        }

        if looked.is_empty() {
            looked = "\n  (nowhere: no resource directory is known)"
        }

        msgs.push(
            LinkDiag::make(
                LinkSeverity::Error,
                f"-fsanitize-{flag}: the {title} runtime (libclang_rt.{main}.a and libclang_rt.{main}_cxx.a) for {self.triple} was not found; looked in:{looked}\n  the bundled toolchain ships no sanitizer runtimes: pass --sanitizer-runtime-dir naming a compiler-rt library directory of the same LLVM major version that holds them",
            ),
        )
    }

    priv fn _rt_triples(self, t: *TargetOptions) -> [string] {
        var out: [string]
        var env = if (t->env_name.is_empty()) => ("") else => f"-{t->env_name}"
        // A root ksys built names the dir itself (SysRoot.md 4.8:
        // compiler-rt/lib/<clang_triple>); the spellings below are guesses
        // for roots older than that key.
        if self.has_manifest && !self.manifest.clang_triple.is_empty() {
            Toolchain::_push_unique(&out, self.manifest.clang_triple)
        }

        Toolchain::_push_unique(&out, self.triple)
        if self.has_manifest {
            // Spelled and normalized: a manifest saying armv7-linux-musl
            // ships compiler-rt under armv7-unknown-linux-musl, and the
            // target (musleabihf) names neither.
            Toolchain::_push_unique(&out, self.manifest.triple)
            Toolchain::_push_unique(
                &out,
                string(
                    unsafe ((llvm::Triple::normalize(kairo::sref(self.manifest.triple)).c_str() as unsafe *const u8) as *const u8),
                ),
            )
        }

        Toolchain::_push_unique(
            &out,
            f"{t->arch_name}-unknown-{t->os_name}{env}",
        )

        Toolchain::_push_unique(&out, f"{t->arch_name}-{t->os_name}{env}")
        Toolchain::_push_unique(&out, f"{t->arch_name}-pc-{t->os_name}{env}")
        if self.format == ObjectFormat::Coff {
            Toolchain::_push_unique(&out, f"{t->arch_name}-w64-windows-gnu")
            Toolchain::_push_unique(&out, f"{t->arch_name}-w64-mingw32")
        }

        return out
    }

    priv fn _find_toolchain_lib(self, t: *TargetOptions) {
        if self.has_manifest || t->resource_dir.is_empty() {
            return
        }

        var base = LinkFS::parent(
            LinkFS::parent(LinkText::strip_slash(t->resource_dir.copy())),
        )

        if base.is_empty() {
            return
        }

        var cands: [string]
        for *tr in self._rt_triples(t) {
            cands.push(LinkText::join(base.copy(), tr->copy()))
        }

        // base is the host's own libc++; only a host-format link may take it.
        if self.format == ObjectFormat::Elf || self.format == ObjectFormat::MachO {
            cands.push(base.copy())
        }

        for *c in cands {
            if LinkFS::is_file(LinkText::join(c->copy(), "libc++.so"))
                || LinkFS::is_file(LinkText::join(c->copy(), "libc++.dylib"))
                || LinkFS::is_file(LinkText::join(c->copy(), "libc++.a"))
                || LinkFS::is_file(LinkText::join(c->copy(), "libc++.lib"))
                || LinkFS::is_file(LinkText::join(c->copy(), "c++.lib")) {
                if !self._has_dir(*c) {
                    self.toolchain_lib = c->copy()
                }

                return
            }
        }
    }

    /// Deployment target and SDK version for -platform_version.
    priv fn _darwin_versions(self, o: *LinkerOptions, @inout msgs: [LinkMessage]) {
        self.sdk_version = self._sdk_version()

        // Precedence: the flag, then the environment variable, then the
        // triple's version, then the SDK. The flag is the most explicit and
        // must not be overridden by an ambient MACOSX_DEPLOYMENT_TARGET.
        var flag      = ""
        var flag_name = ""
        if self.platform == "macos" {
            flag      = o->macos_version_min.copy()
            flag_name = "--macos-version-min"
        } else if LinkText::starts_with(self.platform.copy(), "ios") {
            flag      = o->ios_version_min.copy()
            flag_name = "--ios-version-min"
        }

        if !o->macos_version_min.is_empty() && self.platform != "macos" {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Warning,
                    f"--macos-version-min only applies to macOS targets, and the target platform is {self.platform}; ignored",
                ),
            )
        }

        if !o->ios_version_min.is_empty() && !LinkText::starts_with(self.platform.copy(), "ios") {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Warning,
                    f"--ios-version-min only applies to iOS targets, and the target platform is {self.platform}; ignored",
                ),
            )
        }

        if !flag.is_empty() && !Toolchain::is_version(flag.copy()) {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"{flag_name}={flag}: expected a version like 14.0 or 14.4.1",
                ),
            )

            return
        }

        var var_name = Toolchain::deployment_env(self.platform)
        var v        = flag.copy()
        if v.is_empty() {
            v = if (var_name.is_empty()) => ("") else => LinkFS::env(var_name)
        }

        if v.is_empty() {
            v = self._triple_version()
        }

        if v.is_empty() {
            v = self.sdk_version.copy()
        }

        if v.is_empty() {
            var how = if (var_name.is_empty()) => ("a versioned triple")
                      else => f"{var_name} or a versioned triple"
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Error,
                    f"cannot determine the {self.platform} deployment target; set {how}",
                ),
            )

            return
        }

        self.min_version = v.copy()

        if self.sdk_version.is_empty() {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Warning,
                    f"cannot read the SDK version of {self.sysroot}; recording {v}. System frameworks gate behavior on the linked SDK version",
                ),
            )

            self.sdk_version = v.copy()
        }
    }

    priv fn _triple_version(self) -> string {
        var tr = llvm::Triple(kairo::sref(self.triple))
        if tr.getOSVersion().getMajor() == 0 {
            return ""
        }

        if self.platform == "macos" {
            // darwinNN -> macOS version. LLVM owns the mapping.
            var v: llvm::VersionTuple
            if !tr.getMacOSXVersion(&v) {
                return ""
            }

            return string(
                unsafe ((v.getAsString().c_str() as unsafe *const u8) as *const u8),
            )
        }

        return string(
            unsafe ((tr.getOSVersion().getAsString().c_str() as unsafe *const u8) as *const u8),
        )
    }

    /// SDKSettings.json's Version; else the version in the SDK's real name
    /// (MacOSX.sdk is a symlink to MacOSX14.4.sdk). "" when neither.
    priv fn _sdk_version(self) -> string {
        var text = ""
        if LinkFS::read(
            LinkText::join(self.sysroot.copy(), "SDKSettings.json"),
            &text,
        ) {
            var v = Toolchain::json_string(text.copy(), "Version")
            if !v.is_empty() {
                return v
            }
        }

        var name = LinkFS::filename(LinkFS::real(self.sysroot.copy()))
        if !LinkText::ends_with(name.copy(), ".sdk") {
            return ""
        }

        var e = name.size() - 4
        var b = e
        while b > 0
            && (name.data()[b - 1] >= ('0' as u8) && name.data()[b - 1] <= ('9' as u8)
                || name.data()[b - 1] == ('.' as u8)) {
            b -= 1
        }

        return LinkText::slice(name, b, e)
    }

    /// Newest GCC install dir (<base>/lib{,64}/gcc/<triple>/<v>, holding
    /// crtbegin.o) under any of `bases`, or "". Debian keeps the
    /// unversioned dev symlinks there (libatomic.so, libstdc++.so), the
    /// multiarch dir only has the .so.N.
    static fn find_gcc_dir(const bases:        [string],
                           const spelled_arch: string,
                           const arch:         string,
                           const env:          string) -> string {
        var best   = ""
        var best_v = ""
        var tris   = Toolchain::gcc_triples(spelled_arch, arch, env)
        var tris64 = Toolchain::gcc_triples("x86_64", "x86_64", env)

        var libnames: [string]
        libnames.push("lib")
        libnames.push("lib64")

        for const *b in bases {
            for *ln in libnames {
                var groot = LinkText::join(
                    LinkText::join(b->copy(), ln->copy()),
                    "gcc",
                )

                if !LinkFS::is_dir(groot) {
                    continue
                }

                Toolchain::scan_gcc(groot, tris, "", &best, &best_v)
                // i386 on an x86_64 host: the 64-bit GCC's 32/ multilib.
                if arch == "i386" {
                    Toolchain::scan_gcc(groot, tris64, "32", &best, &best_v)
                }
            }
        }

        return best
    }

    static fn scan_gcc(const groot:    string,
                       const tris:     [string],
                       const multilib: string,
                       @inout best:    string,
                       @inout best_v:  string) {
        for const *t in tris {
            var tdir = LinkText::join(groot.copy(), t->copy())
            if !LinkFS::is_dir(tdir) {
                continue
            }

            for *v in LinkFS::list_dir(tdir) {
                if v->is_empty() || v->data()[0] < ('0' as u8) || v->data()[0] > ('9' as u8) {
                    continue
                }

                var d = LinkText::join(tdir.copy(), v->copy())
                if !multilib.is_empty() {
                    d = LinkText::join(d.copy(), multilib.copy())
                }

                if !LinkFS::is_file(LinkText::join(d.copy(), "crtbegin.o")) {
                    continue
                }

                if best.is_empty() || Toolchain::version_less(best_v, *v) {
                    best   = d.copy()
                    best_v = v->copy()
                }
            }
        }
    }

    priv fn _add_dir(self, const d: string) {
        if !LinkFS::is_dir(d) {
            return
        }

        var r = LinkFS::real(d.copy())
        for *s in self._real_dirs {
            if *s == r {
                return
            }
        }

        self._real_dirs.push(r.copy())
        self.lib_dirs.push(d.copy())
    }

    /// A host dir, unless it is (by real path) already a lib_dir or a host
    /// dir.
    priv fn _add_host_dir(self, const d: string) {
        if !LinkFS::is_dir(d) {
            return
        }

        var r = LinkFS::real(d.copy())
        for *s in self._real_dirs {
            if *s == r {
                return
            }
        }

        self._real_dirs.push(r.copy())
        self.host_lib_dirs.push(d.copy())
    }

    priv fn _has_dir(self, const d: string) -> bool {
        var r = LinkFS::real(d.copy())
        for *s in self._real_dirs {
            if *s == r {
                return true
            }
        }

        return false
    }

    /// # Queries (valid after resolve)

    /// The library directories a link passes lld, first one first: the user's,
    /// a libc++'s outside the system, GCC's, the sysroot's. The host's come
    /// last, and on ELF alone: a library the sysroot has (libc, libm) is always
    /// the sysroot's. All of them stand ahead of a raw `-L` word.
    pub fn search_dirs(const self, o: *LinkerOptions) -> [string] {
        var dirs = o->lib_dirs.copy()
        if !self.toolchain_lib.is_empty() {
            dirs.push(self.toolchain_lib.copy())
        }

        if !self.gcc_dir.is_empty() {
            dirs.push(self.gcc_dir.copy())
        }

        // an SDK's are lld's own to add (own_dirs)
        if self.format != ObjectFormat::MachO || self.has_manifest {
            dirs.append(self.lib_dirs.copy())
        }

        if self.format == ObjectFormat::Elf {
            dirs.append(self.host_lib_dirs.copy())
        }

        return dirs
    }

    /// The directories lld searches by itself after every one it is given:
    /// ld64.lld those of the SDK, lld-link those of LIB, which it leaves out
    /// under the MinGW driver. ld.lld and wasm-ld have none.
    pub fn own_dirs(const self) -> [string] {
        if self.format == ObjectFormat::MachO {
            var root = LinkText::strip_slash(self.sysroot.copy())
            return [root.copy() + "/usr/lib", root + "/usr/local/lib"]
        }

        if self.format == ObjectFormat::Coff && self.libc != "mingw" {
            return Toolchain::_split(LinkFS::env(EnvNames::lib()), ';' as u8)
        }

        return []
    }

    /// `name` in the crt dir, then the library dirs. Absolute names are
    /// checked as given. "" when not found.
    fn find_lib_file(self, name: string) -> string {
        if LinkText::starts_with(name.copy(), "/") {
            return if (LinkFS::is_file(name)) => (name) else => ""
        }

        if !self.crt_dir.is_empty() {
            var p = LinkText::join(self.crt_dir.copy(), name.copy())
            if LinkFS::is_file(p) {
                return p
            }
        }

        for *d in self.lib_dirs {
            var p = LinkText::join(d->copy(), name.copy())
            if LinkFS::is_file(p) {
                return p
            }
        }

        return ""
    }

    /// crtbegin/crtend, clang's lookup order: compiler-rt's when that is the
    /// runtime and it exists, else GCC's, else the library dirs (the BSDs
    /// ship them in base). `variant` is "", "S" or "T". "" when none: a
    /// target without them links without them.
    fn crt_object(self, const stem: string, const variant: string) -> string {
        if self.rtlib == "compiler-rt" && !self.rt_dir.is_empty() {
            var p = LinkText::join(
                self.rt_dir.copy(),
                f"clang_rt.{stem}{self.rt_suffix}.o",
            )

            if LinkFS::is_file(p) {
                return p
            }
        }

        if !self.gcc_dir.is_empty() {
            var p = LinkText::join(self.gcc_dir.copy(), f"{stem}{variant}.o")
            if LinkFS::is_file(p) {
                return p
            }
        }

        return self.find_lib_file(f"{stem}{variant}.o")
    }

    /// --print-dirs.
    pub fn describe(self) -> [string] {
        var out: [string]
        out.push(f"target:          {self.triple}")
        out.push(f"sysroot:         {self.sysroot} ({self.style})")
        if self.has_manifest {
            out.push(f"manifest:        {self.manifest.path}")
        }

        if self.format == ObjectFormat::MachO {
            out.push(
                f"platform:        {self.platform} {self.min_version} (SDK {self.sdk_version})",
            )

            out.push(f"arch:            {self.darwin_arch}")
            out.push(f"rtlib:           {self.rtlib}")
            out.push(
                f"builtins:        {Toolchain::or_none(self.builtins.copy())}",
            )

            out.push(
                f"toolchain lib:   {Toolchain::or_none(self.toolchain_lib.copy())}",
            )
        } else if self.format == ObjectFormat::Coff {
            out.push(f"libc:            {self.libc}")
            out.push(f"rtlib:           {self.rtlib}")
            out.push(f"unwindlib:       {self.unwindlib}")
            out.push(
                f"builtins:        {Toolchain::or_none(self.builtins.copy())}",
            )

            out.push(
                f"gcc install:     {Toolchain::or_none(self.gcc_dir.copy())}",
            )

            out.push(
                f"crt dir:         {Toolchain::or_none(self.crt_dir.copy())}",
            )

            out.push(
                f"toolchain lib:   {Toolchain::or_none(self.toolchain_lib.copy())}",
            )

            if self.libc == "mingw" {
                out.push(
                    f"emulation:       {Toolchain::or_none(self.emulation.copy())}",
                )
            }
        } else if self.format == ObjectFormat::Wasm {
            out.push(f"libc:            {Toolchain::or_none(self.libc.copy())}")

            out.push(f"rtlib:           {self.rtlib}")
            out.push(f"unwindlib:       {self.unwindlib}")
            out.push(
                f"builtins:        {Toolchain::or_none(self.builtins.copy())}",
            )

            out.push(
                f"crt dir:         {Toolchain::or_none(self.crt_dir.copy())}",
            )

            out.push(
                f"toolchain lib:   {Toolchain::or_none(self.toolchain_lib.copy())}",
            )

            out.push(f"emulation:       {self.emulation}")
        } else {
            out.push(f"libc:            {Toolchain::or_none(self.libc.copy())}")

            out.push(f"rtlib:           {self.rtlib}")
            out.push(f"unwindlib:       {self.unwindlib}")
            out.push(
                f"builtins:        {Toolchain::or_none(self.builtins.copy())}",
            )

            out.push(
                f"gcc install:     {Toolchain::or_none(self.gcc_dir.copy())}",
            )

            out.push(
                f"crt dir:         {Toolchain::or_none(self.crt_dir.copy())}",
            )

            out.push(
                f"toolchain lib:   {Toolchain::or_none(self.toolchain_lib.copy())}",
            )

            out.push(
                f"emulation:       {Toolchain::or_none(self.emulation.copy())}",
            )

            out.push(
                f"dynamic linker:  {Toolchain::or_none(self.dynamic_linker.copy())}",
            )
        }

        if !self.native_bundle.is_empty() {
            out.push(f"native bundle:   {self.native_bundle}")
        }

        out.push("library search:")
        for *d in self.lib_dirs {
            out.push(f"  {*d}")
        }

        if !self.host_lib_dirs.is_empty() {
            out.push("host library search (after the sysroot):")
            for *d in self.host_lib_dirs {
                out.push(f"  {*d}")
            }
        }

        return out
    }

    /// # Target tables

    pub static fn canon_arch(a: string) -> string {
        if a == "amd64" {
            return "x86_64"
        }

        if a == "i486" || a == "i586" || a == "i686" {
            return "i386"
        }

        if a == "arm64" {
            return "aarch64"
        }

        if a == "ppc64le" {
            return "powerpc64le"
        }

        if a == "ppc64" {
            return "powerpc64"
        }

        if LinkText::starts_with(a.copy(), "armv") || LinkText::starts_with(a.copy(), "thumb") {
            return "arm"
        }

        return a
    }

    static fn libc_of(const os: string, const env: string) -> string {
        if LinkText::contains(env, "musl") {
            return "musl"
        }

        if LinkText::starts_with(os.copy(), "freebsd")
            || LinkText::starts_with(os.copy(), "netbsd")
            || LinkText::starts_with(os.copy(), "openbsd") {
            return "bsd"
        }

        if LinkText::starts_with(os.copy(), "linux") {
            return "glibc"
        }

        return ""
    }

    static fn os_dir(const os: string) -> string {
        if LinkText::starts_with(os.copy(), "linux") {
            return "linux"
        }

        if LinkText::starts_with(os.copy(), "freebsd") {
            return "freebsd"
        }

        if LinkText::starts_with(os.copy(), "netbsd") {
            return "netbsd"
        }

        if LinkText::starts_with(os.copy(), "openbsd") {
            return "openbsd"
        }

        if LinkText::starts_with(os.copy(), "windows")
            || LinkText::starts_with(os.copy(), "mingw") {
            return "windows"
        }

        if LinkText::starts_with(os.copy(), "wasi") {
            return "wasi"
        }

        return ""
    }

    /// Debian-style multiarch directory name, or "" off Linux.
    static fn multiarch(const a: string, const os: string, const env: string) -> string {
        if !LinkText::starts_with(os.copy(), "linux") {
            return ""
        }

        var e = env.copy()
        if e.is_empty() {
            e = "gnu"
        }

        return f"{a}-linux-{e}"
    }

    /// "" lets lld infer the emulation from the first object.
    static fn emulation_for(const a: string, const os: string, const env: string) -> string {
        var fbsd = LinkText::starts_with(os.copy(), "freebsd")
        if a == "x86_64" {
            // x32 is an environment of x86_64 for either libc. Linking muslx32
            // as elf_x86_64 would make lld refuse every object.
            if env == "gnux32" || env == "muslx32" {
                return "elf32_x86_64"
            }

            return if (fbsd) => ("elf_x86_64_fbsd") else => "elf_x86_64"
        }

        if a == "i386" {
            return if (fbsd) => ("elf_i386_fbsd") else => "elf_i386"
        }

        if a == "aarch64" {
            return if (fbsd) => ("aarch64elf") else => "aarch64linux"
        }

        if a == "aarch64_be" {
            return "aarch64linuxb"
        }

        if a == "arm" {
            return "armelf_linux_eabi"
        }

        if a == "riscv64" {
            return "elf64lriscv"
        }

        if a == "riscv32" {
            return "elf32lriscv"
        }

        if a == "powerpc64le" {
            return "elf64lppc"
        }

        if a == "powerpc64" {
            return "elf64ppc"
        }

        if a == "s390x" {
            return "elf64_s390"
        }

        if a == "loongarch64" {
            return "elf64loongarch"
        }

        return ""
    }

    static fn dynamic_linker_for(const a:    string,
                                 const os:   string,
                                 const env:  string,
                                 const libc: string) -> string {
        if LinkText::starts_with(os.copy(), "freebsd") {
            return "/libexec/ld-elf.so.1"
        }

        if LinkText::starts_with(os.copy(), "netbsd") {
            return "/usr/libexec/ld.elf_so"
        }

        if LinkText::starts_with(os.copy(), "openbsd") {
            return "/usr/libexec/ld.so"
        }

        var hf = LinkText::contains(env, "hf")
        if libc == "musl" {
            var ma = a.copy()
            if a == "arm" {
                ma = if (hf) => ("armhf") else => "arm"
            }

            return f"/lib/ld-musl-{ma}.so.1"
        }

        if libc != "glibc" {
            return ""
        }

        if a == "x86_64" {
            return if (env == "gnux32") => ("/libx32/ld-linux-x32.so.2")
                   else => "/lib64/ld-linux-x86-64.so.2"
        }

        if a == "i386" {
            return "/lib/ld-linux.so.2"
        }

        if a == "aarch64" {
            return "/lib/ld-linux-aarch64.so.1"
        }

        if a == "aarch64_be" {
            return "/lib/ld-linux-aarch64_be.so.1"
        }

        if a == "arm" {
            return if (hf) => ("/lib/ld-linux-armhf.so.3") else => "/lib/ld-linux.so.3"
        }

        if a == "riscv64" {
            return "/lib/ld-linux-riscv64-lp64d.so.1"
        }

        if a == "riscv32" {
            return "/lib/ld-linux-riscv32-ilp32d.so.1"
        }

        if a == "powerpc64le" {
            return "/lib64/ld64.so.2"
        }

        if a == "powerpc64" {
            return "/lib64/ld64.so.1"
        }

        if a == "s390x" {
            return "/lib/ld64.so.1"
        }

        if a == "loongarch64" {
            return "/lib64/ld-linux-loongarch-lp64d.so.1"
        }

        // The rest are glibc's own: the soname from the arch's shlib-versions
        // (glibc/abilists/targets.toml's `ld` gives the same), the directory from
        // its configure's libc_cv_rtlddir, /lib where it sets none.
        if a == "powerpc" {
            return "/lib/ld.so.1"
        }

        // MIPS: o32 /lib, n64 /lib64, n32 /lib32; the R6 ISAs are NaN-2008
        // only, and glibc names their loader ld-linux-mipsn8.so.1.
        var r6   = LinkText::starts_with(a.copy(), "mipsisa")
        var mld  = if (r6) => ("ld-linux-mipsn8.so.1") else => "ld.so.1"
        var mips = a == "mips" || a == "mipsel" || a == "mipsisa32r6" || a == "mipsisa32r6el"
        if mips {
            return "/lib/" + mld
        }

        var mips64 = a == "mips64" || a == "mips64el" || a == "mipsisa64r6" || a == "mipsisa64r6el"
        if mips64 {
            return if (LinkText::contains(env, "abin32")) => ("/lib32/" + mld)
                   else => ("/lib64/" + mld)
        }

        if a == "sparc64" || a == "sparcv9" {
            return "/lib64/ld-linux.so.2"
        }

        if a == "sparc" || a == "sparcel" {
            return "/lib/ld-linux.so.2"
        }

        return ""
    }

    pub static fn is_mingw(const triple: string) -> bool {
        var tr = llvm::Triple(llvm::Triple::normalize(kairo::sref(triple)))
        return tr.isWindowsGNUEnvironment()
    }

    /// A UEFI target: `<arch>-<vendor>-uefi`. Firmware is the whole
    /// platform, so the target is freestanding, its entry is efi_main and its
    /// output a PE32(+) EFI application.
    pub static fn is_uefi(const triple: string) -> bool {
        return TargetOptions::triple_is_uefi(triple)
    }

    /// The triple clang compiles a UEFI target as; any other triple comes
    /// back unchanged. The COFF arches compile as windows-gnu: the PE object
    /// format and the Microsoft calling convention UEFI specifies, with no
    /// MSVC language mode, and on x86 the x87 `long double` that clang's own
    /// x86_64 UEFI target lacks, which would take `f80` away. LLVM writes no COFF for
    /// RISC-V or LoongArch: those compile as bare-metal ELF, and the link converts
    /// the image (EfiImage).
    pub static fn backend_triple(triple: string) -> string {
        if !Toolchain::is_uefi(triple) {
            return triple
        }

        var a = LinkText::slice(triple, 0, LinkText::find(triple, "-", 0))
        if a == "riscv64" || a == "loongarch64" {
            return a + "-unknown-none-elf"
        }

        if a == "arm64" {
            a = "aarch64"
        } else if a == "amd64" {
            a = "x86_64"
        }

        return a + "-unknown-windows-gnu"
    }

    /// A UEFI link takes nothing from a host or a C library: the sysroot,
    /// when there is one, supplies the builtins archive and nothing else; a
    /// library the program wants is named with -L / -l.
    priv fn _resolve_uefi(self,
                          t:           *TargetOptions,
                          o:           *LinkerOptions,
                          @inout msgs: [LinkMessage]) -> bool {
        self.libc        = "uefi"
        self.rtlib       = "compiler-rt"
        self.unwindlib   = "none"
        self.static_only = true
        var sr = LinkText::strip_slash(t->sysroot.copy())
        if sr.is_empty() {
            self.ok = true
            return true
        }

        self.sysroot = sr.copy()
        var mpath = LinkText::join(sr.copy(), SysrootManifest::file_name())
        if !LinkFS::is_file(mpath) {
            self.ok = true
            return true
        }

        if !SysrootManifest::load(mpath, &self.manifest) {
            msgs.push(
                LinkDiag::make(
                    LinkSeverity::Fatal,
                    f"{mpath}: {self.manifest.error}",
                ),
            )

            return false
        }

        self.has_manifest = true
        self.style        = "manifest"
        for *d in self.manifest.lib_dirs {
            self._add_dir(LinkText::join(sr.copy(), d->copy()))
        }

        self.builtins = self.find_lib_file("libclang_rt.builtins.a")
        self.ok       = true
        return true
    }

    /// The -m that routes a GNU-flavor lld link to its MinGW driver.
    static fn pe_emulation_for(const a: string) -> string {
        if a == "x86_64" {
            return "i386pep"
        }

        if a == "i386" {
            return "i386pe"
        }

        if a == "aarch64" {
            return "arm64pe"
        }

        if a == "arm" {
            return "thumb2pe"
        }

        return ""
    }

    static fn is_msvc(const triple: string) -> bool {
        var tr = llvm::Triple(llvm::Triple::normalize(kairo::sref(triple)))
        return tr.isWindowsMSVCEnvironment()
    }

    /// lld-link -machine.
    static fn msvc_machine(const a: string) -> string {
        if a == "x86_64" {
            return "x64"
        }

        if a == "i386" {
            return "x86"
        }

        if a == "aarch64" {
            return "arm64"
        }

        if a == "arm" {
            return "arm"
        }

        return ""
    }

    /// Visual Studio and Windows Kits library subdirectory.
    static fn msvc_arch_dir(a: string) -> string {
        if a == "x86_64" {
            return "x64"
        }

        if a == "i386" {
            return "x86"
        }

        if a == "aarch64" {
            return "arm64"
        }

        return a
    }

    /// xwin splat library subdirectory.
    static fn xwin_arch_dir(a: string) -> string {
        if a == "i386" {
            return "x86"
        }

        if a == "arm" {
            return "aarch"
        }

        return a
    }

    /// The highest dotted-numeric entry in `dir`, or "".
    static fn newest_version(const dir: string) -> string {
        if !LinkFS::is_dir(dir) {
            return ""
        }

        var best = ""
        for *v in LinkFS::list_dir(dir) {
            if v->is_empty() || v->data()[0] < ('0' as u8) || v->data()[0] > ('9' as u8) {
                continue
            }

            if best.is_empty() || Toolchain::version_less(best, *v) {
                best = v->copy()
            }
        }

        return best
    }

    /// Directory names a mingw-w64 tree and its GCC go under.
    static fn mingw_triples(const spelled: string, const a: string) -> [string] {
        var out: [string]
        if a == "i386" {
            Toolchain::_push_unique(&out, "i686-w64-mingw32")
            Toolchain::_push_unique(&out, "i586-w64-mingw32")
        } else {
            Toolchain::_push_unique(&out, f"{a}-w64-mingw32")
        }

        Toolchain::_push_unique(&out, f"{spelled}-w64-mingw32")
        return out
    }

    /// Directory names distros put a GCC install under, most specific first.
    static fn gcc_triples(const spelled: string, const a: string, const env: string) -> [string] {
        var out:   [string]
        var archs: [string]
        if a == "i386" {
            archs.push("i686")
            archs.push("i586")
            archs.push("i486")
            archs.push("i386")
        } else {
            archs.push(a.copy())
            if spelled != a {
                archs.push(spelled.copy())
            }
        }

        var e = env.copy()
        if e.is_empty() {
            e = "gnu"
        }

        for *x in archs {
            Toolchain::_push_unique(&out, f"{*x}-pc-linux-{e}")
            Toolchain::_push_unique(&out, f"{*x}-linux-{e}")
            Toolchain::_push_unique(&out, f"{*x}-unknown-linux-{e}")
            if e == "gnu" {
                Toolchain::_push_unique(&out, f"{*x}-redhat-linux")
                Toolchain::_push_unique(&out, f"{*x}-suse-linux")
                Toolchain::_push_unique(&out, f"{*x}-linux")
            }
        }

        return out
    }

    /// # Apple tables

    /// The subsystems lld-link (and its MinGW driver) accept. Anything else
    /// makes lld fail without naming the Kairo flag.
    static fn pe_subsystem_ok(const v: string) -> bool {
        return v == "console"
            || v == "windows"
            || v == "native"
            || v == "posix"
            || v == "efi_application"
            || v == "efi_boot_service_driver"
            || v == "efi_rom"
            || v == "efi_runtime_driver"
            || v == "boot_application"
    }

    /// `14`, `14.0`, `14.4.1`: one to three dot-separated digit groups, which
    /// is what -platform_version accepts. Anything else makes ld64.lld fail
    /// with a message that does not name the flag.
    static fn is_version(v: string) -> bool {
        if v.is_empty() {
            return false
        }

        var groups       = 1
        var digits       = 0
        var i:     usize = 0
        while i < v.size() {
            var c = v.data()[i]
            if c == ('.' as u8) {
                if digits == 0 {
                    return false
                }

                groups += 1
                digits = 0
            } else if c >= ('0' as u8) && c <= ('9' as u8) {
                digits += 1
            } else {
                return false
            }

            i += 1
        }

        return digits > 0 && groups <= 3
    }

    /// The -platform_version name, or "" when `os` is not an Apple OS.
    static fn darwin_platform(const os: string, const env: string) -> string {
        if env == "macabi" {
            return "mac-catalyst"
        }

        var sim = env == "simulator"
        if LinkText::starts_with(os.copy(), "macos") || LinkText::starts_with(os.copy(), "darwin") {
            return "macos"
        }

        if LinkText::starts_with(os.copy(), "ios") {
            return if (sim) => ("ios-simulator") else => "ios"
        }

        if LinkText::starts_with(os.copy(), "tvos") {
            return if (sim) => ("tvos-simulator") else => "tvos"
        }

        if LinkText::starts_with(os.copy(), "watchos") {
            return if (sim) => ("watchos-simulator") else => "watchos"
        }

        if LinkText::starts_with(os.copy(), "xros")
            || LinkText::starts_with(os.copy(), "visionos") {
            return if (sim) => ("xros-simulator") else => "xros"
        }

        if LinkText::starts_with(os.copy(), "driverkit") {
            return "driverkit"
        }

        return ""
    }

    /// The -arch spelling. Subarchitectures ld64 distinguishes stay as
    /// spelled; aarch64 is arm64 everywhere on Apple.
    static fn darwin_arch_of(spelled: string, a: string) -> string {
        if spelled == "arm64e" || spelled == "arm64_32" || spelled == "x86_64h" {
            return spelled
        }

        if a == "aarch64" {
            return "arm64"
        }

        return a
    }

    /// The <os> in libclang_rt.<os>.a.
    static fn darwin_rt_os(platform: string) -> string {
        if platform == "macos" || platform == "mac-catalyst" {
            return "osx"
        }

        if platform == "ios-simulator" {
            return "iossim"
        }

        if platform == "tvos-simulator" {
            return "tvossim"
        }

        if platform == "watchos-simulator" {
            return "watchossim"
        }

        if platform == "xros-simulator" {
            return "xrossim"
        }

        return platform
    }

    /// The deployment-target variable clang and xcodebuild read.
    static fn deployment_env(const platform: string) -> string {
        if platform == "macos" {
            return "MACOSX_DEPLOYMENT_TARGET"
        }

        if LinkText::starts_with(platform.copy(), "ios") {
            return "IPHONEOS_DEPLOYMENT_TARGET"
        }

        if LinkText::starts_with(platform.copy(), "tvos") {
            return "TVOS_DEPLOYMENT_TARGET"
        }

        if LinkText::starts_with(platform.copy(), "watchos") {
            return "WATCHOS_DEPLOYMENT_TARGET"
        }

        if LinkText::starts_with(platform.copy(), "xros") {
            return "XROS_DEPLOYMENT_TARGET"
        }

        if platform == "driverkit" {
            return "DRIVERKIT_DEPLOYMENT_TARGET"
        }

        return ""
    }

    /// Xcode's platform directory name: <P>.platform, <P>.sdk.
    static fn sdk_platform_name(const platform: string) -> string {
        if platform == "macos" || platform == "mac-catalyst" {
            return "MacOSX"
        }

        if platform == "ios" {
            return "iPhoneOS"
        }

        if platform == "ios-simulator" {
            return "iPhoneSimulator"
        }

        if platform == "tvos" {
            return "AppleTVOS"
        }

        if platform == "tvos-simulator" {
            return "AppleTVSimulator"
        }

        if platform == "watchos" {
            return "WatchOS"
        }

        if platform == "watchos-simulator" {
            return "WatchSimulator"
        }

        if platform == "xros" {
            return "XROS"
        }

        if platform == "xros-simulator" {
            return "XRSimulator"
        }

        if platform == "driverkit" {
            return "DriverKit"
        }

        return ""
    }

    /// The SDK for `platform`, or "". SDKROOT counts only when its real
    /// name is for this platform: a macOS SDKROOT left in the environment
    /// must not satisfy an iOS link.
    pub static fn find_sdk(const platform: string) -> string {
        var pname = Toolchain::sdk_platform_name(platform)
        if pname.is_empty() {
            return ""
        }

        var sdkroot = LinkText::strip_slash(LinkFS::env(EnvNames::sdkroot()))
        if !sdkroot.is_empty()
            && LinkFS::is_dir(sdkroot)
            && LinkText::starts_with(
                LinkFS::filename(LinkFS::real(sdkroot.copy())),
                pname.copy(),
            ) {
            return sdkroot
        }

        var devs: [string]
        var dd = LinkText::strip_slash(LinkFS::env(EnvNames::developer_dir()))
        if !dd.is_empty() {
            devs.push(dd.copy())
        }

        if LinkFS::exists("/var/db/xcode_select_link") {
            devs.push(LinkFS::real("/var/db/xcode_select_link"))
        }

        devs.push("/Library/Developer/CommandLineTools")
        devs.push("/Applications/Xcode.app/Contents/Developer")

        for *d in devs {
            // Xcode nests SDKs per platform; the Command Line Tools keep a
            // flat SDKs/ with macOS only.
            var x = LinkText::join(
                d->copy(),
                f"Platforms/{pname}.platform/Developer/SDKs/{pname}.sdk",
            )

            if LinkFS::is_dir(x) {
                return x
            }

            var c = LinkText::join(d->copy(), f"SDKs/{pname}.sdk")
            if LinkFS::is_dir(c) {
                return c
            }
        }

        return ""
    }

    /// The string value of top-level-looking `key` in `text`. Enough JSON
    /// for SDKSettings.json, nothing more. "" when absent.
    static fn json_string(text: string, const key: string) -> string {
        var pat = "\"" + key + "\""
        var i   = LinkText::find(text, pat, 0)
        while i < text.size() {
            var j = Toolchain::_skip_ws(text.copy(), i + pat.size())
            if j < text.size() && text.data()[j] == (':' as u8) {
                j = Toolchain::_skip_ws(text.copy(), j + 1)
                if j >= text.size() || text.data()[j] != ('\x22' as u8) {
                    return ""
                }

                var e = LinkText::find(text, "\"", j + 1)
                return LinkText::slice(text, j + 1, e)
            }

            i = LinkText::find(text, pat, i + 1)
        }

        return ""
    }

    /// # Shared helpers

    /// `triple` with the float ABI the sysroots are built for made
    /// explicit: 32-bit ARM Linux spelled with a bare gnu or musl
    /// environment becomes gnueabihf / musleabihf.
    ///
    /// clang reads the float ABI off the environment alone, and a
    /// bare gnu/musl on ARM means soft-float. That is an ABI break
    /// against every armv7 sysroot (all hard-float, as Debian armhf
    /// and Alpine are), and soft-float also turns __bf16 off, so
    /// builtin's bf16 does not compile. An explicit gnueabi /
    /// musleabi is left alone: that is a deliberate soft-float ask.
    /// Anything else is returned exactly as spelled.
    pub static fn canonical_triple(triple: string) -> string {
        var tt = llvm::Triple(llvm::Triple::normalize(kairo::sref(triple)))
        if !tt.isARM() && !tt.isThumb() || !tt.isOSLinux() {
            return triple
        }

        var env = tt.getEnvironment()
        if env == llvm::Triple::GNU {
            tt.setEnvironment(llvm::Triple::GNUEABIHF)
        } else if env == llvm::Triple::Musl {
            tt.setEnvironment(llvm::Triple::MuslEABIHF)
        } else {
            return triple
        }

        return string(
            unsafe ((tt.getTriple().c_str() as unsafe *const u8) as *const u8),
        )
    }

    /// `triple` with the OS version made explicit where clang's
    /// default for a bare one is older than anything a Kairo program
    /// runs on.
    ///
    /// A macOS triple with no version (`x86_64-apple-macosx`,
    /// `arm64-apple-darwin`) makes clang assume Mac OS X 10.4, which
    /// has no thread-local storage: Lib/builtin's allocator state is
    /// thread_local, so every Kairo program would fail with CL001E. The
    /// floor is the deployment target the darwin roots are built for
    /// (darwin-sysroot.sh, the recipe's min_macos): 11.0 on arm64 /
    /// arm64e, the first macOS for Apple silicon, and 10.15 on
    /// x86_64. A triple that names any version keeps it, a host's
    /// `arm64-apple-darwin25.6.0` included.
    ///
    ///          Nothing else needs one: FreeBSD and NetBSD read version 0 as
    ///          "current" in clang's driver (libc++, init_array), Linux, wasm
    ///          and Windows have no OS version in the triple, and the
    ///          headers' own floors (mingw-w64's _WIN32_WINNT) are the C
    ///          library's choice, not the triple's.
    pub static fn with_os_floor(triple: string) -> string {
        var tt = llvm::Triple(llvm::Triple::normalize(kairo::sref(triple)))
        if !tt.isMacOSX() || tt.getOSMajorVersion() != 0 {
            return triple
        }

        var floor = Toolchain::macos_floor(triple)
        if floor.is_empty() {
            return triple
        }

        // Named: a StringRef over an f-string temporary is a dangling view.
        var os = f"macosx{floor}"
        tt.setOSName(kairo::sref(os))
        return string(
            unsafe ((tt.getTriple().c_str() as unsafe *const u8) as *const u8),
        )
    }

    /// The macOS deployment floor for `triple`'s arch: "11.0" (arm64,
    /// arm64e), "10.15" (x86_64), "" for an arch no root is built for.
    pub static fn macos_floor(const triple: string) -> string {
        var tt = llvm::Triple(llvm::Triple::normalize(kairo::sref(triple)))
        if tt.getArch() == llvm::Triple::aarch64 {
            return "11.0"
        }

        if tt.getArch() == llvm::Triple::x86_64 {
            return "10.15"
        }

        return ""
    }

    /// Same arch, OS and environment; vendor and spelling ignored, so
    /// x86_64-linux-musl matches x86_64-unknown-linux-musl, darwin matches
    /// macosx, and wasi matches wasip1 (llvm parses them as two OSes; both
    /// are WASI preview 1, the one ABI a wasi-sdk sysroot is built for).
    /// Both sides are canonical_triple'd first, so an armv7-linux-musl
    /// sysroot matches the musleabihf target it is for.
    pub static fn same_target(const a: string, const b: string) -> bool {
        var na = Toolchain::canonical_triple(a.copy())
        var nb = Toolchain::canonical_triple(b.copy())
        var ta = llvm::Triple(llvm::Triple::normalize(kairo::sref(na)))
        var tb = llvm::Triple(llvm::Triple::normalize(kairo::sref(nb)))
        var wasi_a = ta.getOS() == llvm::Triple::WASI || ta.getOS() == llvm::Triple::WASIp1
        var wasi_b = tb.getOS() == llvm::Triple::WASI || tb.getOS() == llvm::Triple::WASIp1
        var same_os = ta.getOS() == tb.getOS() || ta.isMacOSX() && tb.isMacOSX() || wasi_a && wasi_b
        return ta.getArch() == tb.getArch() && same_os && ta.getEnvironment() == tb.getEnvironment()
    }

    /// Dotted numeric compare: "9" < "13.2.1" < "16". Non-numeric suffixes
    /// within a component are ignored.
    pub static fn version_less(const a: string, const b: string) -> bool {
        var ia: usize = 0
        var ib: usize = 0
        while ia < a.size() || ib < b.size() {
            var na = Toolchain::_num(a.copy(), &ia)
            var nb = Toolchain::_num(b.copy(), &ib)
            if na != nb {
                return na < nb
            }
        }

        return false
    }

    static fn or_none(s: string) -> string {
        return if (s.is_empty()) => ("(none)") else => s
    }

    priv static fn _num(s: string, @inout i: usize) -> u32 {
        var v: u32 = 0
        while i < s.size() && s.data()[i] >= ('0' as u8) && s.data()[i] <= ('9' as u8) {
            v = v * 10 + ((s.data()[i] - ('0' as u8)) as u32)
            i += 1
        }

        while i < s.size() && s.data()[i] != ('.' as u8) {
            i += 1
        }

        if i < s.size() {
            i += 1
        }

        return v
    }

    priv static fn _skip_ws(s: string, i: usize) -> usize {
        var j = i
        while j < s.size()
            && (s.data()[j] == (' ' as u8)
                || s.data()[j] == ('\t' as u8)
                || s.data()[j] == ('\n' as u8)
                || s.data()[j] == ('\r' as u8)) {
            j += 1
        }

        return j
    }

    priv static fn _push_unique(@inout out: [string], const s: string) {
        for *x in out {
            if *x == s {
                return
            }
        }

        out.push(s.copy())
    }

    priv static fn _split(s: string, sep: u8) -> [string] {
        var out: [string]
        var b:   usize    = 0
        for var i: usize = 0; i < s.size(); ++i {
            if s.data()[i] == sep {
                out.push(LinkText::slice(s, b, i))
                b = i + 1
            }
        }

        out.push(LinkText::slice(s, b, s.size()))
        return out
    }
}
