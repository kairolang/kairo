/// --- The Kairo Project ----------------------- Driver/CompilerSetup.k --- ///
///
///   CompilerInstance, part: setup. Target and sysroot selection (the
///   effective triple, the bundled sysroot, the header roots), the clang
///   backend's configuration, and what _apply_invocation maps from the
///   invocation onto the live subsystems (host system, package words,
///   search roots, code policy). Fields and construction stay in
///   CompilerInstance.k; this is an `extend` reaching them as `prot`
///   (Driver/module.k).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/TargetParser/Host.h"
ffi "c++" import "llvm/TargetParser/Triple.h"
ffi "c++" import "llvm/MC/TargetRegistry.h"
ffi "c++" import "llvm/ADT/APFloat.h"
ffi "c++" import "llvm/ADT/IntrusiveRefCntPtr.h"
ffi "c++" import "clang/Basic/Diagnostic.h"
ffi "c++" import "clang/Basic/DiagnosticIDs.h"
ffi "c++" import "clang/Basic/DiagnosticOptions.h"
ffi "c++" import "clang/Basic/TargetInfo.h"
ffi "c++" import "Native/ClangFloat128.hh"
ffi "c++" import "clang/Basic/TargetOptions.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Log.hh"
ffi "c++" import "vector"
ffi "c++" import "memory"
ffi "c++" import "string"

import API::EnvNames::EnvNames
import API::FS::LinkFS
import API::HostSystem::{
    HostSystem,
    PkgConfigError,
}
import API::SysrootManifest::SysrootManifest
import API::Text::LinkText
import API::Toolchain::Toolchain
import AST::LangItems::LowerTargets
import AST::Node::CanonicalNodes::BuiltinKind
import Command::FlagTranslator::{
    ClangSpelling,
    FlagTranslator,
}
import Config::Diagnostic::{
    ErrorFormat,
    renders_through_basic,
}
import Config::Frontend::{
    FrontendActionKind,
    PrintUnsafe,
}
import Config::LibraryRoots::library_roots
import Config::ResourceLayout::ResourceLayout
import Config::Target::{
    ObjectFormat,
    TargetOptions,
    object_format_name,
}
import Diagnostic::BasicConsumer::BasicDiagConsumer
import Diagnostic::Engine::{
    DiagAction,
    diag_policy_key_from_string,
}
import Diagnostic::PrettyConsumer::PrettyDiagConsumer
import Diagnostic::Registry::DiagID
import Driver::CompilerInstance::CompilerInstance
import Driver::CompilerLink
import Driver::CompilerNative
import Driver::InputKinds::{
    InputClass,
    classify_input,
}
import Interop::Clang::ClangBackend::ClangBackendConfig
import Native::HostCPU::{
    host_cpu_features,
    host_cpu_key,
    host_cpu_name,
    x86_64_level,
    x86_64_level_name,
}
import Resolution::SearchRoot::{
    read_module_pin_in,
    root_names_equal,
    split_module_name,
}
import Support::Ascii::copy_strings
import Support::FileIO::Path::Path
import Sysroot::Cache::SysCache
import Sysroot::Generator::SysGen
import Sysroot::Names::{
    SysNames,
    SysTarget,
    glibc_default_version,
}
import Sysroot::Outcome::{
    SYS_STATUS_FAILED,
    SYS_STATUS_REFUSED,
    SysOutcome,
}
import Sysroot::Sdk::SysSdk
import Sysroot::Share::ShareTree
import std::env
import std::io

