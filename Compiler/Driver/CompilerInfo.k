/// --- The Kairo Project ------------------------ Driver/CompilerInfo.k --- ///
///
///   CompilerInstance, part: the info queries. Everything the driver
///   answers without compiling: --help, --version, --explain, and the
///   --print-* family (targets, cpus, target info, dirs, clang args, the
///   clang-to-kairo flag map). An `extend` of the class in
///   CompilerInstance.k (Driver/module.k).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c" import "string.h"
ffi "c++" import "llvm/ADT/StringExtras.h"
ffi "c++" import "llvm/TargetParser/Triple.h"
ffi "c++" import "llvm/MC/TargetRegistry.h"
ffi "c++" import "llvm/MC/MCSubtargetInfo.h"
ffi "c++" import "llvm/Target/TargetMachine.h"
ffi "c++" import "llvm/Target/TargetOptions.h"
ffi "c++" import "llvm/Support/CodeGen.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Shims.hh"
ffi "c++" import "Native/LlvmCompat.hh" // subtarget_info, cpu_key, feature_key
ffi "c++" import "vector"
ffi "c++" import "string"
ffi "c++" import "utility"
ffi "c++" import "algorithm"
ffi "c++" import "optional"

import API::Link::Link
import API::LinkDiag::LinkMessage
import API::LinkJob::LinkJob
import API::Toolchain::Toolchain
import Command::Command::Command
import Command::FlagRegistry::register_kairo_flags
import Command::FlagTranslator::FlagTranslator
import Config::CodeGen::CodeGenOptions
import Config::Diagnostic::DiagnosticOptions
import Config::ResourceLayout::ResourceLayout
import Config::Target::object_format_name
import Diagnostic::Code::{
    DiagCode,
    diag_from_bare_code,
    diag_from_code,
}
import Diagnostic::Registry::{
    DiagID,
    diag_explain,
}
import Driver::CompilerCache
import Driver::CompilerGraph
import Driver::CompilerInstance::CompilerInstance
import Driver::CompilerLink
import Driver::CompilerNative
import Driver::CompilerSetup
import Driver::InputKinds::{
    InputClass,
    classify_input,
}
import Interop::Clang::ClangBackend::ClangBackend
import Interop::Clang::ClangJobs::ClangJobs
import Interop::Clang::Subtarget::check_target_levels
import Native::ObjCache::objcache_clang_version
import Native::Shims::kairo_version
import Native::Types::thread_model_cstr
import Optimize::KairoPass::pass_point_name
import Optimize::PassRegistry::{
    kairo_pass_runs,
    kairo_passes,
}
import Support::Ascii::copy_strings
import Support::ExitCodes::{
    EXIT_FAILURE,
    EXIT_OK,
}
import Support::FileIO::Path::Path
import Support::ShellQuote::shell_quote
import Support::TermRenderer::TermRenderer
import Sysroot::Cache::SysCache
import Sysroot::Names::{
    SysNames,
    SysTarget,
    glibc_default_version,
}
import std::env
import std::io