extend CompilerInstance {
    /// # Identity actions

    fn get_target_triple(self) -> string {
        var triple = llvm::Triple(
            llvm::Triple::normalize(
                llvm::StringRef(llvm::sys::getProcessTriple()),
            ),
        )

        if triple.getVendor() == llvm::Triple::UnknownVendor && triple.isOSLinux() {
            triple.setVendor(llvm::Triple::PC)
        }

        return kairo::std::from_std_string<string>(triple.getTriple())
    }

    /// The triple compiled for without --target: the host's arch and OS with
    /// a C library the compiler ships. Windows is <arch>-pc-windows-gnu,
    /// never msvc. Linux follows the C library the HOST runs (its dynamic
    /// loader, HostSystem::host_libc): <arch>-unknown-linux-gnu on a glibc
    /// host, built against the bundled glibc 2.31 sysroot (the floor, so the
    /// program runs on any glibc since), and <arch>-unknown-linux-musl
    /// otherwise; the eabi/eabihf float ABI is kept on 32-bit ARM. Any other
    /// host keeps its own triple. --native uses the same triple.
    fn get_default_target_triple(self) -> string {
        var triple = llvm::Triple(
            llvm::Triple::normalize(kairo::sref(self.get_target_triple())),
        )

        if triple.isOSWindows() {
            triple.setVendor(llvm::Triple::PC)
            triple.setEnvironment(llvm::Triple::GNU)
        } else if triple.isOSLinux() {
            // Vendor `unknown`, not the host's: the bundled musl sysroots are
            // built for <arch>-unknown-linux-musl (clang's canonical spelling,
            // and the name of their compiler-rt directory). A host-derived
            // x86_64-pc-linux-musl names no directory any of them ships, so
            // every clang that is handed kairo's target (the tests' link
            // driver, a user's build system) misses libclang_rt.builtins.
            // The same rule holds for the glibc default: x86_64-unknown-linux-gnu.
            triple.setVendor(llvm::Triple::UnknownVendor)
            var env = triple.getEnvironment()
            // A plain gnu / musl on 32-bit Arm is the hard-float ABI here, as
            // Toolchain::canonical_triple reads an explicit --target: the
            // armv7 hosts' LLVM_HOST_TRIPLE is armv7-linux-musl, and taken as
            // soft-float the native default compiled against the hard-float
            // root and looked for the soft-float loader.
            var plain_arm = (triple.isARM() || triple.isThumb())
                && (env == llvm::Triple::GNU || env == llvm::Triple::Musl)
            var hf = env == llvm::Triple::GNUEABIHF || env == llvm::Triple::MuslEABIHF || plain_arm
            var eabi                 = env == llvm::Triple::GNUEABI || env == llvm::Triple::MuslEABI
            var an:  llvm::StringRef = triple.getArchName()
            var glibc = HostSystem::host_libc(
                Toolchain::canon_arch(
                    string(
                        unsafe ((an.data() as unsafe *const u8) as *const u8),
                        an.size(),
                    ),
                ),
                hf,
            ) == "glibc"
            if hf {
                triple.setEnvironment(
                    if (glibc) => (llvm::Triple::GNUEABIHF) else => llvm::Triple::MuslEABIHF,
                )
            } else if eabi {
                triple.setEnvironment(
                    if (glibc) => (llvm::Triple::GNUEABI) else => llvm::Triple::MuslEABI,
                )
            } else {
                triple.setEnvironment(
                    if (glibc) => (llvm::Triple::GNU) else => llvm::Triple::Musl,
                )
            }
        }

        return kairo::std::from_std_string<string>(triple.getTriple())
    }

    /// Header roots for --sysroot, resolved the way the linker resolves the
    /// same flag (Toolchain::resolve), so the two halves cannot disagree.
    ///
    ///   SYSROOT.toml  its include_dirs under <dir>/<sysroot>; that root is
    ///                 also -isysroot.
    ///   Apple SDK     <sdk>/usr/include{/c++/v1}: --sysroot is the SDK root,
    ///                 as for ld's -syslibroot and SDKSettings.json.
    ///   otherwise     nothing here; ClangBackend keeps the prefix model.
    ///
    /// Apple roots of either kind also get System/Library/Frameworks. A
    /// manifest that fails to load is left to the linker to report.
    priv fn _sysroot_header_roots(self, @inout bcfg: ClangBackendConfig) {
        var sr = LinkText::strip_slash(bcfg.sysroot.copy())
        if sr.is_empty() || sr == "/" {
            return
        }

        var tri = llvm::Triple(
            llvm::Triple::normalize(kairo::sref(bcfg.triple)),
        )

        var darwin = tri.isOSDarwin()

        var root           = sr.copy()
        var dirs: [string]
        var mpath = LinkText::join(sr.copy(), SysrootManifest::file_name())
        if LinkFS::is_file(mpath) {
            var m = SysrootManifest()
            if !SysrootManifest::load(mpath, &m) {
                return
            }

            if !m.sysroot.is_empty() && m.sysroot != "." {
                root = LinkText::join(sr.copy(), m.sysroot.copy())
            }

            for *d in m.include_dirs {
                dirs.push(LinkText::join(root.copy(), d->copy()))
            }

            for *d in m.cc_defines {
                bcfg.defines.push(d->copy())
            }

            // A -D joins cc_defines: the macro then reaches kairo's own cc1
            // line and the ffi header sets too, which the probe's filter
            // would drop.
            for *w in m.extra_cflags {
                if w->starts_with("-D") && w->size() > 2 {
                    bcfg.defines.push((*w)[2..].copy())
                } else {
                    bcfg.sysroot_cflags.push(w->copy())
                }
            }

            bcfg.clang_triple = m.clang_triple.copy()
        } else if darwin {
            dirs.push(LinkText::join(sr.copy(), "usr/include/c++/v1"))
            dirs.push(LinkText::join(sr.copy(), "usr/include"))
        } else {
            return
        }

        bcfg.sysroot = root.copy()
        for *d in dirs {
            if LinkText::contains(*d, "/c++/") {
                bcfg.cxx_include_dirs.push(d->copy())
            } else {
                bcfg.include_dirs.push(d->copy())
            }
        }

        if darwin {
            var fw = LinkText::join(root.copy(), "System/Library/Frameworks")
            if LinkFS::is_dir(fw) {
                bcfg.framework_dirs.push(fw)
            }
        }
    }

    /// A --target picks the sysroot bundled beside this binary,
    /// <prefix>/sysroot/<target> with <prefix> the directory above bin/, over
    /// --sysroot. One --sysroot then serves every host build while each
    /// --target gets headers and libraries for its own ABI; a single
    /// sysroot shared across targets makes clang reject the C library's
    /// typedefs (size_t is `unsigned long` in x86_64 musl and `unsigned int`
    /// on i386) and makes uint64_t 32 bits on Windows.
    ///
    /// A directory named exactly as --target is spelled wins. Otherwise any
    /// directory whose name is the same target in another spelling matches
    /// (Toolchain::same_target, plus the sub-arch so arm64e is not arm64):
    /// x86_64-pc-windows-msvc finds x86_64-windows-msvc, and llvm reads
    /// x86_64-linux-gnu-glibc2.31 as a gnu environment, so x86_64-linux-gnu
    /// finds that. Of several such, the first by name, so the pick never
    /// follows readdir order. -m32/-m64 look up the arch they switch to, as
    /// the rest of the driver does: --target=x86_64-linux-musl -m32 finds
    /// i686-linux-musl.
    ///
    /// Without --target the same lookup runs for the default target
    /// (get_default_target_triple), unless --sysroot was given: an explicit
    /// --sysroot outranks only an implicit target.
    ///
    /// No match is not an error: --sysroot is used if given, and otherwise
    /// there are no system headers. A match that is not a directory holding
    /// a loadable SYSROOT.toml is P007E: compiling against half a sysroot
    /// fails much later, far from the cause.
    ///
    /// ### Returns
    /// false if a match was malformed (already reported).
    priv fn _use_bundled_sysroot(self) -> bool {
        var *tg = &self.invocation()->target
        // --native: the host is the sysroot. The bundle for the host's C
        // library is still found, by _apply_host_system, for its libc++ and
        // compiler-rt only.
        if tg->native {
            if tg->sysroot.is_empty() {
                tg->sysroot = "/"
            }

            return true
        }

        // --sysroot-exact: the caller (ksys building a root) names the
        // exact headers to compile against. A bundled root for the same
        // triple (x86_64-linux-gnu-glibc2.31 while building 2.42) would
        // otherwise win and mix two C libraries' headers.
        if self.invocation()->args.get_bool("sysroot-exact") && !tg->sysroot.is_empty() {
            return true
        }

        var want = self._sysroot_target()
        if want.is_empty() {
            return true
        }

        var dir = self._bundled_sysroot_dir(want)
        if dir.is_empty() {
            return self._sysroot_from_generator(want)
        }

        var why   = ""
        var mpath = LinkText::join(dir.copy(), SysrootManifest::file_name())
        if !LinkFS::is_dir(dir) {
            why = "it is not a directory"
        } else if !LinkFS::is_file(mpath) {
            why = "it has no SYSROOT.toml"
        } else {
            var m = SysrootManifest()
            if !SysrootManifest::load(mpath, &m) {
                why = f"SYSROOT.toml: {m.error}"
            }
        }

        if !why.is_empty() {
            self._diag->report(
                DiagID::P007E,
                f"the bundled sysroot for '{want}' is malformed: {dir}",
            ).emit()
            self._diag->report(DiagID::P007N, why.copy()).emit()
            return false
        }

        tg->sysroot = dir.copy()
        return true
    }

    /// SysRoot.md section 8, steps 2 and 3, for a target with no bundled
    /// sysroot: the generator's cache (<cache>/by-name/<name>), then `ksys
    /// ensure`, in-process, as the linker library is called rather than kld.
    ///
    /// For an explicit --target and for the implicit one alike, with no
    /// --sysroot: an explicit --sysroot outranks anything built. The
    /// implicit target is not skipped as "the bundle covers the host": that
    /// holds for Linux and Windows archives only, and a hand-unzipped macOS
    /// or BSD archive ships no root for its own host, so a plain `kairo h.k`
    /// there would have no system headers at all.
    ///
    /// --freestanding looks the root up as any build does, so a built root
    /// serves it as a bundled one does. Not under --macos-sdk (a root is
    /// given), and not for Apple / MSVC targets on hosts without their SDK:
    /// those stay _check_sysroot's P008E, which names the scripts that build
    /// them. On their own host they are staged from the installed SDK
    /// (Linker/Sysroot/Sdk.k), which needs no share tree. The build is
    /// skipped for --help, --version and the info queries, which must not
    /// spend minutes on a root they never read.
    ///
    /// No share tree (a development tree, or a toolchain that ships no
    /// inputs) keeps today's P008W for the generated families: there is
    /// nothing to build from, and the warning already says to pass
    /// --sysroot. --no-sysroot-build makes the missing root a refusal
    /// either way.
    ///
    /// ### Returns
    /// false on a refusal or failure (reported; _sysroot_status set).
    priv fn _sysroot_from_generator(self, const want: string) -> bool {
        var *inv = self.invocation()
        var *tg  = &inv->target
        if !tg->sysroot.is_empty() {
            return true
        }

        if !inv->linker.macos_sdk.is_empty() {
            return true
        }

        // no OS and no firmware interface: no C library to link, so no
        // sysroot to build (the os layer supplies what the program needs)
        var tt = llvm::Triple(llvm::Triple::normalize(kairo::sref(want)))
        if tt.getOS() == llvm::Triple::UnknownOS && !tg->is_uefi() {
            return true
        }

        var tgt             = SysTarget{}
        var cands: [string]
        var why             = ""
        var name            = want.copy()
        var sdk             = false
        if SysNames::parse(want, glibc_default_version(), &tgt, &cands, &why) {
            name = tgt.name.copy()
            sdk  = SysSdk::handles(&tgt)
        }

        // Before the SDK check: a macOS / MSVC root staged by hand (ksys
        // ensure --input, the SDK= of the scripts) serves any host.
        var cache = SysCache(SysCache::default_root())
        // An entry built under another share tree is stale (its key names
        // every input's hash): a miss, so the ensure below re-keys it. SDK
        // roots are not built from the share, and no share means no check.
        var cached = if (cache.root.is_empty()) => ("")
                     else => cache.lookup_current(
                         name,
                         ShareTree::for_cached_root(sdk),
                     )

        if !cached.is_empty()
            && LinkFS::is_file(
                LinkText::join(cached.copy(), SysrootManifest::file_name()),
            ) {
            tg->sysroot = cached.copy()
            return true
        }

        if self._unshipped_sdk(want) {
            return true
        }

        if inv->args.get_bool("no-sysroot-build") {
            self._diag->report(
                DiagID::P009E,
                f"no sysroot for target \x27{want}\x27: none is installed or cached, and --no-sysroot-build forbids building one",
            ).emit()
            self._diag->report(
                DiagID::P009N,
                "pass --sysroot=<dir>, or drop --no-sysroot-build to let ksys build it",
            ).emit()
            self._sysroot_status = SYS_STATUS_REFUSED
            return false
        }

        if !sdk && !ShareTree::present(ShareTree::locate("")) {
            return true
        }

        if self.wants_help()
            || self.wants_version()
            || self.wants_explain()
            || self.wants_info_query()
            || self.invocation()->args.get_bool("init") {
            return true
        }

        if sdk {
            io::eprintln(
                f"staging sysroot for {name} from the installed SDK, first time only",
            )
        } else {
            io::eprintln(f"building sysroot for {name}, first time only")
        }

        var gen  = SysGen()
        var path = ""
        var o    = SysOutcome()
        if gen.ensure(want, &path, &o) {
            tg->sysroot = path.copy()
            return true
        }

        // --freestanding asks nothing of the root: an MSVC one that cannot be
        // staged (no Visual Studio) leaves the build without one.
        if sdk && tt.isWindowsMSVCEnvironment() && self._freestanding() {
            return true
        }

        var id = if (o.status == SYS_STATUS_FAILED) => (DiagID::P010E) else => DiagID::P009E
        self._diag->report(id, o.message.copy()).emit()
        if !o.note.is_empty() {
            self._diag->report(DiagID::P009N, o.note.copy()).emit()
        }

        self._sysroot_status = o.status
        return false
    }

    /// An Apple or MSVC target on a host that does not have its SDK: never
    /// shipped, never generated without --input (SysRoot.md section 12).
    priv fn _unshipped_sdk(self, const want: string) -> bool {
        var want_tri = llvm::Triple(llvm::Triple::normalize(kairo::sref(want)))
        var host_tri = llvm::Triple(
            llvm::Triple::normalize(
                kairo::sref(self.get_default_target_triple()),
            ),
        )

        return want_tri.isOSDarwin() && !host_tri.isOSDarwin()
            || want_tri.isWindowsMSVCEnvironment() && !host_tri.isOSWindows()
    }

    /// --target in the one spelling everything downstream reads, decided
    /// once:
    ///
    ///   - a glibc version, ours (`-glibc2.28`) or Zig's (`.2.28`), is split
    ///     off into TargetOptions::glibc by the parser ksys names targets
    ///     with (SysNames::split_glibc). The version names a sysroot, not a
    ///     triple: left in, clang refused `aarch64-unknown-linux-gnu.2.28`
    ///     and the env macro became `__kairo_env_gnu.2.28__`.
    ///   - a macOS triple with no version gets the deployment floor its
    ///     roots are built for (Toolchain::with_os_floor); clang's own
    ///     default has no thread-local storage.
    ///
    /// The sysroot lookups put the version back (_sysroot_target), so a
    /// pinned glibc still finds or builds its own root.
    priv fn _canonical_target(self) {
        var *tg = &self.invocation()->target
        if tg->triple.is_empty() {
            return
        }

        var ver  = ""
        var bare = SysNames::split_glibc(tg->triple, &ver)
        if !ver.is_empty() {
            tg->glibc  = ver.copy()
            tg->triple = bare.copy()
        }

        tg->triple = Toolchain::with_os_floor(tg->triple.copy())
    }

    /// The triple whose bundled sysroot this run looks up: --target, else
    /// the default target unless --sysroot was given (""), switched by
    /// -m32/-m64.
    prot fn _sysroot_target(self) -> string {
        var *tg = &self.invocation()->target
        if tg->native {
            return ""
        }

        var want = tg->triple.copy()
        if want.is_empty() {
            if !tg->sysroot.is_empty() {
                return ""
            }

            want = self.get_default_target_triple()
        }

        if tg->m32 || tg->m64 {
            var tt = llvm::Triple(llvm::Triple::normalize(kairo::sref(want)))
            tt = if (tg->m32) => (tt.get32BitArchVariant()) else => tt.get64BitArchVariant()
            want = kairo::std::from_std_string<string>(tt.getTriple())
        }

        // A pinned glibc names its root (aarch64-linux-gnu-glibc2.28), which
        // _bundled_sysroot_dir matches exactly: the plain triple would find
        // the bundled 2.31 root by spelling and silently build against it.
        if !tg->glibc.is_empty() {
            var spelled          = want.copy() + "-glibc" + tg->glibc
            var tgt              = SysTarget{}
            var cands:  [string]
            var why              = ""
            want = spelled.copy()
            if SysNames::parse(
                spelled,
                glibc_default_version(),
                &tgt,
                &cands,
                &why,
            ) {
                want = tgt.name.copy()
            }
        }

        return want
    }

    /// <prefix>/sysroot/<want>, or the one directory there naming the same
    /// target in another spelling; "" for none.
    prot fn _bundled_sysroot_dir(self, const want: string) -> string {
        var prefix = Path::parent_of(Path::parent_of(env::exe_path()))
        var root = LinkText::join(
            prefix.copy(),
            ResourceLayout::sysroot_subdir(),
        )

        var dir = LinkText::join(root.copy(), want.copy())
        if !LinkFS::exists(dir) && !self.invocation()->target.glibc.is_empty() {
            return ""
        }

        if !LinkFS::exists(dir) {
            var pick = ""
            for *name in LinkFS::list_dir(root) {
                // Only directories can be sysroots: the manifest file beside
                // them matched an unknown triple and was then reported as a
                // malformed sysroot instead of the real "unknown target".
                if !LinkFS::is_dir(LinkText::join(root.copy(), name->copy())) {
                    continue
                }

                if !CompilerInstance::_same_bundled_target(*name, want) {
                    continue
                }

                if pick.is_empty() || *name < pick {
                    pick = name->copy()
                }
            }

            if pick.is_empty() {
                return ""
            }

            dir = LinkText::join(root.copy(), pick.copy())
        }

        return dir
    }

    /// Whether the bundled sysroot directory `name` is for `triple`.
    priv static fn _same_bundled_target(const name: string, const triple: string) -> bool {
        if !Toolchain::same_target(name, triple) {
            return false
        }

        var ta = llvm::Triple(llvm::Triple::normalize(kairo::sref(name)))
        var tb = llvm::Triple(llvm::Triple::normalize(kairo::sref(triple)))
        return ta.getSubArch() == tb.getSubArch()
    }

    /// A command-line input is Kairo code: a `.k` file, or an object or
    /// archive carrying the ABI note. Read off the invocation, so it can be
    /// asked before the inputs are planned (_check_supported_target). Without
    /// `objects`, a `.k` file alone
    prot fn _inputs_name_kairo(self, objects: bool = true) -> bool {
        var *inv = self.invocation()
        for var i: usize = 0; i < inv->input_files.size(); ++i {
            var k = classify_input(inv->input_files[i], inv->input_lang(i))
            if k.cls == InputClass::Kairo {
                return true
            }

            if objects && k.cls == InputClass::LinkInput && self._facts(k.path).note {
                return true
            }
        }

        return false
    }

    /// An ELF target with no OS and no firmware interface whose machine the
    /// os layer's runtime knows: x86 (the BIOS targets
    /// `i686-unknown-none-elf`, `x86_64-unknown-none-elf`,
    /// `i686-unknown-none-code16`, whose os layer is os::legacy), and
    /// `aarch64-unknown-none-elf` and `riscv64-unknown-none-elf` (QEMU's
    /// virt board).
    prot fn _bare_metal(self) -> bool {
        var tt = llvm::Triple(
            llvm::Triple::normalize(kairo::sref(self._effective_triple())),
        )

        var arch = tt.isX86()
            || tt.getArch() == llvm::Triple::aarch64
            || tt.getArch() == llvm::Triple::riscv64
        return arch && tt.getOS() == llvm::Triple::UnknownOS && tt.isOSBinFormatELF()
    }

    /// The `-D` of the stack size the runtime's C sources are compiled with
    /// (LowerTargets::stack_size_macro); "" where there is none. Kairo files
    /// get the same value from the preprocessor (PPWalker::_driver_int).
    prot fn _stack_size_define(self) -> string {
        var n = self.invocation()->stack_size_macro_value()
        if n == 0 {
            return ""
        }

        return f"{LowerTargets::stack_size_macro()}={n}"
    }

    /// 16-bit x86 code (`i686-unknown-none-code16`): no thread register, and
    /// at most 64 KiB of code (one real-mode segment), so its runtime has no
    /// threads and keeps StaticHeap as the global allocator.
    prot fn _x86_code16(self) -> bool {
        var tt = llvm::Triple(
            llvm::Triple::normalize(kairo::sref(self._effective_triple())),
        )

        return tt.getEnvironment() == llvm::Triple::CODE16
    }

    /// A _bare_metal triple has no C runtime startup object and no C
    /// library, so its link takes neither. The builtin library and the
    /// prelude stay: the target drops what the machine lacks, not what the
    /// language has.
    prot fn _bare_metal_defaults(self) {
        if self.invocation()->target.triple.is_empty() {
            return
        }

        if !self._bare_metal() {
            return
        }

        var tt = llvm::Triple(
            llvm::Triple::normalize(kairo::sref(self._effective_triple())),
        )

        self.invocation()->linker.no_crt          = true
        self.invocation()->linker.no_default_libs = true
        // lld's own layout starts at 4 MiB, and the library names its statics
        // with 16-bit addresses, so a program that names no layout takes the
        // flat one (the words of --pkg-config, not read yet, can name one).
        // All of the library is more code than the 64 KiB segment holds, so
        // what the program does not use goes at every -O level. A link of
        // objects alone is laid out as the command line says, so -c leaves the
        // sections of its object as a script for them expects
        var *lk = &self.invocation()->linker
        lk->flat16 = self._x86_code16()
            && !lk->compile_only
            && !self.invocation()->pp.no_builtins
            && self._inputs_name_kairo(false)
            && (lk->image == "flat"
                || !lk->names_layout() && self.invocation()->target.pkg_config.is_empty())
        if lk->flat16 && lk->f_gc_sections == -1 {
            lk->f_gc_sections = 1
        }

        // Linked at a fixed address, with no loader to relocate it.
        var *tg = &self.invocation()->target
        if tg->pic_level == 0 && self.invocation()->codegen.f_pic == -1 {
            self.invocation()->codegen.f_pic = 0
        }

        // riscv64's default code model reaches the low 2 GiB only, and RAM
        // starts at 2 GiB on the boards it boots on (0x80000000 on QEMU's
        // virt, --image=virt). Any address, PC-relative: medany, which clang
        // spells medium.
        if tt.getArch() == llvm::Triple::riscv64 && self.invocation()->codegen.mcmodel.is_empty() {
            self.invocation()->codegen.mcmodel = "medium"
        }

        // clang's bare riscv64 default is rv64imac, soft float: every f32 and
        // f64 operation a call into compiler-rt. rv64gc (with lp64d) is
        // what riscv64 Linux targets and QEMU's virt harts have, and the
        // image's start code turns the FPU on (--image=virt).
        if tt.getArch() == llvm::Triple::riscv64 && tg->march.is_empty() {
            tg->march = "rv64gc"
        }

        // aarch64 starts with the MMU off (--image=virt never turns it on),
        // so every access is to Device memory, where an unaligned one is an
        // alignment fault. The user's --mfeatures come after, so a
        // -strict-align there still wins.
        if tt.getArch() == llvm::Triple::aarch64 {
            tg->mfeatures = if (tg->mfeatures.is_empty()) => ("+strict-align")
                            else => "+strict-align," + tg->mfeatures
        }

        // The 32-bit default CPU has SSE2, and an SSE instruction faults
        // until the program itself has enabled SSE in CR4, which nothing
        // has done at boot. i686 has none.
        if tt.getArch() == llvm::Triple::x86 && tg->mcpu.is_empty() && tg->march.is_empty() {
            tg->mcpu = "i686"
            // The prelude's f16 and bf16 need SSE2 (clang has neither type
            // without it). A build with the prelude links the os layer's
            // start code, which turns SSE on before any compiled code runs
            // (legacy_start.cc, free_start.c under --freestanding); the
            // user's --mfeatures come after, so a -sse2 there still wins.
            // Not where no_vector_code takes SSE away: its C (the os
            // runtime's included) would get SSE back, since these come after
            // its -mno-sse.
            if !self.invocation()->pp.no_builtins && !self.invocation()->no_vector_code() {
                tg->mfeatures = if (tg->mfeatures.is_empty()) => ("+sse,+sse2")
                                else => "+sse,+sse2," + tg->mfeatures
            }
        }
    }

    /// False, with P011E, when `has_kairo` (Kairo code is compiled or linked)
    /// and the target is one no Kairo program can be built for: a
    /// WebAssembly triple with no operating system (wasm32-unknown-unknown,
    /// wasm32, wasm32-none, wasm64-unknown-unknown) has no C library, which
    /// the runtime and libc++ are built on. A plain C or C++ build for it is
    /// clang's and goes ahead. _apply_invocation asks with the command
    /// line's inputs, before the sysroot search would warn first; execute
    /// asks again once the inputs' `#include "x.k"`s are known.
    prot fn _check_supported_target(self, has_kairo: bool) -> bool {
        if !has_kairo {
            return true
        }

        var t  = self._effective_triple()
        var tt = llvm::Triple(llvm::Triple::normalize(kairo::sref(t)))
        if !tt.isWasm() || tt.getOS() != llvm::Triple::UnknownOS {
            return true
        }

        self._diag->report(
            DiagID::P011E,
            f"target '{t}' is not supported: a WebAssembly target with no operating system has no C library, which Kairo's runtime needs",
        ).emit()
        self._diag->report(
            DiagID::P011N,
            "build for --target=wasm32-wasi; its modules also run in a browser, given the WASI imports they use",
        ).emit()
        return false
    }

    /// Returns the effective target triple: --target if given, else the
    /// default target (get_default_target_triple).
    ///
    /// Reads the typed option rather than the raw flag so it works on the
    /// invocation path too. TargetOptions::triple is set verbatim from
    /// `--target`, so the argv path is unaffected.
    prot fn _effective_triple(self) -> string {
        var *tg             = &self.invocation()->target
        var t               = tg->triple.copy()
        var explicit_target = !t.is_empty()
        if !explicit_target {
            t = self.get_default_target_triple()
        }

        // -m32/-m64 rewrite the ARCH of the triple, as clang does, so the cc1
        // `-triple` agrees with the sysroot _use_bundled_sysroot picked with
        // the same rewrite: left at x86_64, --m32 compiled 64-bit code against
        // the i686 headers and died on the size_t typedef mismatch. -m32 wins
        // when both are given (matches _use_bundled_sysroot). An arch with no
        // such variant has pointer width 0 after the rewrite and keeps its
        // own triple instead of becoming "unknown".
        if tg->m32 || tg->m64 {
            var tri0 = llvm::Triple(llvm::Triple::normalize(kairo::sref(t)))
            var wide = tri0
            wide = if (tg->m32) => (tri0.get32BitArchVariant()) else => tri0.get64BitArchVariant()
            if wide.getArchPointerBitWidth() != 0 {
                t = kairo::std::from_std_string<string>(wide.getTriple())
            }
        }

        // Canonicalized here so clang, codegen and the linker all see the
        // same float ABI (see Toolchain::canonical_triple).
        if explicit_target {
            return Toolchain::canonical_triple(t.copy())
        }

        return t
    }

    /// the shared clang backend's configuration, from the
    /// invocation: target, header roots, optimization and debug
    /// info, the user's -W policy. initialize builds the backend from
    /// it; --print-clang-args prints what it makes.
    prot fn _backend_config(self) -> ClangBackendConfig {
        var bcfg = ClangBackendConfig{}
        bcfg.triple = Toolchain::backend_triple(self._effective_triple())
        bcfg.wargs = FlagTranslator::warnings(
            self.invocation()->diag,
            ClangSpelling::CC1,
        )

        bcfg.error_limit = self.invocation()->diag.max_errors as u32

        // The target flags clang has a spelling for. Parsed into the
        // invocation long before this; until they are copied here they reach
        // nothing.
        var *tgt = &self.invocation()->target
        if !tgt->cxx_std.is_empty() {
            bcfg.cxx_std = tgt->cxx_std.copy()
        }

        // --march is a DRIVER spelling (cc1 has none): the probe turns it
        // into -target-cpu and the -target-feature pairs its extensions imply.
        for *a in FlagTranslator::march_driver((*tgt)) {
            bcfg.driver_words.push(a->copy())
        }

        // The user's clang words that change a Kairo TU's code (-fPIE,
        // -fsanitize=, -fopenmp, -fno-builtin, -mmcu), and -fno-builtin for a
        // build with no C library to call: the probe turns them into cc1 words.
        var *inv = self.invocation()
        bcfg.no_stack_clash = inv->codegen.f_stack_clash == 0
        for *a in FlagTranslator::tu_driver_words(inv->codegen.cxx_flags, self._no_libc_calls()) {
            bcfg.driver_words.push(a->copy())
        }

        // (bcfg.c_std stays c17: native_invocation builds only Lib/rt, Kairo's
        // own runtime; --c-std is for the user's C inputs.)
        // Every flag word below is spelled by FlagTranslator, the one home
        // of the kairo <-> clang mapping; this function only places them.
        for *a in FlagTranslator::target((*tgt), ClangSpelling::CC1) {
            bcfg.extra_cc1.push(a->copy())
        }

        var missing_plugins: [string]
        for *a in FlagTranslator::codegen(&*self.invocation(), bcfg.triple, ClangSpelling::CC1, &missing_plugins) {
            bcfg.extra_cc1.push(a->copy())
        }

        for *pl in missing_plugins {
            self._diag->report(
                DiagID::U008E,
                f"--pass-plugin: no such plugin file '{(*pl)}'",
            ).emit()
        }

        // User header dirs and macros for C++ interop, ahead of the system
        // roots: -I / --ffi-include / --cxx-include (-I), --cxx-define (-D),
        // --cxx-undefine (-U). Kairo's line only: the runtime (Lib/rt)
        // compiles with its own roots, whatever the user's search path holds.
        for *a in FlagTranslator::preprocessor(&*self.invocation()) {
            bcfg.user_cc1.push(a->copy())
        }

        // The triple's environment as a macro (`__kairo_env_musl__`):
        // clang predefines the arch and OS, but nothing tells musl from
        // glibc, which `__builtin_target_info()` (Lib/builtin) must.
        var env_tt = llvm::Triple(
            llvm::Triple::normalize(kairo::sref(bcfg.triple)),
        )

        var env_sr: llvm::StringRef = env_tt.getEnvironmentName()
        var env_nm = string(
            unsafe ((env_sr.data() as unsafe *const u8) as *const u8),
            env_sr.size(),
        )

        // The library tests one name per family: every gnueabihf, gnux32,
        // gnuabi64 ... spelling is gnu, every musl* is musl, eabihf is eabi, and
        // a versioned msvc (msvc19.30.0) is msvc.
        var env_e = env_tt.getEnvironment()
        if env_tt.isGNUEnvironment() {
            env_nm = "gnu"
        } else if env_tt.isMusl() {
            env_nm = "musl"
        } else if env_e == llvm::Triple::EABIHF {
            env_nm = "eabi"
        } else if env_e == llvm::Triple::MSVC {
            env_nm = "msvc"
        }

        if env_nm.is_empty() {
            env_nm = "unknown"
        }

        bcfg.late_cc1.push(
            f"-D{LowerTargets::reserved_prefix()}env_{env_nm}__=1",
        )

        // sys::cpu reads it (DISPATCH): whether `cpu` lines call through a
        // dispatch slot or fold to the build level's variant
        if tgt->cpu_dispatch(self.invocation()->no_vector_code()) {
            bcfg.late_cc1.push(
                f"-D{LowerTargets::reserved_prefix()}cpu_dispatch__=1",
            )
        }

        // This compiler reads `@unwind(never)` on a function type. A library
        // that also builds with one that refuses the spelling tests the macro.
        bcfg.late_cc1.push(
            f"-D{LowerTargets::reserved_prefix()}unwind_fn_types__=1",
        )

        // The runtime root, after the user's: `rt/fmt.h` names the same file
        // from Lib/builtin/fmt/fmt_buf.k (an ffi header set copies this
        // invocation) and from Lib/rt/fmt_*.c (native_invocation shares these
        // arguments).
        var rt_root = self._runtime_root()
        if !rt_root.is_empty() {
            bcfg.late_cc1.push("-I")
            bcfg.late_cc1.push(rt_root)
        }

        var nolibc = self._nolibc_include_dir()
        if !nolibc.is_empty() {
            bcfg.late_cc1.push("-isystem")
            bcfg.late_cc1.push(nolibc)
        }

        // The os layer's runtime is linked: System is mimalloc over
        // StaticHeap's pages, StaticHeap itself in 16-bit code
        // (Lib/builtin/alloc_raw.k).
        if self._os_runtime() {
            bcfg.late_cc1.push("-D" + LowerTargets::system_static_heap_macro())
        }

        // The env search paths, where clang's driver puts them (Kairo's line
        // is built by hand, so nothing else would): CPATH as -I after every
        // command-line -I, C_INCLUDE_PATH / CPLUS_INCLUDE_PATH as the
        // per-language system groups, which clang searches after -isystem
        // and before -idirafter, so the sysroot's headers still win. Not in a
        // hermetic build, and not on a C/C++ input's driver line, where
        // clang's driver adds them itself (ClangJobs drops them when
        // hermetic).
        bcfg.strip_env = tgt->host_mode.is_empty()
        if !tgt->host_mode.is_empty() {
            for *d in HostSystem::env_list(EnvNames::cpath()) {
                bcfg.late_cc1.push("-I")
                bcfg.late_cc1.push(d->copy())
            }

            for *d in HostSystem::env_list(EnvNames::c_include_path()) {
                bcfg.late_cc1.push("-c-isystem")
                bcfg.late_cc1.push(d->copy())
            }

            for *d in HostSystem::env_list(EnvNames::cplus_include_path()) {
                bcfg.late_cc1.push("-cxx-isystem")
                bcfg.late_cc1.push(d->copy())
            }
        }

        // The two header-search roots, exactly as given: no discovery. With
        // neither, clang searches no system headers at all (see the model in
        // ClangBackend::_startup_locked), which is the honest answer.
        bcfg.sysroot      = tgt->sysroot.copy()
        bcfg.resource_dir = tgt->resource_dir.copy()
        bcfg.library_dirs = ResourceLayout::library_dirs(self.invocation())
        self._sysroot_header_roots(&bcfg)
        // The host's system headers. Default ("floor"): after every sysroot
        // root, as -idirafter, so <stdio.h> is always the floor's and only a
        // header it lacks (zlib.h, curl/curl.h) is the host's. --native:
        // clang's native order: the bundled libc++, the builtins, then the
        // host's dirs as the C library's, with no sysroot at all.
        if tgt->host_mode == "floor" {
            for *d in tgt->host_include_dirs {
                bcfg.after_dirs.push(d->copy())
            }

            var all = self.invocation()->clang_include_dirs()
            for *d in all {
                var from_pkg = false
                for *p in tgt->pkg_config_includes {
                    if *p == *d {
                        from_pkg = true
                    }
                }

                if !from_pkg {
                    bcfg.named_roots.push(d->copy())
                }
            }
        } else if tgt->host_mode == "native" {
            bcfg.sysroot = ""
            bcfg.cxx_include_dirs.clear()
            bcfg.include_dirs.clear()
            bcfg.defines.clear()
            if !tgt->native_bundle.is_empty() {
                var nb = ClangBackendConfig{}
                nb.triple  = bcfg.triple.copy()
                nb.sysroot = tgt->native_bundle.copy()
                self._sysroot_header_roots(&nb)
                for *d in nb.cxx_include_dirs {
                    bcfg.cxx_include_dirs.push(d->copy())
                }

                for *d in nb.defines {
                    bcfg.defines.push(d->copy())
                }
            } else if LinkFS::is_dir("/usr/include/c++/v1") {
                bcfg.cxx_include_dirs.push("/usr/include/c++/v1")
            }

            for *d in tgt->host_include_dirs {
                bcfg.include_dirs.push(d->copy())
            }
        }

        // One optimization level for the whole build: ClangBackend applies
        // it to the invocation every compile copies.
        var *cgo = &self.invocation()->codegen
        bcfg.opt_level = cgo->opt_level
        if cgo->opt_size_z {
            bcfg.opt_size = 2
        } else if cgo->opt_size {
            bcfg.opt_size = 1
        }

        bcfg.vectorize      = cgo->f_vectorize != 0
        bcfg.kairo_pass_off = copy_strings(cgo->kairo_pass_off)
        // -g0 wins over -g wherever it sits. --dwarf-version always has a
        // value (default 5), so it cannot say whether DWARF was asked for;
        // on MSVC it is left out and the driver emits CodeView, which is
        // what link.exe-style PDBs need.
        bcfg.debug_info    = FlagTranslator::debug_on((*cgo))
        bcfg.debug_macros  = cgo->debug_macros
        bcfg.embed_source  = cgo->embed_source
        bcfg.dwarf_version = FlagTranslator::dwarf_for((*cgo), bcfg.triple)
        return bcfg
    }

    /// Installs `action` for a user-spelled diagnostic code. A code the
    /// engine cannot key (no category prefix, no digits) is reported rather
    /// than dropped, so a typo does not look like it worked.
    priv fn _set_code_policy(self, const code: string, action: DiagAction) {
        var key = diag_policy_key_from_string(code)
        if key == 0 {
            self._diag->report(
                DiagID::U015W,
                f"ignoring diagnostic code '{code}': expected a category and number such as R020E",
            ).emit()
            return
        }

        self._diag->set_policy(key, action)
    }

    /// Every input-side path option made absolute, once, before anything
    /// reads one. A relative spelling that survives into the pipeline gets
    /// resolved against whatever directory the reader happens to be in:
    /// headers under a relative --sysroot are re-included from
    /// /kairo/pch/<id>.h and resolve against the PCH's directory, and
    /// --working-dir only chdirs AFTER this runs (apply_input_options), so
    /// -I and --sysroot must resolve before it, against the same directory.
    ///
    /// Relative paths are taken against --working-dir when given, else the
    /// cwd, the directory the user meant, on the CLI and programmatic paths
    /// alike. Only paths that EXIST are rewritten (Path::absolute_if_exists):
    /// a missing one keeps the user's spelling for the diagnostic that
    /// rejects it. Output paths and --rpath are deliberately absent: the
    /// first may not exist yet, the second names a directory on the TARGET.
    priv fn _absolutize_paths(self) {
        var *inv = self.invocation()
        var base = Path::absolute_if_exists(inv->working_dir.copy())

        CompilerInstance::_absolutize_all(&inv->input_files, base)
        CompilerInstance::_absolutize_all(&inv->include_dirs, base)
        CompilerInstance::_absolutize_all(&inv->ffi_includes, base)
        CompilerInstance::_absolutize_all(&inv->cxx_includes, base)
        CompilerInstance::_absolutize_all(&inv->macro_paths, base)

        CompilerInstance::_absolutize_all(&inv->pp.force_includes, base)
        inv->pp.prelude_path = Path::absolute_if_exists(
            inv->pp.prelude_path.copy(),
            base,
        )

        CompilerInstance::_absolutize_all(&inv->pp.root_dirs, base)

        inv->target.sysroot = Path::absolute_if_exists(
            inv->target.sysroot.copy(),
            base,
        )

        inv->target.resource_dir = Path::absolute_if_exists(
            inv->target.resource_dir.copy(),
            base,
        )

        CompilerInstance::_absolutize_all(&inv->linker.lib_dirs, base)
        inv->linker.linker_script = Path::absolute_if_exists(
            inv->linker.linker_script.copy(),
            base,
        )

        inv->linker.version_script = Path::absolute_if_exists(
            inv->linker.version_script.copy(),
            base,
        )

        inv->linker.macos_sdk = Path::absolute_if_exists(
            inv->linker.macos_sdk.copy(),
            base,
        )

        inv->codegen.profile_use = Path::absolute_if_exists(
            inv->codegen.profile_use.copy(),
            base,
        )
    }

    /// The name the debug info gives the C++ integer type `t` (`unsigned long`).
    /// Only the types a target's size_t / ptrdiff_t can be other than the
    /// fixed-width pair; "" for the rest.
    priv static fn _cxx_int_name(t: clang::TargetInfo::IntType) -> string {
        if t == clang::TargetInfo::UnsignedLong {
            return "unsigned long"
        }

        if t == clang::TargetInfo::SignedLong {
            return "long"
        }

        if t == clang::TargetInfo::UnsignedInt {
            return "unsigned int"
        }

        if t == clang::TargetInfo::SignedInt {
            return "int"
        }

        return ""
    }

    /// The toolchain prefix: the directory above the one this binary is in
    /// (<prefix>/bin/kairo). get_exe_path is the resolved path, so a kairo
    /// on PATH that symlinks into a tree still finds that tree.
    priv static fn _toolchain_prefix() -> string {
        return Path::parent_of(Path::parent_of(env::exe_path()))
    }

    /// The highest-versioned directory under `base` holding the clang
    /// builtin headers (<ver>/include/stddef.h); "" for none. Highest, the
    /// rule lit.cfg.py and Scripts/llvm/stage.py use, so a stale old version
    /// left beside the current one is never picked. Versions compare as
    /// numbers: longer first, then by spelling ("22" over "9").
    priv static fn _pick_resource_dir(const base: string) -> string {
        var pick = ""
        for *name in LinkFS::list_dir(base) {
            var cand = LinkText::join(base.copy(), name->copy())
            if !LinkFS::is_file(LinkText::join(cand.copy(), "include/stddef.h")) {
                continue
            }

            var better = pick.is_empty()
            if !better {
                var cur = LinkFS::filename(pick)
                better = name->size() > cur.size() || name->size() == cur.size() && *name > cur
            }

            if better {
                pick = cand.copy()
            }
        }

        return pick
    }

    /// Fills --resource-dir and each library's directory (--builtins-dir,
    /// --std-dir and the other flags of Config/LibraryRoots.k) that were not
    /// given from the toolchain layout beside this binary, so a staged tree
    /// (Scripts/llvm.py stage) runs with no flags:
    ///
    ///   --resource-dir   <prefix>/lib/clang/<ver>
    ///   --builtins-dir   <prefix>/lib/builtin
    ///   --std-dir        <prefix>/lib/std
    ///   a row's flag     <prefix>/lib/<row's subdir>
    ///
    /// A flag always wins. A GIVEN --resource-dir keeps its old meaning as
    /// well: a library's directory under it is used when it exists, before
    /// the layout, so an install that put them there still works.
    ///
    /// Next after a flag comes the library an input belongs to
    /// (_input_library_dir): a file inside a source copy of a library
    /// (a checkout's Lib/std/io.k) is checked against THAT copy, not the
    /// toolchain's. Otherwise the toolchain's copy and the source copy would
    /// both claim the one root name, which is R018E. The directories beside
    /// that copy pinning the OTHER libraries (Lib/builtin beside Lib/std)
    /// are taken too (_sibling_library_dir), so a checkout is used as a
    /// whole. A flag for a library still wins for that library.
    ///
    /// A root that is still missing is a P008W (queued; initialize()
    /// reports it) when its row names one: without the builtin tree every
    /// lang item is unbound and `string` does not resolve, which otherwise
    /// reads as a sema bug rather than a missing directory. No warning for
    /// a library the flags took out of the build (searches_root): builtin,
    /// os, sys, std under --no-builtins, --no-oslib, --no-syslib,
    /// --no-stdlib.
    priv fn _discover_roots(self) {
        var *inv   = self.invocation()
        var prefix = CompilerInstance::_toolchain_prefix()
        var lib    = LinkText::join(prefix.copy(), ResourceLayout::lib_subdir())

        var rd_given = !inv->target.resource_dir.is_empty()
        if !rd_given {
            var rd = CompilerInstance::_pick_resource_dir(
                LinkText::join(lib.copy(), ResourceLayout::clang_subdir()),
            )

            if !rd.is_empty() {
                inv->target.resource_dir = rd.copy()
            } else {
                self._queue_root_warning(
                    f"clang resource directory not found: searched {lib}/clang/<version>/include/stddef.h",
                    "pass --resource-dir=<dir> naming the directory whose include/ holds clang's builtin headers (stddef.h)",
                )
            }
        }

        // --no-builtins: "builtin is not linked", so none is looked for
        // either. A found one would also bring the hosted runtime (lib/rt:
        // stdlib.h) into a bare build; --builtins-dir still adds the builtin
        // root on purpose.
        var *rows = library_roots()
        var n     = rows->size()

        // wanted[row]: no flag named it and the build takes it.
        var wanted: [bool]
        for var row: usize = 0; row < n; ++row {
            wanted.push(
                inv->pp.root_dir(row).is_empty() && inv->pp.searches_root(row),
            )
        }

        // Each library an input lies in, found before any root is filled so
        // the sibling rule below sees them all.
        var by_input: [string]
        for var row: usize = 0; row < n; ++row {
            by_input.push(
                if (wanted[row]) => (self._input_library_dir((*rows)[row].name)) else => (""),
            )
        }

        for var row: usize = 0; row < n; ++row {
            if !wanted[row] {
                continue
            }

            // A source copy of one library brings the directories beside it
            // that pin the others, so a checkout's Lib/std is checked
            // against that checkout's Lib/builtin and not against a
            // toolchain copy. The first library an input lies in decides.
            var found = by_input[row].copy()
            for var other: usize = 0; other < n && found.is_empty(); ++other {
                if !by_input[other].is_empty() {
                    found = self._sibling_library_dir(
                        by_input[other],
                        (*rows)[row].name,
                    )

                    break
                }
            }

            if !found.is_empty() {
                inv->pp.set_root_dir(row, found)
                continue
            }

            var dir = self._toolchain_library_dir(row, rd_given)
            if LinkFS::is_dir(dir) {
                inv->pp.set_root_dir(row, dir)
            } else if !(*rows)[row].missing.is_empty() {
                self._queue_root_warning(
                    f"{(*rows)[row].missing} not found: searched {dir}",
                    (*rows)[row].missing_hint.copy(),
                )
            }
        }
    }

    /// The directory root discovery takes for library row `row` when no
    /// flag names it and no input lies in a library: <resource-dir>/<subdir>
    /// when `in_resource_dir` (the command line gave --resource-dir) and it
    /// is a directory, else <prefix>/lib/<subdir> beside the compiler,
    /// returned whether or not it exists so a warning can name it.
    prot fn _toolchain_library_dir(self, row: usize, in_resource_dir: bool) -> string {
        var subdir = (*library_roots())[row].subdir.copy()
        if in_resource_dir {
            var legacy = LinkText::join(
                self.invocation()->target.resource_dir.copy(),
                subdir.copy(),
            )

            if LinkFS::is_dir(legacy) {
                return legacy
            }
        }

        return LinkText::join(
            LinkText::join(
                CompilerInstance::_toolchain_prefix(),
                ResourceLayout::lib_subdir(),
            ),
            subdir,
        )
    }

    /// The directory beside `lib_dir` (same parent) whose module.k pins
    /// library `name`, or "". Several qualify: the first by name. Directories
    /// are compared by real path, so a copy that is `lib_dir` itself is not
    /// a sibling.
    priv fn _sibling_library_dir(self, const lib_dir: string, const name: string) -> string {
        var want   = split_module_name(name)
        var parent = Path::parent_of(lib_dir)
        if parent.is_empty() || parent.size() >= lib_dir.size() {
            return ""
        }

        var best = ""
        for const entry in LinkFS::list_dir(parent) {
            var dir   = Path::join_str(parent, entry.copy())
            var mod_k = Path::join_str(dir, "module.k")
            if !LinkFS::is_dir(dir) || !Path::exists_at(mod_k) {
                continue
            }

            var real = LinkFS::real(dir.copy())
            if real == lib_dir || real == LinkFS::real(lib_dir.copy()) {
                continue
            }

            var pin = read_module_pin_in(self.sm(), mod_k.copy())
            if pin.size() > 0 && root_names_equal(pin, want) {
                if best.is_empty() || entry < LinkFS::filename(best) {
                    best = real.copy()
                }
            }
        }

        return best
    }

    /// The directory of library `name` that a Kairo input lies in, or "".
    ///
    /// An input's library is the nearest directory at or above it whose
    /// module.k pins a name, the same walk the import resolver makes for
    /// the input's module path (ImportResolver::_library_of), so the root
    /// registered here is the one the resolver would have found anyway.
    /// Directories are compared by real path. Inputs in two different
    /// copies of the library give "": the default root is then registered
    /// and the resolver reports both copies as the R018E they are.
    priv fn _input_library_dir(self, const name: string) -> string {
        var want  = split_module_name(name)
        var found = ""
        for *f in self.invocation()->input_files {
            if !(*f).ends_with(".k") {
                continue
            }

            var walk = Path::parent_of(*f)
            while !walk.is_empty() {
                var mod_k          = Path::join_str(walk, "module.k")
                var pin:  [string]
                if Path::exists_at(mod_k) {
                    pin = read_module_pin_in(self.sm(), mod_k.copy())
                }

                if pin.size() > 0 {
                    if root_names_equal(pin, want) {
                        var real = LinkFS::real(walk.copy())
                        if found.is_empty() {
                            found = real.copy()
                        } else if found != real {
                            return ""
                        }
                    }

                    break
                }

                var up = Path::parent_of(walk)
                if up.is_empty() || up.size() >= walk.size() {
                    break
                }

                walk = up.copy()
            }
        }

        return found
    }

    /// No usable sysroot is a P008W unless --freestanding asked for none:
    /// without one there are no C headers and no C library, and the failure
    /// otherwise surfaces far later as a missing <stddef.h> or an unresolved
    /// libc symbol. Runs after _use_bundled_sysroot, which has already put a
    /// bundled <prefix>/sysroot/<target> into --sysroot when there is one.
    /// --macos-sdk stands in for a sysroot on Darwin.
    ///
    /// A family that can never be shipped (Apple, MSVC) with no sysroot is a
    /// P008E and the compile stops: the cascade of missing-header errors
    /// from lib/builtin it would otherwise run into names none of the
    /// cause. A host of that family is exempt, it has the installed SDK.
    ///
    /// ### Returns
    /// false after reporting that error.
    priv fn _check_sysroot(self) -> bool {
        var *inv = self.invocation()
        if self._freestanding() {
            return true
        }

        if !inv->linker.macos_sdk.is_empty() {
            return true
        }

        // no OS: the os layer stands in for the C library, so no sysroot is
        // wanted
        if inv->target.sysroot.is_empty()
            && self._bare_metal()
            && !self._os_include_dir().is_empty() {
            return true
        }

        var sr = inv->target.sysroot.copy()
        var note = "pass --sysroot=<dir>, or --freestanding to compile without system headers and libraries"
        if sr.is_empty() {
            var want = self._sysroot_target()
            if want.is_empty() {
                want = self._effective_triple()
            }

            var root = LinkText::join(
                CompilerInstance::_toolchain_prefix(),
                ResourceLayout::sysroot_subdir(),
            )

            if self._unshipped_sdk(want) {
                var want_tri = llvm::Triple(
                    llvm::Triple::normalize(kairo::sref(want)),
                )

                var script = if (want_tri.isOSDarwin()) => ("darwin-sysroot.sh")
                             else => "msvc-sysroot.sh"
                var scripts = LinkText::join(
                    CompilerInstance::_toolchain_prefix(),
                    ResourceLayout::scripts_subdir(),
                )

                self._diag->report(
                    DiagID::P008E,
                    f"no sysroot for target '{want}': its SDK is never shipped with the compiler",
                ).emit()
                self._diag->report(
                    DiagID::P008N,
                    f"{note}; or build one from your own SDK with {scripts}/{script}",
                ).emit()
                return false
            }

            self._queue_root_warning(
                f"no sysroot found for target '{want}': searched {root}/{want}",
                note,
            )
        } else if !LinkFS::is_dir(sr) {
            self._queue_root_warning(
                f"sysroot not found: {sr} is not a directory",
                note,
            )
        }

        return true
    }

    /// --cpu-dispatch=runtime asks for vector variants a kernel-mode build
    /// cannot run: refused, never silently made static.
    priv fn _check_dispatch_flags(self) -> bool {
        if self.invocation()->target.cpu_dispatch_mode != "runtime"
            || !self.invocation()->no_vector_code() {
            return true
        }

        var kernel = self.invocation()->codegen.kernel_mode
        var option = if (kernel) => ("--kernel-mode") else => "-fsoft-float"
        var mode   = if (kernel) => ("kernel mode") else => "soft float"
        self._diag->report(
            DiagID::U033E,
            f"--cpu-dispatch=runtime cannot be combined with {option}",
        ).emit()
        self._diag->report(
            DiagID::U033N,
            f"{mode} builds no vector code and saves no vector state, so no variant above the baseline can run; drop --cpu-dispatch=runtime, or use --cpu-dispatch=static",
        ).emit()
        return false
    }

    /// --print-unsafe lists what the checks settled; a run that stops before
    /// Sema would leave the list out without a word
    priv fn _check_print_unsafe(self) -> bool {
        var *fe = &self.invocation()->frontend
        if fe->print_unsafe == PrintUnsafe::Off || !fe->stops_at_parse() {
            return true
        }

        var stop = if (fe->is_syntax_only()) => ("--syntax-only") else => "--preprocess"
        self._diag->report(
            DiagID::U001E,
            f"--print-unsafe and {stop} cannot be combined: the list needs the type check, and {stop} stops before it",
        ).emit()
        return false
    }

    /// --native's own rules, before any root is resolved: it cannot be
    /// combined with --target (one names this machine, the other a triple
    /// built hermetically), and it is only wired for Linux hosts.
    priv fn _check_host_flags(self) -> bool {
        var *tg = &self.invocation()->target
        if !tg->native {
            return true
        }

        if !tg->triple.is_empty() {
            self._diag->report(
                DiagID::U016E,
                f"--native and --target={tg->triple} cannot be combined",
            ).emit()
            self._diag->report(
                DiagID::U016N,
                "--native builds for this machine against its own C library, headers and libraries; --target builds hermetically for the named triple against its bundled sysroot. Drop one of them",
            ).emit()
            return false
        }

        var host = llvm::Triple(
            llvm::Triple::normalize(kairo::sref(self.get_target_triple())),
        )

        if !host.isOSLinux() {
            self._diag->report(
                DiagID::U017E,
                "--native is only implemented for Linux hosts so far",
            ).emit()
            self._diag->report(
                DiagID::U017N,
                "build without it (the default) to use the bundled sysroot, or name the system root with --sysroot (on macOS, --macos-sdk)",
            ).emit()
            return false
        }

        return true
    }

    /// The library layers stack builtin <- os <- sys <- std, each built on
    /// the ones below it, so a flag that takes one out needs the flags of
    /// every layer above it (U031E). os is the exception above builtin: it
    /// is written without the builtin library, so --no-builtins may keep it
    /// (a boot stage that reaches the machine through os).
    ///
    /// A layer still in the build links against libc, libc++, libc++abi and
    /// the compiler-rt builtins, and the C startup runs its static
    /// constructors. On a target with an OS a run that links Kairo code
    /// with --no-default-libs or --no-crt then has to supply them (U032W);
    /// UEFI's and the BIOS targets' os layer supplies them itself. Every
    /// layer is in the build whenever builtin is: the rule above holds the
    /// rest.
    priv fn _check_library_flags(self) -> bool {
        var *inv = self.invocation()
        var *pp  = &inv->pp
        // bottom to top
        var flags: [string]
        flags.push("--no-builtins")
        flags.push("--no-oslib")
        flags.push("--no-syslib")
        flags.push("--no-stdlib")
        var names: [string]
        names.push("builtin")
        names.push("os")
        names.push("sys")
        names.push("std")
        var off: [bool]
        off.push(pp->no_builtins)
        off.push(pp->no_oslib)
        off.push(pp->no_syslib)
        off.push(pp->no_stdlib)

        for var i: usize = 0; i < off.size(); ++i {
            if !off[i] {
                continue
            }

            // the lowest layer taken out: every layer above it goes too
            var add           = ""
            var kept          = ""
            var n_kept: usize = 0
            for var j: usize = i + 1; j < off.size(); ++j {
                // os needs nothing of builtin's
                if i == 0 && j == 1 {
                    continue
                }

                if !off[j] {
                    add = if (add.is_empty()) => (flags[j].copy()) else => (add + " " + flags[j])
                    kept = if (kept.is_empty()) => (names[j].copy())
                           else => (kept + ", " + names[j])
                    n_kept += 1
                }
            }

            if add.is_empty() {
                break
            }

            self._diag->report(DiagID::U031E, f"{flags[i]} needs {add}").emit()
            var verb = if (n_kept > 1) => ("are") else => ("is")
            self._diag->report(
                DiagID::U031N,
                f"{kept} {verb} built on {names[i]} and cannot stay without it; add {add}",
            ).emit()
            return false
        }

        if pp->no_builtins || !self._inputs_name_kairo() {
            return true
        }

        if inv->linker.compile_only || inv->frontend.action != FrontendActionKind::EmitObj {
            return true
        }

        if inv->linker.image == "boot-sector" {
            self._diag->report(
                DiagID::U039E,
                "--image=boot-sector cannot hold the builtin library: the image has room for 510 bytes of code and data, and runs no constructors",
            ).emit()
            self._diag->report(
                DiagID::U039N,
                "add --no-builtins --no-syslib --no-stdlib --no-crt --no-default-libs, or build a second stage with --image=flat",
            ).emit()
            return false
        }

        var tt = llvm::Triple(
            llvm::Triple::normalize(kairo::sref(self._effective_triple())),
        )

        if tt.getOS() == llvm::Triple::UnknownOS || tt.getOS() == llvm::Triple::UEFI {
            return true
        }

        var layers_out = "or take the library layers out with --no-builtins --no-oslib --no-syslib --no-stdlib"
        if inv->linker.no_default_libs {
            self._diag->report(
                DiagID::U032W,
                "--no-default-libs leaves libc, libc++, libc++abi and the compiler-rt builtins off the link, and the builtin library, its runtime and os link against them",
            ).emit()
            self._diag->report(
                DiagID::U032N,
                f"supply them with -l and -L, {layers_out}",
            ).emit()
        }

        if inv->linker.no_crt {
            self._diag->report(
                DiagID::U032W,
                "--no-crt leaves the C startup objects off the link, and they run the static constructors of the library layers before main",
            ).emit()
            self._diag->report(
                DiagID::U032N,
                f"supply an entry point (-e) that runs the static constructors, {layers_out}",
            ).emit()
        }

        return true
    }

    /// decides how much of the host system this build sees
    /// (TargetOptions::host_mode), finds those dirs, and applies
    /// --pkg-config. Once, here; the backend config and the link only
    /// read the result.
    ///
    /// "floor" is the default on a Linux host compiling for its own
    /// arch with no --target, --sysroot or --freestanding: the
    /// bundled sysroot is the C library, and the host's system dirs
    /// come after it. --native is "native". Anything else is
    /// hermetic: no host dirs and no host env search paths, so a
    /// cross build is the same on every machine.
    ///
    ///          The env search paths are read where clang's driver would add
    ///          them (CPATH and friends in _backend_config, LIBRARY_PATH
    ///          here), and NIX_CFLAGS_COMPILE / NIX_LDFLAGS as Zig reads them:
    ///          on Nix the system dirs are not where the defaults look.
    ///
    /// ### Returns
    /// false after reporting (a failed --pkg-config).
    priv fn _apply_host_system(self, sysroot_given: bool) -> bool {
        var *inv = self.invocation()
        var *tg  = &inv->target
        var host = llvm::Triple(
            llvm::Triple::normalize(kairo::sref(self.get_target_triple())),
        )

        var eff = llvm::Triple(
            llvm::Triple::normalize(kairo::sref(self._effective_triple())),
        )

        var freestanding = self._freestanding()
        var mode         = ""
        if tg->native {
            mode = "native"
        } else if tg->triple.is_empty()
            && !sysroot_given
            && !freestanding
            && host.isOSLinux()
            && eff.isOSLinux()
            && host.getArch() == eff.getArch() {
            mode = "floor"
        }

        tg->host_mode = mode.copy()

        if !mode.is_empty() {
            var an: llvm::StringRef = eff.getArchName()
            var arch = Toolchain::canon_arch(
                string(
                    unsafe ((an.data() as unsafe *const u8) as *const u8),
                    an.size(),
                ),
            )

            var en: llvm::StringRef = eff.getEnvironmentName()
            var env = string(
                unsafe ((en.data() as unsafe *const u8) as *const u8),
                en.size(),
            )

            var is64 = eff.isArch64Bit()
            var root = LinkFS::env(EnvNames::kairo_host_root())
            if !root.is_empty() {
                root = LinkText::strip_slash(root)
                // "/" stripped is still "/": the machine's own root
                if root == "/" {
                    root = ""
                }
            }

            var inc:  [string]
            var seen: [string]
            var nixc = HostSystem::split_words(
                LinkFS::env(EnvNames::nix_cflags_compile()),
            )

            for var i: usize = 0; i + 1 < nixc.size(); ++i {
                if nixc[i] == "-isystem" || nixc[i] == "-idirafter" {
                    HostSystem::add_dir(&inc, &seen, nixc[i + 1])
                    i += 1
                }
            }

            for *d in HostSystem::include_dirs(root, arch, env) {
                HostSystem::add_dir(&inc, &seen, *d)
            }

            tg->host_include_dirs = inc

            var libs:  [string]
            var seenl: [string]
            var nixl = HostSystem::split_words(
                LinkFS::env(EnvNames::nix_ldflags()),
            )

            for var i: usize = 0; i < nixl.size(); ++i {
                var w = nixl[i].copy()
                if (w == "-L" || w == "-rpath") && i + 1 < nixl.size() {
                    if w == "-L" {
                        HostSystem::add_dir(&libs, &seenl, nixl[i + 1])
                    } else {
                        inv->linker.rpath.push(nixl[i + 1].copy())
                    }

                    i += 1
                } else if LinkText::starts_with(w.copy(), "-L") {
                    HostSystem::add_dir(
                        &libs,
                        &seenl,
                        LinkText::slice(w, 2, w.size()),
                    )
                }
            }

            for *d in HostSystem::lib_dirs(root, arch, env, is64) {
                HostSystem::add_dir(&libs, &seenl, *d)
            }

            tg->host_lib_dirs = libs
            tg->env_lib_dirs  = HostSystem::env_list(EnvNames::library_path())

            if mode == "native" {
                var t = kairo::std::from_std_string<string>(eff.getTriple())
                tg->native_bundle = self._bundled_sysroot_dir(t)
                if tg->native_bundle.is_empty() {
                    self._queue_root_warning(
                        f"--native: no bundled sysroot for '{t}' to take libc++ and compiler-rt from",
                        "the build uses whatever C++ runtime the host has (-lc++, libgcc)",
                    )
                }
            }
        }

        if tg->pkg_config.is_empty() {
            return true
        }

        if !tg->triple.is_empty()
            && LinkFS::env(EnvNames::pkg_config_sysroot_dir()).is_empty()
            && LinkFS::env(EnvNames::pkg_config_libdir()).is_empty() {
            self._diag->report(
                DiagID::U018E,
                f"--pkg-config cannot be used with --target={tg->triple} as is: this machine's .pc files describe this machine, not the target",
            ).emit()
            self._diag->report(
                DiagID::U018N,
                "point PKG_CONFIG_SYSROOT_DIR or PKG_CONFIG_LIBDIR at the target's pkg-config tree",
            ).emit()
            return false
        }

        var ok = true
        for *name in tg->pkg_config {
            var words: [string]
            try {
                HostSystem::pkg_config(*name, &words)
            } catch e: PkgConfigError {
                self._diag->report(
                    DiagID::U019E,
                    f"--pkg-config {(*name)}: {e.message}",
                ).emit()
                ok = false
                continue
            }

            self._apply_pkg_words(*name, words)
        }

        return ok
    }

    /// One package's pkg-config words, into the lists the flags of the same
    /// spelling fill: -I/-isystem/-idirafter as --ffi-include, -D/-U as
    /// --cxx-define/--cxx-undefine, -L/-l/-pthread and -Wl, to the link. A
    /// -I or -L naming a host system dir is dropped: those are already
    /// searched after the sysroot, and as a -I/-L they would come before it
    /// (-I/usr/include ahead of libc++ is how <cstring> breaks).
    priv fn _apply_pkg_words(self, const name: string, words: [const string;]) {
        var *inv       = self.invocation()
        var *tg        = &inv->target
        var i:   usize = 0
        while i < words.size() {
            var w   = words[i].copy()
            var nxt = ""
            if i + 1 < words.size() {
                nxt = words[i + 1].copy()
            }

            var kind        = ""
            var val         = ""
            var step: usize = 1
            if w == "-I" || w == "-isystem" || w == "-idirafter" {
                kind = "I"
                val  = nxt.copy()
                step = 2
            } else if LinkText::starts_with(w.copy(), "-isystem") {
                kind = "I"
                val  = LinkText::slice(w, 8, w.size())
            } else if LinkText::starts_with(w.copy(), "-idirafter") {
                kind = "I"
                val  = LinkText::slice(w, 10, w.size())
            } else if w == "-D" {
                kind = "D"
                val  = nxt.copy()
                step = 2
            } else if w == "-U" {
                kind = "U"
                val  = nxt.copy()
                step = 2
            } else if w == "-L" {
                kind = "L"
                val  = nxt.copy()
                step = 2
            } else if w == "-l" {
                kind = "l"
                val  = nxt.copy()
                step = 2
            } else if w == "-pthread" {
                kind = "l"
                val  = "pthread"
            } else if LinkText::starts_with(w.copy(), "-Wl,") {
                kind = "Wl"
                val  = LinkText::slice(w, 4, w.size())
            } else if LinkText::starts_with(w.copy(), "-I") {
                kind = "I"
                val  = LinkText::slice(w, 2, w.size())
            } else if LinkText::starts_with(w.copy(), "-D") {
                kind = "D"
                val  = LinkText::slice(w, 2, w.size())
            } else if LinkText::starts_with(w.copy(), "-U") {
                kind = "U"
                val  = LinkText::slice(w, 2, w.size())
            } else if LinkText::starts_with(w.copy(), "-L") {
                kind = "L"
                val  = LinkText::slice(w, 2, w.size())
            } else if LinkText::starts_with(w.copy(), "-l") {
                kind = "l"
                val  = LinkText::slice(w, 2, w.size())
            } else if LinkText::starts_with(w.copy(), "/")
                && (LinkText::ends_with(w.copy(), ".a") || HostSystem::is_shared(w)) {
                kind = "l"
                val  = w.copy()
            }

            i += step

            if kind.is_empty() {
                self._diag->report(
                    DiagID::U020W,
                    f"--pkg-config {name}: ignoring '{w}', which kairo has no place for",
                ).emit()
                continue
            }

            if val.is_empty() {
                continue
            }

            if kind == "I" {
                var sys = false
                var rv  = LinkFS::real(val.copy())
                for *d in tg->host_include_dirs {
                    if LinkFS::real(d->copy()) == rv {
                        sys = true
                    }
                }

                if !sys {
                    tg->pkg_config_includes.push(val.copy())
                    inv->ffi_includes.push(val)
                }
            } else if kind == "L" {
                var sys = false
                var rv  = LinkFS::real(val.copy())
                for *d in tg->host_lib_dirs {
                    if LinkFS::real(d->copy()) == rv {
                        sys = true
                    }
                }

                if !sys {
                    inv->linker.lib_dirs.push(val)
                }
            } else if kind == "D" || kind == "U" {
                inv->cxx_macros.push(f"-{kind}{val}")
            } else if kind == "l" {
                inv->linker.link_libs.push(val)
            } else {
                var b: usize = 0
                for var k: usize = 0; k <= val.size(); ++k {
                    if k == val.size() || val.data()[k] == (',' as u8) {
                        var part = LinkText::slice(val, b, k)
                        if !part.is_empty() {
                            inv->linker.ld_flags.push(part)
                        }

                        b = k + 1
                    }
                }
            }
        }
    }

    priv fn _queue_root_warning(self, const msg: string, const note: string) {
        self._root_warnings.push(msg.copy())
        self._root_warnings.push(note.copy())
    }

    /// The warnings _discover_roots and _check_sysroot queued, reported once
    /// the run is really compiling: --help, --version, --explain and the
    /// info queries never reach initialize(), and do not need the roots.
    priv fn _report_root_warnings(self) {
        for var i: usize = 0; i + 1 < self._root_warnings.size(); i += 2 {
            self._diag->report(DiagID::P008W, self._root_warnings[i].copy()).emit()
            self._diag->report(DiagID::P008N, self._root_warnings[i + 1].copy()).emit()
        }

        self._root_warnings.clear()
    }

    priv static fn _absolutize_all(@inout list: [string], const base: string) {
        for var i: usize = 0; i < list.size(); ++i {
            (list)[i] = Path::absolute_if_exists((list)[i].copy(), base)
        }
    }

    /// The diagnostic options onto the engine, its consumers and the logger.
    /// Reads the invocation and changes nothing in it, so a session under
    /// options that are applied already takes this part alone
    priv fn _apply_diag_options(self) {
        var *d  = &self.invocation()->diag
        var *fe = &self.invocation()->frontend
        if renders_through_basic(d->error_format) {
            self._diag->remove_consumer(self._pretty)

            self._diag->add_consumer(self._basic)

            self._basic->set_json(d->error_format == ErrorFormat::Json)
            // Flag-parse diagnostics (U005W, -D shape errors) are already in
            // the pretty buffer; carry them over or basic mode never shows them.
            self._pretty->drain_into(self._basic)
        }

        self._basic->set_absolute_paths(d->absolute_paths)
        self._pretty->configure(
            d->show_context,
            d->max_context_lines as u32,
            d->absolute_paths,
        )

        if d->no_color {
            self._pretty->set_color(false)
        }

        // 0 = unlimited for the error, warning and note caps (Engine honours it).
        self._diag->set_error_limit(d->max_errors as u32)
        self._diag->set_warning_limit(d->max_warnings as u32)
        self._diag->set_note_limit(d->max_notes as u32)
        self._diag->set_fixit_limit(d->max_suggestions as u32)
        self._diag->set_warnings_as_errors(d->warnings_as_errors)
        self._diag->set_suppress_all_warnings(d->suppress_warnings)

        // Per-code diagnostic policy. A code is addressed by category prefix +
        // number (severity-letter-agnostic): R020, R020E and r020w are one key,
        // but SC005 and S005 are not. Applied in this order so the stronger
        // intent wins on a repeated code: allow < warn < deny < forbid, i.e.
        // `-A X -W X` leaves X enabled.
        // Defaults, before the user's lists replace them. C170: a call to a
        // pure virtual member from a constructor or destructor is undefined
        // behavior, so it is an error unless `-A C170W` allows it. SC520: a
        // line that reads as the rest of the line above is a statement of its
        // own, and the value above lacks it. `-W` makes either a warning
        self._set_code_policy("C170W", DiagAction::Promote)
        self._set_code_policy("SC520W", DiagAction::Promote)

        for c in d->allow_list {
            self._set_code_policy(c, DiagAction::Silence)
        }

        for c in d->warn_list {
            self._set_code_policy(c, DiagAction::Warn)
        }

        for c in d->deny_list {
            self._set_code_policy(c, DiagAction::Promote)
            for g in FlagTranslator::group_codes(c) {
                self._set_code_policy(g, DiagAction::Promote)
            }
        }

        for c in d->forbid_list {
            self._set_code_policy(c, DiagAction::Forbid)
            for g in FlagTranslator::group_codes(c) {
                self._set_code_policy(g, DiagAction::Forbid)
            }
        }

        // --quiet: nothing but errors. Warnings, notes and remarks are dropped
        // at the engine; the logger stream follows so verbose chatter cannot
        // leak around it.
        if fe->quiet {
            self._diag->set_quiet(true)
            kairo::Logger::set_level(kairo::Logger::Level::Error)
        }

        // Logger was initialised at Trace in main(); quiet it down unless
        // the user asked for verbose output. The stream level controls what is
        // echoed to stderr live (default Error); --verbose turns the terminal
        // into a running trace instead of something you read out of kairo.log
        // after the fact.
        // Under --quiet the level is already pinned to Error above.
        if !fe->quiet {
            if !fe->verbose {
                kairo::Logger::set_level(kairo::Logger::Level::Warn)
            } else {
                kairo::Logger::set_stream_level(kairo::Logger::Level::Info)
            }
        }
    }

    /// Maps invocation fields to live subsystem setters. Called once after
    /// the invocation is built. Fields whose subsystem does not yet exist are
    /// silently accepted, and stored in the invocation for future use
    priv fn _apply_invocation(self) {
        var *d = &self.invocation()->diag

        // Only the formats a consumer exists for. msvc has no
        // consumer, so it is refused rather than rendered as pretty
        if !d->format_known {
            if d->format == "msvc" {
                self._diag->report(
                    DiagID::U021E,
                    "error format 'msvc' is not implemented",
                ).emit()
            } else {
                self._diag->report(
                    DiagID::U021E,
                    f"unknown error format '{d->format}' (expected pretty, basic or json)",
                ).emit()
            }

            self.invocation()->ok = false
            return
        }

        self._apply_diag_options()

        // First: every later reader of --target (the sysroot lookups, ksys,
        // the cc1 and driver triples, the env macro, the link) sees one
        // canonical spelling.
        self._canonical_target()
        self._bare_metal_defaults()
        if !self._check_supported_target(self._inputs_name_kairo()) {
            self.invocation()->ok = false
            return
        }

        // Before _use_bundled_sysroot fills it: whether the user named the
        // root, which keeps a default build off the host's dirs.
        var sysroot_given = !self.invocation()->target.sysroot.is_empty()
        if !self._check_host_flags()
            || !self._check_library_flags()
            || !self._check_dispatch_flags()
            || !self._check_print_unsafe() {
            self.invocation()->ok = false
            return
        }

        // After the consumers are set up, so a malformed sysroot reports in
        // the format asked for.
        if !self._use_bundled_sysroot() {
            self.invocation()->ok = false
            return
        }

        self._absolutize_paths()

        // After absolutizing: discovery fills only the roots still empty, and
        // what it fills is already absolute (it hangs off the exe's path).
        // Before real() below, so a discovered resource dir is made
        // symlink-free exactly like a given one.
        self._discover_roots()
        if !self._check_sysroot() {
            self.invocation()->ok = false
            return
        }

        // Both roots also symlink-free from here on, on top of absolute:
        // clang reports headers under the real path, and the header set keys
        // on clang's spelling. real() leaves a path that does not exist
        // unchanged; the resolvers report it.
        var *tg = &self.invocation()->target
        if !tg->sysroot.is_empty() {
            tg->sysroot = LinkFS::real(tg->sysroot.copy())
        }

        if !tg->resource_dir.is_empty() {
            tg->resource_dir = LinkFS::real(tg->resource_dir.copy())
        }

        // The module roots too. A builtin root reached through a symlink
        // (a debug tree's lib/builtin -> Lib/builtin, or any --builtins-dir
        // that is one) left the lang items unbound and ICEd in
        // NullTestLowering; resolved, a debug run with no flags sees exactly
        // the roots lit passes.
        for *dir in self.invocation()->pp.root_dirs {
            if !dir->is_empty() {
                *dir = LinkFS::real(dir->copy())
            }
        }

        // The host system: which mode, its dirs, --pkg-config. After the
        // roots are final, before anything (the backend config, the link,
        // --print-clang-args) reads them.
        if !self._apply_host_system(sysroot_given) {
            self.invocation()->ok = false
            return
        }

        // Pointer width for usize/isize, off the effective triple. -m32/-m64
        // are applied as arch-variant rewrites first, matching clang: they
        // change WHICH triple we compile for, and the width follows from that.
        // Written onto the invocation so sema reads a plain number and Config/
        // never has to see LLVM.
        var triple_str       = self._effective_triple()
        var width:     usize = 64

        var tt = llvm::Triple(llvm::Triple::normalize(kairo::sref(triple_str)))
        if self._inv.target.m32 {
            tt = tt.get32BitArchVariant()
        } else if self._inv.target.m64 {
            tt = tt.get64BitArchVariant()
        }

        // The names below are the target's own; everything measured (width,
        // object format, type layout, the registered backend) is read off
        // the triple clang compiles it as, which differs on UEFI only.
        var ut = tt
        tt = llvm::Triple(
            llvm::Triple::normalize(
                kairo::sref(
                    Toolchain::backend_triple(
                        kairo::std::from_std_string<string>(ut.getTriple()),
                    ),
                ),
            ),
        )

        var w = tt.getArchPointerBitWidth()
        if w != 0 {
            width = (w as usize)
        }

        self.invocation()->target.pointer_width = width

        // The rest of the derived target facts, off the SAME Triple, so
        // pointer width and ISA can never disagree about which target this
        // is. Sema reads these; Config/ still never sees LLVM.
        var full: string = kairo::std::from_std_string<string>(ut.getTriple())
        var arch: llvm::StringRef = ut.getArchName()
        var vend: llvm::StringRef = ut.getVendorName()
        var osn:  llvm::StringRef = ut.getOSName()
        var env:  llvm::StringRef = ut.getEnvironmentName()

        var objfmt = CompilerInstance::_object_format_of(tt)

        var *t = &self.invocation()->target
        t->effective_triple = full.copy()
        t->backend_triple = kairo::std::from_std_string<string>(tt.getTriple())
        t->arch_name = string(
            unsafe ((arch.data() as unsafe *const u8) as *const u8),
            arch.size(),
        )

        t->vendor_name = string(
            unsafe ((vend.data() as unsafe *const u8) as *const u8),
            vend.size(),
        )

        t->os_name = string(
            unsafe ((osn.data() as unsafe *const u8) as *const u8),
            osn.size(),
        )

        t->env_name = string(
            unsafe ((env.data() as unsafe *const u8) as *const u8),
            env.size(),
        )

        t->object_format_kind = objfmt
        t->object_format      = object_format_name(objfmt)
        t->is_little_endian   = tt.isLittleEndian()
        t->is_x86             = tt.isX86()
        t->is_x86_64          = tt.getArch() == llvm::Triple::x86_64
        t->widest_atomic      = TargetOptions::widest_atomic_of(t->arch_name)
        // Firmware is no OS in this sense: it has no unwinder.
        t->has_os = tt.getOS() != llvm::Triple::UnknownOS && !t->is_uefi()
        self._fill_clang_type_facts(tt)
        t->resolved = true

        var err: cxx::std::string
        var unsafe *T = llvm::TargetRegistry::lookupTarget(tt, &err)
        if T == &null {
            self._diag->report(
                DiagID::P004F,
                f"unknown target triple '{t->effective_triple}': {kairo::std::from_std_string<string>(err)}",
            ).emit()
            self.invocation()->ok = false
            return
        }

        // `--mcpu native` is the host's CPU, as clang's -mcpu=native is. cc1's
        // -target-cpu (what --mcpu forwards to, FlagTranslator::target) has no
        // `native`: the clang DRIVER resolves it, so kairo must too, here,
        // before the validity check and before anything forwards the name.
        // Resolved only for a host build: with --target the host's CPU names
        // nothing about the target, and guessing would silently build for a
        // machine nobody asked for.
        if self._inv.target.mcpu == "native" {
            if !self._inv.target.triple.is_empty() {
                self._diag->report(
                    DiagID::P006E,
                    f"'--mcpu native' names the host CPU and cannot be used with --target '{self._inv.target.triple}'",
                ).emit()
                self._diag->report(
                    DiagID::P006N,
                    f"name the CPU explicitly; run with --print-cpus --target={t->effective_triple} to list valid values",
                ).emit()
                self.invocation()->ok = false
                return
            }

            self.invocation()->target.mcpu       = host_cpu_name()
            self.invocation()->target.native_cpu = "mcpu " + host_cpu_key()
        }

        // The clang driver resolves --march=native (it never reaches cc1
        // as a word); the caches need what it resolved to here.
        if self._inv.target.march == "native" {
            self.invocation()->target.native_cpu += "march " + host_cpu_key()
        }

        // `--mtune native` tunes for the host's CPU, as clang's -mtune=native
        // does; cc1's -tune-cpu has no `native`, so kairo resolves it as it
        // does --mcpu's. Tuning changes no result, so a --target build for
        // the host's architecture takes it too; another architecture has no
        // CPU of that name.
        if self._inv.target.mtune == "native" {
            var host = llvm::Triple(llvm::sys::getProcessTriple())
            if tt.getArch() != host.getArch() && !(tt.isX86() && host.isX86()) {
                self._diag->report(
                    DiagID::P006E,
                    f"'--mtune native' names the host CPU, which is no CPU of target '{t->effective_triple}'",
                ).emit()
                self._diag->report(
                    DiagID::P006N,
                    f"name the CPU explicitly; run with --print-cpus --target={t->effective_triple} to list valid values",
                ).emit()
                self.invocation()->ok = false
                return
            }

            self.invocation()->target.mtune = host_cpu_name()
            self.invocation()->target.native_cpu += "mtune " + host_cpu_name()
        }

        self._apply_host_cpu(tt)

        if !self._inv.target.mcpu.is_empty() {
            var unsafe *sti = T->createMCSubtargetInfo(
                tt,
                kairo::sref(r""),
                kairo::sref(r""),
            )

            finally {
                @cxx::delete sti
            }

            if !sti->isCPUStringValid(kairo::sref(self._inv.target.mcpu)) {
                self._diag->report(
                    DiagID::P006E,
                    f"unknown target CPU '{self._inv.target.mcpu}' for target '{t->effective_triple}'",
                ).emit()
                self._diag->report(DiagID::P006N, // Maybe add a new diagnostic catogery for this? like Driver?
                    f"run with --print-cpus --target={t->effective_triple} to list valid values").emit()
                self.invocation()->ok = false
                return
            }
        }

        // On x86 --march names a CPU (clang's -march=haswell), so it is
        // checked against the same list before the driver probe forwards it:
        // an unknown name would otherwise reach clang's raw "unknown target
        // CPU" and stop the backend start (I006F). `native` is the clang
        // driver's to resolve. Elsewhere --march is an ISA string
        // (armv8.2-a+crypto, rv64gc) that only clang's per-target parsers
        // read, so it is left to them.
        // --mtune is a CPU name on every target (cc1's -tune-cpu), so it is
        // checked on all of them; a resolved `native` is the host's own name.
        var march = self._inv.target.march.copy()
        var mtune = self._inv.target.mtune.copy()
        if "mtune " in self._inv.target.native_cpu {
            mtune = ""
        }

        var names = [march, mtune]
        var flags = ["--march", "--mtune"]
        for var i = 0; i < 2; i += 1 {
            var name = names[i].copy()
            if name.is_empty() || name == "native" || (i == 0 && !t->is_x86) {
                continue
            }

            var unsafe *xsti = T->createMCSubtargetInfo(
                tt,
                kairo::sref(r""),
                kairo::sref(r""),
            )

            finally {
                @cxx::delete xsti
            }

            if !xsti->isCPUStringValid(kairo::sref(name)) {
                self._diag->report(
                    DiagID::P006E,
                    f"unknown target CPU '{name}' given to {flags[i]} for target '{t->effective_triple}'",
                ).emit()
                var hint = if (i == 0) => ("on x86 --march names a CPU; ") else => ("")
                self._diag->report(
                    DiagID::P006N,
                    f"{hint}run with --print-cpus --target={t->effective_triple} to list valid values",
                ).emit()
                self.invocation()->ok = false
                return
            }
        }
    }

    /// A build for the machine it runs on targets that machine's CPU.
    ///
    /// With no --target, --march or --mcpu, x86-64 code is compiled for the
    /// highest x86-64 level the host has (x86-64-v2, -v3 or -v4: the level,
    /// not every feature of the CPU, so the program runs on any CPU of that
    /// level) and tuned for the host's CPU unless --mtune names another.
    /// AArch64 code is compiled as clang's -mcpu=native compiles it. Both
    /// are written into the options --march and --mtune fill, so the driver
    /// probe, the C and C++ inputs, the runtime's objects and the cache keys
    /// follow as they do for the flags.
    ///
    /// Everything else keeps the target's own default CPU: a --target build
    /// (the host says nothing about the machine the program will run on),
    /// `--mcpu baseline`, a triple --m32 or --m64 moved off the host's
    /// architecture, and the other architectures.
    prot fn _apply_host_cpu(self, const tt: llvm::Triple) {
        var *tg = &self.invocation()->target
        if !tg->triple.is_empty()
            || tg->cpu_baseline
            || !tg->march.is_empty()
            || !tg->mcpu.is_empty() {
            return
        }

        var host = llvm::Triple(llvm::sys::getProcessTriple())
        if tt.getArch() != host.getArch() {
            return
        }

        if tt.getArch() == llvm::Triple::x86_64 {
            var level = x86_64_level(host_cpu_features())
            if level > 1 {
                tg->march = x86_64_level_name(level)
            }

            if tg->mtune.is_empty() {
                tg->mtune = host_cpu_name()
            }

            tg->host_cpu = x86_64_level_name(level) + " " + tg->mtune.copy()
        } else if tt.isAArch64() {
            tg->driver_mcpu = "native"
            tg->host_cpu    = "native " + host_cpu_key()
        }
    }

    /// The one llvm::Triple -> ObjectFormat switch, for the target facts
    /// (_apply_invocation) and --print-target-info alike.
    prot static fn _object_format_of(const tt: llvm::Triple) -> ObjectFormat {
        var f = ObjectFormat::Unknown
        match tt.getObjectFormat() {
            case llvm::Triple::COFF {
                f = ObjectFormat::Coff
            } case llvm::Triple::ELF {
                f = ObjectFormat::Elf
            } case llvm::Triple::MachO {
                f = ObjectFormat::MachO
            } case llvm::Triple::Wasm {
                f = ObjectFormat::Wasm
            } case llvm::Triple::XCOFF {
                f = ObjectFormat::Xcoff
            } case llvm::Triple::GOFF {
                f = ObjectFormat::Goff
            } case llvm::Triple::DXContainer {
                f = ObjectFormat::DxContainer
            } case llvm::Triple::SPIRV {
                f = ObjectFormat::Spirv
            } default {
                f = ObjectFormat::Unknown
            }
        }

        return f
    }

    /// Fill TargetOptions' `long double` block and int64_t spelling from
    /// clang::TargetInfo for `tt`, the same post -m32/-m64 Triple the rest
    /// of the derived facts came from.
    ///
    /// Asked of clang, not a triple list: both are ABI decisions clang already
    /// makes per triple, and every hand-written approximation has been wrong
    /// somewhere: "is x86" for x87 on MSVC (binary64) and Android
    /// (binary128), "64-bit and not Windows" for `long` int64_t on Darwin,
    /// which is LP64 and still spells it `long long`. The TargetInfo is
    /// throwaway: only the answers are kept, so Config/ and Sema still
    /// never see clang.
    priv fn _fill_clang_type_facts(self, const tt: llvm::Triple) {
        var *t = &self.invocation()->target

        var dopts = clang::DiagnosticOptions()
        var diags = clang::DiagnosticsEngine(
            clang::DiagnosticIDs::create(),
            &dopts,
            @cxx::new clang::IgnoringDiagConsumer(),
            true,
        )

        var topts = cxx::std::make_shared<clang::TargetOptions>()
        topts->Triple = tt.getTriple()
        topts->ABI    = kairo::std::to_std_string(t->mabi)
        var ti = llvm::IntrusiveRefCntPtr<clang::TargetInfo>(
            clang::TargetInfo::CreateTargetInfo(&diags, &*topts),
        )

        // An ABI may be valid only with CPU features this does not pass
        // (aapcs-soft without an FPU), and the backend judges it with them:
        // the triple's own ABI answers then.
        if ti.get() == &null && !t->mabi.is_empty() {
            topts->ABI = kairo::std::to_std_string("")
            ti = llvm::IntrusiveRefCntPtr<clang::TargetInfo>(
                clang::TargetInfo::CreateTargetInfo(&diags, &*topts),
            )
        }

        // No TargetInfo means clang does not know the triple, and the
        // lookupTarget check right after this reports P004F and fails the
        // invocation. Fall back to the ISA so f80 does not add a second,
        // misleading error on top of that one.
        if ti.get() == &null {
            t->long_double_is_x87 = t->is_x86
            t->int64_is_long      = t->pointer_width == 64 && !tt.isOSWindows()
            t->usize_is_fixed     = !tt.isOSDarwin()
            t->isize_is_fixed     = !tt.isOSDarwin()
            if tt.isOSDarwin() {
                t->size_type_cxx    = "unsigned long"
                t->ptrdiff_type_cxx = "long"
            }

            t->wchar_bits = if (tt.isOSWindows()) => (16) else => 32
            t->long_bits = if (tt.isOSWindows() || t->pointer_width != 64) => (32) else => 64
            return
        }

        kairo::supply_floats(&*ti, self.invocation()->soft_float())

        // CanonicalTypes spells i64/u64 from this. Any other answer than
        // `long` is `long long`: no target clang knows makes int64_t an `int`.
        t->int64_is_long = ti->getInt64Type() == clang::TargetInfo::SignedLong

        // RedeclMerge folds usize/isize into the fixed-width pair for the C++
        // collision check only when size_t / ptrdiff_t ARE that pair. Compared
        // as clang's IntType against the type kairo SPELLS for u<pw>/i<pw>:
        // Int64Type for 64 (the same answer int64_is_long came from, so u64's
        // spelling and size_t's cannot drift apart), `int` and `short` below
        // that (BuiltinTable's fixed rows). NOT getIntTypeByWidth: that walks
        // char/short/int/long/long long and answers `long` for 64 on every
        // LP64 target, Darwin included, where Int64Type is `long long` --
        // which is exactly the case this exists to tell apart.
        var pw_bits = ti->getPointerWidth(clang::LangAS::Default)
        // The architecture's width is not the ABI's on x32 and MIPS n32:
        // 64-bit registers under 32-bit pointers.
        t->pointer_width = pw_bits as usize
        var want_u: clang::TargetInfo::IntType = clang::TargetInfo::NoInt
        var want_s: clang::TargetInfo::IntType = clang::TargetInfo::NoInt
        if pw_bits == 64 {
            want_u = ti->getUInt64Type()
            want_s = ti->getInt64Type()
        }

        if pw_bits == 32 {
            want_u = clang::TargetInfo::UnsignedInt
            want_s = clang::TargetInfo::SignedInt
        }

        if pw_bits == 16 {
            want_u = clang::TargetInfo::UnsignedShort
            want_s = clang::TargetInfo::SignedShort
        }

        t->usize_is_fixed = ti->getSizeType() == want_u
        t->isize_is_fixed = ti->getPtrDiffType(clang::LangAS::Default) == want_s
        if !t->usize_is_fixed {
            t->size_type_cxx = CompilerInstance::_cxx_int_name(
                ti->getSizeType(),
            )
        }

        if !t->isize_is_fixed {
            t->ptrdiff_type_cxx = CompilerInstance::_cxx_int_name(
                ti->getPtrDiffType(clang::LangAS::Default),
            )
        }

        var *fmt          = &ti->getLongDoubleFormat()
        var is_x87        = fmt == &llvm::APFloat::x87DoubleExtended()
        var name:  string = "an unrecognized format"
        if is_x87 {
            name = "x87 extended"
        }

        if fmt == &llvm::APFloat::IEEEdouble() {
            name = "binary64"
        }

        if fmt == &llvm::APFloat::IEEEquad() {
            name = "binary128"
        }

        if fmt == &llvm::APFloat::PPCDoubleDouble() {
            name = "IBM double-double"
        }

        t->long_double_is_x87   = is_x87
        t->long_double_fmt_name = name.copy()
        t->long_double_bits     = (ti->getLongDoubleWidth() as usize)
        t->long_double_align    = (ti->getLongDoubleAlign() as usize)
        t->has_float128         = ti->hasFloat128Type()
        t->wchar_bits           = (ti->getWCharWidth() as usize)
        t->long_bits            = (ti->getLongWidth() as usize)
        t->bitint_max_width     = (ti->getMaxBitIntWidth() as usize)
        _fill_builtin_align(t, ti.get())
    }
}

/// TargetOptions::builtin_align from `ti`: each builtin's row is the alignment
/// clang gives the C++ type it lowers to. The rows left 0 (F80, which
/// long_double_align covers, and the builtins lowered to Kairo classes) keep
/// the width rule.
priv fn _fill_builtin_align(t: *TargetOptions, ti: unsafe *clang::TargetInfo) {
    var n: usize   = (BuiltinKind::COUNT as u8 as usize)
    var a: [usize]
    a.resize(n, 0 as usize)
    var ch = (ti->getCharAlign() as usize)
    var i64_a = if (t->int64_is_long) => ((ti->getLongAlign() as usize))
                else => (ti->getLongLongAlign() as usize)
    var ptr_a = (ti->getTypeAlign(ti->getSizeType()) as usize)
    a[BuiltinKind::Bool as u8 as usize]    = (ti->getBoolAlign() as usize)
    a[BuiltinKind::I8 as u8 as usize]      = ch
    a[BuiltinKind::U8 as u8 as usize]      = ch
    a[BuiltinKind::Byte as u8 as usize]    = ch
    a[BuiltinKind::CChar as u8 as usize]   = ch
    a[BuiltinKind::CChar8 as u8 as usize]  = ch
    a[BuiltinKind::I16 as u8 as usize]     = (ti->getShortAlign() as usize)
    a[BuiltinKind::U16 as u8 as usize]     = (ti->getShortAlign() as usize)
    a[BuiltinKind::CChar16 as u8 as usize] = (ti->getChar16Align() as usize)
    a[BuiltinKind::I32 as u8 as usize]     = (ti->getIntAlign() as usize)
    a[BuiltinKind::U32 as u8 as usize]     = (ti->getIntAlign() as usize)
    a[BuiltinKind::Char as u8 as usize]    = (ti->getChar32Align() as usize)
    a[BuiltinKind::CWChar as u8 as usize]  = (ti->getWCharAlign() as usize)
    a[BuiltinKind::I64 as u8 as usize]     = i64_a
    a[BuiltinKind::U64 as u8 as usize]     = i64_a
    a[BuiltinKind::I128 as u8 as usize]    = (ti->getInt128Align() as usize)
    a[BuiltinKind::U128 as u8 as usize]    = (ti->getInt128Align() as usize)
    a[BuiltinKind::I256 as u8 as usize]    = (ti->getBitIntAlign(256) as usize)
    a[BuiltinKind::U256 as u8 as usize]    = (ti->getBitIntAlign(256) as usize)
    a[BuiltinKind::I512 as u8 as usize]    = (ti->getBitIntAlign(512) as usize)
    a[BuiltinKind::U512 as u8 as usize]    = (ti->getBitIntAlign(512) as usize)
    a[BuiltinKind::USize as u8 as usize]   = ptr_a
    a[BuiltinKind::ISize as u8 as usize]   = ptr_a
    a[BuiltinKind::F16 as u8 as usize]     = (ti->getHalfAlign() as usize)
    a[BuiltinKind::BF16 as u8 as usize]    = (ti->getBFloat16Align() as usize)
    a[BuiltinKind::F32 as u8 as usize]     = (ti->getFloatAlign() as usize)
    a[BuiltinKind::F64 as u8 as usize]     = (ti->getDoubleAlign() as usize)
    if ti->hasFloat128Type() {
        a[BuiltinKind::F128 as u8 as usize] = (ti->getFloat128Align() as usize)
    }

    t->builtin_align = a
}