extend CompilerInstance {
    /// No-op when the instance was built from an invocation: there is no flag
    /// table to describe and no argv[0] to name in the USAGE line.
    fn print_help(self) {
        if self._cmd == &null {
            return
        }

        self._cmd->print_help(self.invocation()->args.get_bool("help-hidden"))
    }

    fn print_version(self) {
        var ver = kairo_version()
        io::println(f"installed version: {ver}")
        // "target" is what this run would compile for (--target when given),
        // "host" is the machine running the compiler; reporting only the host
        // misled anyone checking a cross invocation.
        io::println(f"target triple:     {self._effective_triple()}")
        io::println(f"host triple:       {self.get_target_triple()}")
        io::println(
            f"thread model:      {string(unsafe ((thread_model_cstr() as unsafe *const u8) as *const u8))}",
        )

        io::println(f"installed at:      {Path::parent_of(env::exe_path())}")
        var sr = self._version_sysroot()
        if sr.is_empty() {
            sr = "could not find associated sysroot"
        }

        io::println(f"sysroot:           {sr}")
    }

    /// kcc's --version (stdout) and -v (stderr): clang's four-line banner,
    /// which build systems read to identify a clang. CMake's ASM compiler id
    /// matches "clang version" in it and meson looks for "clang", so line one
    /// is clang's text with "kcc-" joined to it ("kcc-clang version"), which
    /// both still match. Its number is clang's, the one -dumpversion and the
    /// __clang_*__ macros report; kcc's own version follows in parentheses.
    /// Target is the triple a compile would use, as -dumpmachine prints it.
    fn print_kcc_banner(self, to_stderr: bool) {
        var ver = kairo_version()

        var lines: [string]
        lines.push(f"kcc-{objcache_clang_version()} ({ver})")
        lines.push(f"Target: {self._effective_triple()}")
        lines.push(
            f"Thread model: {string(unsafe ((thread_model_cstr() as unsafe *const u8) as *const u8))}",
        )

        lines.push(f"InstalledDir: {Path::parent_of(env::exe_path())}")
        for *l in lines {
            if to_stderr {
                io::eprintln(*l)
            } else {
                io::println(*l)
            }
        }
    }

    /// The sysroot this run would compile against: the bundled one for the
    /// target (_use_bundled_sysroot's lookup, without its validation), else
    /// --sysroot, else "".
    priv fn _version_sysroot(self) -> string {
        // --sysroot-exact names the root as given (_use_bundled_sysroot).
        if self.invocation()->args.get_bool("sysroot-exact")
            && !self.invocation()->target.sysroot.is_empty() {
            return self.invocation()->target.sysroot.copy()
        }

        var want = self._sysroot_target()
        if !want.is_empty() {
            var dir = self._bundled_sysroot_dir(want)
            if !dir.is_empty() {
                return dir
            }

            // Then the generator's cache, as the --target hook looks: never
            // a build, --version only reports.
            if self.invocation()->target.sysroot.is_empty() {
                var tgt             = SysTarget{}
                var cands: [string]
                var why             = ""
                var name            = want.copy()
                if SysNames::parse(
                    want,
                    glibc_default_version(),
                    &tgt,
                    &cands,
                    &why,
                ) {
                    name = tgt.name.copy()
                }

                var cache = SysCache(SysCache::default_root())
                if !cache.root.is_empty() {
                    var cached = cache.lookup(name)
                    if !cached.is_empty() {
                        return cached
                    }
                }
            }
        }

        return self.invocation()->target.sysroot.copy()
    }

    /// Resolves and renders the long-form explanation for a diagnostic code.
    /// Returns 1 if the code is unknown.
    fn run_explain(self) -> i32 {
        var code = self.invocation()->args.get_string("explain")

        // Spaces and C0 whitespace (" \t\n\r\f\v") trimmed from both ends; a
        // code of nothing else is left as given.
        var first: usize = 0
        var last:  usize = code.size()
        while first < last
            && (code.data()[first] == (' ' as u8)
                || (code.data()[first] >= ('\t' as u8) && code.data()[first] <= ('\r' as u8))) {
            first += 1
        }

        if first < last {
            while code.data()[last - 1] == (' ' as u8)
                || (code.data()[last - 1] >= ('\t' as u8)
                    && code.data()[last - 1] <= ('\r' as u8)) {
                last -= 1
            }

            code = code[first..last].copy()
        }

        var diag_id = diag_from_code(code)
        var explain = diag_explain(diag_id)
        if explain.is_empty() && (code.ends_with("E") || code.ends_with("F")) {
            // A warning raised to an error prints the error's letter, and its
            // entry is the warning's
            diag_id = diag_from_code(code[0..code.size() - 1].copy() + "W")
            explain = diag_explain(diag_id)
            if !explain.is_empty() {
                var name = DiagCode(diag_id) as string
                var raised = f"{code} is the warning {name}, raised to an error. `-W {name}` makes it a warning again, `-A {name}` allows it."
                explain = f"{raised}\n\n{explain}"
            }
        }

        if explain.is_empty() {
            // SC028 without its severity letter: the explained codes of that
            // number, one or an error that names them.
            var bare = diag_from_bare_code(code)
            if bare.size() == 1 {
                diag_id = bare[0]
                explain = diag_explain(diag_id)
            } else if bare.size() > 1 {
                var names = ""
                for var k: usize = 0; k < bare.size(); ++k {
                    if k != 0 {
                        names += ", "
                    }

                    names += DiagCode(bare[k]) as string
                }

                io::eprintln(
                    f"error: ambiguous diagnostic code '{code}': {names}",
                )

                return EXIT_FAILURE
            }
        }

        if explain.is_empty() {
            io::eprintln(f"error: unknown diagnostic code '{code}'")
            return EXIT_FAILURE
        }

        // Colour only where diagnostics get it: a terminal, no --no-color and
        // no NO_COLOR. The invocation's own diag options are unset here (a
        // bare --explain has no input, so the flags do not build one), hence
        // the same decision is taken from the parsed flags.
        var dopts = DiagnosticOptions::from_args(&self.invocation()->args)
        var r     = TermRenderer(!dopts.no_color, 80)
        io::println(f"{r.render(explain)}")
        return EXIT_OK
    }

    //  --print-targets

    /// Lists all targets registered in this LLVM build. Mirrors `llc -version`'s
    /// "Registered Targets" section.
    fn print_targets(self) -> i32 {
        io::println("Registered targets:")

        // collect into a vector so we can sort and align the output
        var rows:     [(string, string)]
        var max_name: usize              = 0

        for T in llvm::TargetRegistry::targets() {
            rows.push(
                (
                    string(
                        unsafe ((T.getName() as unsafe *const u8) as *const u8),
                    ),
                    string(
                        unsafe ((T.getShortDescription() as unsafe *const u8) as *const u8),
                    ),
                ),
            )

            var len: usize = strlen(T.getName())
            if len > max_name {
                max_name = len
            }
        }

        rows.sort_by(
            fn (a: *const (string, string), b: *const (string, string)) || -> Ordering = a->0 <=> b->0,
        )

        for *row in rows {
            var out = f"  {row->0}"
            for var i: usize = row->0.size(); i < max_name + 2; ++i {
                out += " "
            }

            out += f"- {row->1}"
            io::println(f"{out}")
        }

        return EXIT_OK
    }

    /// the registered target for `tt` (`triple` normalized), for
    /// the info queries; &null after reporting P004F.
    priv fn _info_target(self, const triple: string, tt: *llvm::Triple) -> unsafe *llvm::Target {
        var err: cxx::std::string
        var t: unsafe *llvm::Target = unsafe (llvm::TargetRegistry::lookupTarget(*tt, &err) as unsafe *llvm::Target)
        if t != &null {
            return t
        }

        // _apply_invocation already reported this triple (and cleared ok)
        // when it resolved the target; a second P004F here printed the same
        // line twice.
        if self.invocation()->ok {
            self._diag->report(
                DiagID::P004F,
                f"unknown target triple '{triple}': {kairo::std::from_std_string<string>(err)}",
            ).emit()
        }

        // Info queries exit before execute(), so nothing else drains the
        // engine; without this the error is built and never printed.
        self.flush_errors()
        return &null
    }

    /// A TargetMachine for `T` on `tt`.
    ///
    /// `cpu` names the CPU, with no features; the caller deletes the
    /// result. &null after reporting P005F.
    priv fn _info_target_machine(self,
                                 t:            unsafe *llvm::Target,
                                 tt:           *llvm::Triple,
                                 const triple: string,
                                 const cpu:    string) -> unsafe *llvm::TargetMachine {
        var opts: llvm::TargetOptions
        var tm: unsafe *llvm::TargetMachine = t->createTargetMachine(
            *tt,
            kairo::sref(cpu),
            /*Features=*/kairo::sref(r""),
            opts,
            cxx::std::optional<llvm::Reloc::Model>(cxx::std::nullopt)
        )

        if tm == &null {
            self._diag->report(
                DiagID::P005F,
                f"failed to create TargetMachine for '{triple}'",
            ).emit()
            self.flush_errors() // as _info_target: nothing else drains the engine
        }

        return tm
    }

    /// The CPU a compile with this invocation targets.
    ///
    /// Read off the last `-target-cpu` of the shared cc1 line
    /// (ClangBackend::invocation_args), so it is the CPU --print-clang-args
    /// shows. "" when the line names none (AVR without `-mmcu`) or the
    /// invocation was refused (an unknown --mcpu, P006E), which leaves no
    /// CPU a compile would use.
    priv fn _compile_cpu(self) -> string {
        if !self.invocation()->ok {
            return ""
        }

        // The driver probe's own warnings (AVR's "no target
        // microcontroller") are a compile's to say, not this query's.
        var cfg = self._backend_config()
        cfg.driver_words.push("-w")
        var *be = @create ClangBackend(self._sm, cfg)

        finally {
            @destroy be
        }

        // The last one: --mcpu is placed after the driver's default, and
        // cc1 takes the last -target-cpu it is given.
        var cpu  = ""
        var args = be->invocation_args()
        for var i: usize = 0; i + 1 < args.size(); ++i {
            if args[i] == "-target-cpu" {
                cpu = args[i + 1].copy()
            }
        }

        return cpu
    }

    //  --print-cpus

    /// Lists CPUs supported by the effective target. Uses --target if given,
    /// otherwise the host triple. Mirrors `llc -mtriple=X -mcpu=help`.
    fn print_cpus(self) -> i32 {
        var triple = self._effective_triple()
        var llvm_triple = llvm::Triple(
            llvm::Triple::normalize(kairo::sref(triple)),
        )

        var unsafe *t = self._info_target(triple, &llvm_triple)
        if t == &null {
            return EXIT_FAILURE
        }

        var unsafe *tm = self._info_target_machine(
            t,
            &llvm_triple,
            triple,
            "generic",
        )

        if tm == &null {
            return EXIT_FAILURE
        }

        finally {
            @cxx::delete tm
        }

        var sti: unsafe *const llvm::MCSubtargetInfo = kairo::llvm_compat::subtarget_info(
            tm,
        )

        if sti == &null {
            self._diag->report(
                DiagID::P005F,
                f"no subtarget info for '{string(triple.data())}'",
            ).emit()
            return EXIT_FAILURE
        }

        io::println(f"Available CPUs for target '{string(triple.data())}':")

        var cpu_rows: [string]
        var max_cpu:  usize    = 0

        // By address: from LLVM 23 the rows are not copyable.
        var cpus = sti->getAllProcessorDescriptions()
        for ci in 0..cpus.size() {
            var unsafe *key = kairo::llvm_compat::cpu_key(unsafe &cpus[ci])
            cpu_rows.push(
                string(unsafe ((key as unsafe *const u8) as *const u8)),
            )

            var len: usize = strlen(key)
            if len > max_cpu {
                max_cpu = len
            }
        }

        cpu_rows.sort()

        for *row in cpu_rows {
            io::println(f"  {*row}")
        }

        io::println("")
        io::println("Available features:")

        var feat_rows: [(string, string)]
        var max_feat:  usize              = 0

        var feats = sti->getAllProcessorFeatures()
        for fi in 0..feats.size() {
            var unsafe *d  = kairo::llvm_compat::feature_desc(unsafe &feats[fi])
            var unsafe *fk = kairo::llvm_compat::feature_key(unsafe &feats[fi])
            var key = string(unsafe ((fk as unsafe *const u8) as *const u8))

            if d != &null && *d != 0x00 {
                feat_rows.push(
                    (key, string(unsafe ((d as unsafe *const u8) as *const u8))),
                )
            } else {
                feat_rows.push((key, ""))
            }

            var len: usize = strlen(fk)
            if len > max_feat {
                max_feat = len
            }
        }

        feat_rows.sort_by(
            fn (a: *const (string, string), b: *const (string, string)) || -> Ordering = a->0 <=> b->0,
        )

        for *row in feat_rows {
            var out = f"  {row->0}"
            for var i: usize = row->0.size(); i < max_feat + 2; ++i {
                out += " "
            }

            if row->1.size() > 0 {
                out += f"- {row->1}"
            }

            io::println(f"{out}")
        }

        return EXIT_OK
    }

    //  --print-target-info

    /// Prints the target a compile with the same flags uses.
    ///
    /// Triple, architecture, ABI, pointer width, endianness, object format,
    /// data layout and CPU, after --target (else the default target), --m32 /
    /// --m64, --mcpu and --march. The CPU line says which CPU it is: `CPU`
    /// for --mcpu, `Host CPU` (and `Tune CPU`) for the host CPU default of
    /// a build for this machine, `Default CPU` for the target's own.
    fn print_target_info(self) -> i32 {
        var triple = self._effective_triple()
        var llvm_triple = llvm::Triple(
            llvm::Triple::normalize(kairo::sref(triple)),
        )

        var unsafe *t = self._info_target(triple, &llvm_triple)
        if t == &null {
            return EXIT_FAILURE
        }

        var full_triple: string = kairo::std::from_std_string<string>(
            llvm_triple.getTriple(),
        )

        var arch:        llvm::StringRef = llvm_triple.getArchName()
        var vendor:      llvm::StringRef = llvm_triple.getVendorName()
        var os_name:     llvm::StringRef = llvm_triple.getOSName()
        var environment: llvm::StringRef = llvm_triple.getEnvironmentName()

        var endian: string = if (llvm_triple.isLittleEndian()) => ("little") else => "big"

        var os_family: string
        if llvm_triple.isOSLinux() {
            os_family = "linux"
        } else if llvm_triple.isOSDarwin() {
            os_family = "darwin"
        } else if llvm_triple.isOSWindows() {
            os_family = "windows"
        } else if llvm_triple.isOSFreeBSD() {
            os_family = "freebsd"
        } else if llvm_triple.isOSWASI() {
            os_family = "wasi"
        } else if llvm_triple.isOSBinFormatELF() {
            os_family = "elf (other)"
        } else if llvm_triple.isOSBinFormatMachO() {
            os_family = "macho (other)"
        } else {
            os_family = "unknown"
        }

        var obj_format = object_format_name(
            CompilerInstance::_object_format_of(llvm_triple),
        )

        io::println(f"Triple:          {full_triple}")
        io::println(
            f"Architecture:    {string(unsafe ((arch.data() as unsafe *const u8) as *const u8), arch.size())}",
        )

        io::println(
            f"Vendor:          {string(unsafe ((vendor.data() as unsafe *const u8) as *const u8), vendor.size())}",
        )

        io::println(
            f"OS:              {string(unsafe ((os_name.data() as unsafe *const u8) as *const u8), os_name.size())}",
        )

        io::println(
            f"Environment:     {string(unsafe ((environment.data() as unsafe *const u8) as *const u8), environment.size())}",
        )

        io::println(
            f"Pointer width:   {self.invocation()->target.pointer_width}-bit",
        )

        io::println(f"Endianness:      {endian}")
        io::println(f"OS family:       {os_family}")
        io::println(f"Object format:   {obj_format}")

        // The CPU and data layout a compile with these flags uses: the
        // -target-cpu of the cc1 line every compile copies (--mcpu, --march
        // or clang's default for the triple), else the target machine's
        // own name for LLVM's generic CPU.
        var cpu = self._compile_cpu()
        var unsafe *tm = self._info_target_machine(
            t,
            &llvm_triple,
            triple,
            if cpu.is_empty() => "generic" else => cpu.copy(),
        )

        if tm == &null {
            return EXIT_FAILURE
        }

        finally {
            @cxx::delete tm
        }

        var data_layout: string = kairo::std::from_std_string<string>(
            tm->createDataLayout().getStringRepresentation(),
        )

        if cpu.is_empty() {
            var tm_cpu: llvm::StringRef = tm->getTargetCPU()
            cpu = string(
                unsafe ((tm_cpu.data() as unsafe *const u8) as *const u8),
                tm_cpu.size(),
            )
        }

        io::println(f"Data layout:     {data_layout}")
        // An explicit --mcpu is the CPU in use, not the target's default;
        // so is the host's under the host CPU default, which is tuned for
        // separately on x86-64 (the CPU there is a level).
        var *tg = &self.invocation()->target
        if !tg->mcpu.is_empty() {
            io::println(f"CPU:             {cpu}")
        } else if !tg->host_cpu.is_empty() {
            io::println(f"Host CPU:        {cpu}")
            if !tg->mtune.is_empty() && tg->mtune != cpu {
                io::println(f"Tune CPU:        {tg->mtune}")
            }
        } else {
            io::println(f"Default CPU:     {cpu}")
        }

        return EXIT_OK
    }

    /// Handles info-query flags: each --print-* flag runs its print_* function.
    fn run_info_query(self) -> i32 {
        if self.invocation()->args.get_bool("print-targets") {
            return self.print_targets()
        }

        if self.invocation()->args.get_bool("print-cpus") {
            return self.print_cpus()
        }

        if self.invocation()->args.get_bool("print-target-info") {
            return self.print_target_info()
        }

        if self.invocation()->args.get_bool("print-dirs") {
            return self.print_dirs()
        }

        if self.invocation()->args.get_bool("print-clang-args") {
            return self.print_clang_args(false)
        }

        if self.invocation()->args.get_bool("print-jobs") {
            return self.print_clang_args(true)
        }

        if self.invocation()->args.get_bool("print-from-clang") {
            return self.print_from_clang()
        }

        if self.invocation()->args.get_bool("print-clang-query") {
            return self.print_clang_query()
        }

        if self.invocation()->args.get_bool("print-runtimes-revision") {
            io::println(
                f"{string(unsafe ((kairo::runtimes_revision_string() as unsafe *const u8) as *const u8))}",
            )

            return EXIT_OK
        }

        if self.invocation()->args.get_bool("print-kairo-passes") {
            return self.print_kairo_passes()
        }

        if self.invocation()->args.get_bool("check-target-levels") {
            var lines = check_target_levels(
                self._effective_triple(),
                self.invocation()->args.get_string("check-target-levels-drop"),
            )

            var bad = false
            for *l in lines {
                io::println(f"{*l}")
                if l->starts_with("mismatch ") || l->starts_with("no backend ") {
                    bad = true
                }
            }

            return if (bad) => (EXIT_FAILURE) else => EXIT_OK
        }

        return EXIT_OK
    }

    //  --print-kairo-passes

    /// One line per Kairo pass (Optimize/PassRegistry.k): its name, its
    /// point in LLVM's pipeline, and `on` or `off` at this command line's
    /// -O and --disable-kairo-pass. The options are read from the flags
    /// themselves, which an info query without inputs still has. Exit 1,
    /// listing nothing, when --disable-kairo-pass names no pass.
    fn print_kairo_passes(self) -> i32 {
        // A parse that succeeded had its names checked, and reported, when
        // the invocation was adopted; one that failed (no inputs) did not.
        var cg = CodeGenOptions::from_args(&self.invocation()->args)
        var names_ok = if self.invocation()->args.ok => self.invocation()->ok
                       else => self.kairo_pass_names_ok(cg.kairo_pass_off)
        if !names_ok {
            self.flush_errors()
            return EXIT_FAILURE
        }

        var size_level: i32 = 0
        if cg.opt_size_z {
            size_level = 2
        } else if cg.opt_size {
            size_level = 1
        }

        var passes = kairo_passes()
        for *p in passes {
            var on = kairo_pass_runs(
                *p,
                cg.opt_level,
                size_level,
                cg.kairo_pass_off,
                cg.f_unroll_loops != 0,
            )

            var state = if on => "on" else => "off"
            var point = pass_point_name((*p).point)
            io::println(f"{(*p).name:<16} {point:<24} {state}")
        }

        return EXIT_OK
    }

    //  --print-dirs

    /// Resolves the link toolchain for the effective target and sysroot and
    /// prints where everything was found. Exit 1 if resolution failed.
    fn print_dirs(self) -> i32 {
        var tc                  = Toolchain()
        var msgs: [LinkMessage]
        var ok = tc.resolve(
            &self.invocation()->target,
            &self.invocation()->linker,
            &msgs,
        )

        for *line in tc.describe() {
            io::println(f"{*line}")
        }

        self._report_link(msgs)
        // Info queries return before execute(), so nothing else drains the
        // engine; without this a failed resolve exits 1 silently.
        self.flush_errors()
        return if (ok) => (EXIT_OK) else => EXIT_FAILURE
    }

    //  --print-clang-args

    /// Prints the cc1 invocation every compile copies, as one shell line:
    /// `clang -cc1` and the arguments, each quoted when the shell would
    /// split or expand it. The input is a placeholder; a real compile hands
    /// clang each TU as an in-memory buffer. Builds the backend's
    /// configuration and starts nothing.
    //  --print-from-clang

    /// the reverse map, made visible: the clang command line given as
    /// the inputs (after `--`) as kairo CLI words, and the words kairo
    /// has no flag for. The kairo words are then parsed by the real
    /// kairo parser, so a row that maps to a flag that does not exist
    /// fails here, not first in kcc.
    ///
    /// Lines, each word shell-quoted; the first two are always printed:
    ///   kairo: <kairo words>
    ///   clang-only: <clang words>
    /// and, for the clang-only words that act past the C/C++ compiles:
    ///   kairo-tus: <the clang words Kairo's own compiles get as well>
    ///   link: <the kairo words kcc adds to its link, or why it refuses one>
    ///   link-met: <the link words kcc's link meets as it is>
    /// Exit 1 if clang's table or kairo's parser rejected a word.
    fn print_from_clang(self) -> i32 {
        var clang_argv          = copy_strings(self.invocation()->input_files)
        var kw:        [string]
        var cw:        [string]
        var err                 = ""
        if !FlagTranslator::from_driver(&clang_argv, &kw, &cw, &err) {
            self._diag->report(DiagID::U014E, err.copy()).emit()
            self.flush_errors()
            return EXIT_FAILURE
        }

        CompilerInstance::_print_word_line("kairo:", kw)
        CompilerInstance::_print_word_line("clang-only:", cw)
        var tus = FlagTranslator::tu_driver_words(cw, false)
        if !tus.is_empty() {
            CompilerInstance::_print_word_line("kairo-tus:", tus)
        }

        // link_words appends to the kairo words, whose --target= it reads.
        var link    = copy_strings(kw)
        var refused = ""
        if !FlagTranslator::link_words(cw, true, &link, &refused) {
            io::println(f"link: refused: {refused}")
        } else if link.size() > kw.size() {
            var added: [string]
            for var i: usize = kw.size(); i < link.size(); ++i {
                added.push(link[i].copy())
            }

            CompilerInstance::_print_word_line("link:", added)
        }

        var met = FlagTranslator::link_met_words(cw)
        if !met.is_empty() {
            CompilerInstance::_print_word_line("link-met:", met)
        }

        var *cmd = @create Command(0, &null, &*self._diag)
        finally {
            @destroy cmd
        }

        register_kairo_flags(cmd)
        // Validated, not run: a placeholder input after `--` (from_driver
        // never emits one) satisfies "at least one input" for a clang line
        // that names only flags.
        var check = kw
        check.push("--")
        check.push("<from-clang>")
        var parsed = cmd->parse_words(check)
        self.flush_errors()
        return if (parsed.ok) => (EXIT_OK) else => EXIT_FAILURE
    }

    /// one line of --print-from-clang: `label`, then each word as a shell
    /// takes it.
    priv static fn _print_word_line(const label: string, const words: [string]) {
        var line = label.copy()
        for const *w in words {
            line = line + " " + shell_quote(w->copy())
        }

        io::println(f"{line}")
    }

    //  --print-clang-query

    /// kcc's answer to the probes build systems send their C compiler
    /// (-dumpversion, -print-resource-dir, --print-libgcc-file-name):
    /// clang's own driver answers, against kairo's target and resource
    /// directory, so the output is what clang prints for this toolchain.
    ///
    /// no input is needed (and none is given, so the "no input
    /// files" error the parser queued is left undrained on purpose:
    /// a probe's stdout is its whole interface).
    fn print_clang_query(self) -> i32 {
        var *be = @create ClangBackend(
            self._sm,
            self._backend_config(),
        )

        finally {
            @destroy be
        }

        var w: [string]
        if !self.invocation()->target.resource_dir.is_empty() {
            self._native_arg(
                &w,
                "-resource-dir=" + self.invocation()->target.resource_dir,
            )
        }

        for *s in *self.invocation()->args.get_list("cxx-flags") {
            w.push(s->copy())
        }

        var exe  = Path::join_str(Path::parent_of(env::exe_path()), "clang")
        var jobs = ClangJobs(be, exe)
        if !jobs.query(w) {
            if !jobs.error.is_empty() {
                self._diag->report(DiagID::U011E, jobs.error.copy()).emit()
            }

            self.flush_errors()
            return EXIT_FAILURE
        }

        return EXIT_OK
    }

    /// `with_link`: --print-jobs, which also prints the planned link.
    fn print_clang_args(self, with_link: bool) -> i32 {
        // A failed parse leaves the invocation at its defaults, so the line
        // would show a target and level the user did not ask for.
        if !self.args_ok() {
            self.flush_errors()
            return EXIT_FAILURE
        }

        var *be = @create ClangBackend(
            self._sm,
            self._backend_config(),
        )

        finally {
            @destroy be
        }

        // --print-jobs (kcc's -###) lists the jobs that run, as clang's does:
        // the Kairo backend's cc1 only when the run compiles Kairo code.
        // _inputs first: _discover_includes, _compiles_kairo and the link's
        // kairo_object_stem and _links_kairo_lib all read it.
        var n_in = self.invocation()->input_files.size()
        if with_link {
            for var i: usize = 0; i < n_in; ++i {
                self._inputs.push(
                    classify_input(
                        self.invocation()->input_files[i],
                        self.invocation()->input_lang(i),
                    ),
                )
            }

            self._discover_includes()
            self._name_files()
        }

        if !with_link || self._compiles_kairo() {
            var line = "clang -cc1"
            for *a in be->invocation_args() {
                line = line + " " + shell_quote(a->copy())
            }

            io::println(f"{line}")
        }

        // Then, per C/C++ input, the cc1 line clang's driver plans for it
        // (its -###), as the input's object would be compiled. Only these
        // run clang's driver. A Kairo-only line sets clang up too when it
        // plans a link, whose handlers the preprocessor's walk finds (below).
        var exe = Path::join_str(Path::parent_of(env::exe_path()), "clang")
        for var i: usize = 0; i < n_in; ++i {
            var k = classify_input(
                self.invocation()->input_files[i],
                self.invocation()->input_lang(i),
            )

            if k.cls != InputClass::Source {
                continue
            }

            var w = self._native_words_for(be, k)
            self._native_arg(&w, "-c")
            self._native_arg(&w, "-x")
            self._native_arg(&w, k.type_name())
            self._native_arg(&w, k.path)
            self._native_arg(&w, "-o")
            self._native_arg(&w, Path(k.path).stem() + self._native_obj_ext())
            var jobs = ClangJobs(be, exe)
            if !jobs.plan(w) {
                if !jobs.error.is_empty() {
                    self._diag->report(DiagID::U011E, f"{k.path}: {jobs.error}").emit()
                }

                self.flush_errors()
                return EXIT_FAILURE
            }

            for *pl in jobs.planned {
                io::println(f"{(*pl)}")
            }
        }

        // Then, for --print-jobs (kcc's -###), the link as the run would
        // plan it, when the run links. Objects are named as the run would write them; a Kairo
        // input's imports are only known after preprocessing, so a graph
        // run lists its entries and the library, not each module it reaches.
        var *lk = &self.invocation()->linker
        if with_link && self.invocation()->plans_link() {
            var job = LinkJob(&self.invocation()->target, lk)
            job.output = self._link_output()
            // The library, on the same gate as execute's build of it: a link
            // with no Kairo code (no Kairo input, no .k included by a C++
            // input, no object carrying the ABI note) does not show it. Without
            // it, the runtime's files the link takes; an input not compiled yet
            // may call for more.
            var lib               = "<kairo-library>"
            var whole             = self._links_kairo_lib()
            var asked:   [string]
            var offered: [string]
            if !whole {
                asked = self._named_runtime([], &offered)
            }

            // The handlers are in the inputs' files and objects, and the
            // walk that finds them needs the preprocessor.
            if whole || !asked.is_empty() {
                self.initialize(Path::cwd())
                self._settle_global_allocator()
            }

            var check = ResourceLayout::check_fail_stem()
            if whole {
                // its runtime objects; with no cache root the run builds no library
                if !CompilerInstance::_cache_root().is_empty() {
                    for *k in self._runtime_sources() {
                        asked.push(Path(k->path).stem())
                    }
                }
            }

            if !(check in asked) && self._checks_end_in_library([]) {
                asked.push(check.copy())
            }

            var rt: [string]
            for const *stem in asked {
                rt.push(ResourceLayout::rt_object(lib.copy(), stem->copy()))
            }

            self._settle_runtime(rt, &job)
            for const *stem in asked {
                self._place_runtime(&job, *stem, f"{lib}/{(*stem)}.o", [])
            }

            if whole {
                job.lazy_objects = [f"{lib}/*.o"]
            }

            for *k in self._inputs {
                // objects of the command line's inputs only; a .k a C++
                // input includes is no input of the link line
                if k->discovered {
                    continue
                }

                if k->cls == InputClass::Source {
                    job.add_object(
                        Path(k->path).stem() + self._native_obj_ext(),
                    )
                } else if k->cls == InputClass::Kairo {
                    job.add_object(
                        self.kairo_object_stem(Path(k->path).stem()) + ".o",
                    )
                } else if k->cls == InputClass::LinkInput {
                    job.add_object(k->path)
                }
            }

            // what a MinGW link takes in their place
            if Toolchain::is_mingw(self._effective_triple()) && !job.lazy_objects.is_empty() {
                job.lazy_archive = f"{lib}/libkairo.a"
            }

            var tc                  = Toolchain()
            var argv: [string]
            var msgs: [LinkMessage]
            finally {
                Link::remove_temps(job)
            }

            var ok = Link::plan(&job, &tc, &argv, &msgs)
            self._report_link(msgs)
            if ok {
                io::println(f"{Link::render(argv)}")
            }
        }

        self.flush_errors()
        return EXIT_OK
    }
}
