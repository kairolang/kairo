/// --- The Kairo Project --------------------- Codegen/CodegenContext.k --- ///
///
/// Durable shared state for all emitters. Emitters borrow a
/// *CodegenContext; only the Backend driver constructs one.
///
///   Structural rule (identical to SemaContext.k, same reason): the driver
///   imports every emitter; emitters import THIS file and never the driver.
///
///   Composition, not wrapping: handles only, zero logic, zero forwarding.
///   Reach through cg->ctx for AST services and cg->sink to emit.
///
///   Import law: no clang headers here. The sink is an opaque Kairo type.
///
///   Phase: CODEGEN (shared by all emitters)
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Types.hh"

import AST::Context::ASTContext::ASTContext
import AST::Context::InstantiationRegistry::InstantiationRegistry
import AST::Context::TranslationUnit::TranslationUnit
import AST::LangItems::HandlerKind
import AST::VisibilityFacts::is_library_tu
import Codegen::Sink::EmitSink::EmitSink
import Config::Linker::LinkerOptions
import Config::Target::ObjectFormat
import Preprocessor::PreprocessorSymbolTable::PreprocessorSymbolTable
import Support::NullAddr::is_null_addr
import Support::NullAddr::unset_ptr

pub enum CodegenPhase derives u8 {
    Ready = 0, ///< Context wired, nothing emitted.
    Planned,   ///< EmitPlan built. A borrowed plan's context (PlanLease)
    ///< stays here: it fills again, once per stream.
    Emitted, ///< Token stream fully emitted; eof appended.
}

/// Emission switches. Every one is a build-wide decision, never per site.
pub class EmitOptions {
    /// Same-file extension members ALSO declared as inline member wrappers
    /// in the class body. OFF: the class text carries only its `friend
    /// struct` line and an extension member is reached as a static member
    /// of its scope from Kairo and C++ alike. Kept as a switch, not deleted, so the surface can be
    /// reopened without re-deriving where the wrapper would go.
    pub var extension_member_wrappers: bool = false
    /// -funwind: closures and `__kairo_fn`'s call path are not `noexcept`
    /// (a function's own spelling is FunctionDecl::no_unwind, decided in X).
    pub var unwind: bool = false
    /// -Wshift-count-unproven: EmitIR names every shift that pays for its
    /// count mask, on an ARM32 target (the only ones it costs on).
    pub var warn_unproven_shift: bool = false
    /// -O0: `@assume(c)` is checked. A false `c` traps where an optimized
    /// build has undefined behavior, so a wrong assumption stops at its own
    /// line in the build that is debugged.
    pub var check_assume: bool = false
    /// -O0: a call of an `@unwind(never) unsafe fn` is C++'s call of a
    /// pointer that may throw, so it has a landing pad, and a C record's
    /// field is called as any raw one is (EmitIR::_raw_call_open).
    pub var raw_calls_trap_unwind: bool = false
    /// -fnonnull-safe-pointers: a safe `*T` parameter, returned value and
    /// field read is handed to the optimizer as non-null, through
    /// LowerTargets::nonnull_ptr (EmitIR::_nonnull_params / _nonnull_wrap).
    /// Only sound while no `*T` holds null at run time, so off unless asked.
    pub var nonnull_ptrs: bool = false
    /// A safe `*T` with a sized, complete pointee is aligned for T, told to
    /// the optimizer through LowerTargets::sized_ptr at the places
    /// nonnull_ptrs names. Optimized builds only: -O0 ignores the fact, and
    /// the text of a debug build stays as it was.
    pub var align_ptrs: bool = false
    /// An instance that only another unit's bodies reach has its `extern
    /// template` line here too (EmitPlan::_order_instances). The optimizer
    /// compiles those bodies again to inline them, and the line keeps what
    /// they call from being defined here. At -O0 no such body is emitted
    /// here, and clang would read thousands of lines that nothing uses: a
    /// unit lists what it names itself (EmitPlan::names) and what a body it
    /// does emit reaches. Only lines and their asserts differ, both kinds
    /// of unit declare the same types, witnesses and type ids
    pub var lists_reached: bool = true
    /// --fp-model=strict: the rounding mode is an input of every float
    /// operation and its exception flags are a result, so no function is
    /// spelled const or pure (Speller::fn_attrs) or says it may run ahead.
    pub var strict_fp: bool = false
    /// -finfer-purity: a user file's functions may be spelled const or pure
    /// and speculatable (Speller::may_mark).
    pub var user_purity: bool = false
    /// --freestanding: no loader runs a constructor before main, so the
    /// panic sites link on first use (Helpers.k).
    pub var freestanding: bool = false
    /// The target names no OS (TargetOptions::no_os), --freestanding or not.
    pub var no_os: bool = false
    /// The link takes a runtime with the crash entries (LangOptions::
    /// runtime_linked): on a target with no OS, the os layer's of UEFI and
    /// x86. Without one a compiler-inserted index check traps there.
    pub var runtime_linked: bool = true
    /// --no-builtins (--freestanding): no builtin library, so nothing
    /// declares the runtime's crash entries a TU calls (rt/crash.h).
    pub var no_builtins: bool = false
    /// The program has a `@handler(crash)` (PreprocessorOptions::
    /// handlers_set): a compiler-inserted crash (a failed `assert`, an
    /// index, a division by zero, the C++ allocation operators' out of
    /// memory) calls it in place of the runtime's entries.
    pub var crash_handler: bool = false
    /// The program has a `@handler(oom)`: the C++ allocation operators ask
    /// it before they give up, and allocate again when it says to.
    pub var oom_handler: bool = false
    /// __KAIRO_STACK_SIZE__, the stack every thread is built for, in bytes;
    /// 0 where the build has none. Sets a runtime array's cap and margin.
    pub var stack_budget: u64 = 0
    /// The triple the C++ is compiled for; "" before the driver resolved it.
    pub var target_triple: string = ""
    /// The text is compiled as C++23 or later, by this compiler: a constexpr
    /// function there may have a type that is not literal and need never be
    /// constant. Off for a written header, whose reader is not known
    pub var cxx23: bool = true
    /// The text is a written header: the program that reads it may have the
    /// library's objects in another image, a shared library
    /// (Speller::header_copy)
    pub var written: bool = false
    /// The C++ is compiled for the Microsoft C++ ABI (an `msvc`
    /// environment, with or without a version after it).
    pub var msvc: bool = false
    /// msvc, on an Arm target: C passes a struct of one to four floats in
    /// floating-point registers (Speller::c_carrier).
    pub var c_float_regs: bool = false
    /// The objects are linked into an executable here (no --shared, no -c):
    /// every Kairo TU lands in it, so a user `thread` global's offset from
    /// the thread pointer is a link-time constant (Speller::tls_model).
    pub var exe_link: bool = false
    /// The target's objects are ELF, the one format whose TLS models the
    /// tls_model attribute picks between.
    pub var elf: bool = false
    /// The target's objects are wasm: an `@export` function is also
    /// exported from the module (LowerTargets::attr_export).
    pub var wasm: bool = false
    /// --tls-model, "" when not given (Speller::tls_model picks per global).
    pub var tls_model: string = ""
    /// The target is x32 (x86_64 gnux32 / muslx32). lld relaxes an
    /// initial-exec access only in its REX.W movq / addq form, and x32's is a
    /// REX-less movl, so Speller::tls_model never picks initial-exec there.
    pub var x32: bool = false
    /// CompilerInvocation::x87_only: f32 and f64 arithmetic runs on the float
    /// routines at run time too (EmitIR::_float_routed).
    pub var x87_only: bool = false
    /// The target is 16-bit x86 code (`i686-unknown-none-code16`): an
    /// initial-exec access names its GOT slot by an absolute address, which
    /// 16-bit code encodes in 16 bits and no TLS relocation has that size,
    /// so Speller::tls_model never picks initial-exec there either.
    pub var code16: bool = false
    /// --test-sema-agreement-swap, split at its colon; both "" when not
    /// given (EmitIR::_agree).
    pub var agree_swap_from: string = ""
    pub var agree_swap_to:   string = ""
    /// --test-sema-agreement-no-adl: no call is recorded as found by
    /// argument-dependent lookup (EmitIR::_agree).
    pub var agree_no_adl: bool = false
    /// The TU is a `@set_file_target` file built as a line object and its
    /// companions (CodegenJob::line_role): its own functions and globals
    /// carry the own marker (Speller::line_own_attr).
    pub var line_own: bool = false
    /// Which of those objects the fill writes (LINE_OBJECT and the rest), 0
    /// for any other TU and for the key's hash of the stream.
    pub var line_role: u8 = 0

    fn EmitOptions(self) { }

    /// A runtime array's cap, the most bytes one takes on the stack
    /// (LinkerOptions::rta_cap).
    fn rta_cap(const self) -> u64 {
        return LinkerOptions::rta_cap(self.stack_budget)
    }
}

/// EmitOptions::line_role: the line object, built at the line's level. It
/// writes no load-time hooks: nothing at that level may run before the
/// program checked the CPU.
pub
const LINE_OBJECT: u8 = 1
/// The companion, at the compile line's level.
pub
const LINE_COMPANION: u8 = 2
/// A keyed companion, at the compile line plus one vector argument key: it
/// writes no instantiation lines, so each instance it uses is instantiated
/// in it.
pub
const LINE_KEYED: u8 = 3

/// The annotation the own marker writes (Speller::line_own_attr), which the
/// split passes look for (Optimize/LineSplit.hh).
pub fn line_own_marker() -> string {
    return "kairo.line.own"
}

pub class CodegenContext {
    pub var ctx:  *ASTContext       = unset_ptr<ASTContext>()
    pub var tu:   *TranslationUnit?
    pub var sink: *EmitSink?
    /// PP symbol table: `module_base` segments are PP SymbolIDs, and the C++
    /// namespace path is rendered from them (Compiler/Spec/Pipeline.md invariant 20).
    pub var psym: *PreprocessorSymbolTable?
    /// The build's instance registry: tier 3 of the plan, and the args a
    /// shell node does not carry itself.
    pub var instances: *InstantiationRegistry?
    pub var opts:      EmitOptions
    pub var phase:     CodegenPhase            = CodegenPhase::Ready
    /// The plan found an `unsafe *T` to an arithmetic T (EmitPlan::
    /// needs_may_alias), so the preamble defines LowerTargets::may_alias and
    /// the Speller spells the pointee through it. Written by EmitPlan::run.
    pub var may_alias: bool = false
    /// The text is for a C++ unit (a written header, a `.k` file a C++ file
    /// includes), which has the user's own warning flags.
    pub var for_cxx: bool = false


    fn CodegenContext(self) {
        self.tu        = &null
        self.sink      = &null
        self.psym      = null
        self.instances = &null
        self.phase     = CodegenPhase::Ready
    }

    /// The sink of a context that emits; a planning context has none.
    pub fn out(self) -> *EmitSink {
        return unwrap!(self.sink)
    }

    pub fn CodegenContext(self,
                          ctx:       *ASTContext,
                          sink:      *EmitSink?,
                          psym:      *PreprocessorSymbolTable?,
                          instances: *InstantiationRegistry?) {
        self.ctx       = ctx
        self.tu        = ctx->tu
        self.sink      = sink
        self.psym      = psym
        self.instances = instances
        self.phase     = CodegenPhase::Ready
        if sink != &null {
            sink->ice_ctx = ctx
        }

        // a library closure is noexcept whatever the user passes, as the
        // library's functions are (SemaContext::unwind_all_on)
        if !is_null_addr(ctx->ci) && ctx->ci->lang.unwind == 1 && !is_library_tu(ctx->tu) {
            self.opts.unwind = true
        }

        if !is_null_addr(ctx->ci) {
            self.opts.warn_unproven_shift = ctx->ci->diag.wshift_count_unproven
            self.opts.target_triple = ctx->ci->target.effective_triple.copy()
            self.opts.cxx23         = !ctx->ci->target.cxx_std.ends_with("20")
            self.opts.msvc          = ctx->ci->target.ms_abi()
            self.opts.c_float_regs = self.opts.msvc
                && ctx->ci->target.resolved
                && !ctx->ci->target.is_x86
            self.opts.exe_link = !ctx->ci->linker.shared && !ctx->ci->linker.compile_only
            self.opts.elf = ctx->ci->target.object_format_kind == ObjectFormat::Elf
            self.opts.wasm = ctx->ci->target.object_format_kind == ObjectFormat::Wasm
            self.opts.tls_model             = ctx->ci->codegen.tls_model.copy()
            self.opts.check_assume          = ctx->ci->codegen.opt_level == 0
            self.opts.raw_calls_trap_unwind = ctx->ci->codegen.opt_level == 0
            self.opts.nonnull_ptrs          = ctx->ci->codegen.nonnull_ptrs()
            self.opts.align_ptrs            = ctx->ci->codegen.opt_level > 0
            self.opts.lists_reached         = ctx->ci->codegen.opt_level > 0
            self.opts.strict_fp             = ctx->ci->codegen.fp_model == "strict"
            self.opts.user_purity           = ctx->ci->lang.infer_purity == 1
            self.opts.freestanding          = ctx->ci->lang.freestanding
            self.opts.no_os                 = ctx->ci->target.no_os()
            self.opts.runtime_linked        = ctx->ci->lang.runtime_linked
            self.opts.no_builtins           = ctx->ci->pp.no_builtins
            self.opts.crash_handler = (ctx->ci->pp.handlers_set & ((1 as u8) << (HandlerKind::Crash as u8))) != 0
            self.opts.oom_handler = (ctx->ci->pp.handlers_set & ((1 as u8) << (HandlerKind::Oom as u8))) != 0
            self.opts.stack_budget = ctx->ci->stack_size_macro_value() as u64
            var tt = ctx->ci->target.effective_triple.copy()
            self.opts.x32 = tt.starts_with("x86_64") && tt.ends_with("x32")
            self.opts.code16       = tt.ends_with("code16")
            self.opts.x87_only     = ctx->ci->x87_only()
            self.opts.agree_no_adl = ctx->ci->codegen.test_sema_agreement_no_adl
            var sw = ctx->ci->codegen.test_sema_agreement_swap.copy()
            for var i: usize = 0; i < sw.size(); ++i {
                if sw.data()[i] == (':' as u8) {
                    self.opts.agree_swap_from = sw[0..i].copy()
                    self.opts.agree_swap_to   = sw[i + 1..].copy()

                    break
                }
            }
        }
    }

    pub fn require_phase(self, min: CodegenPhase) {
        eval if !defined!(NDEBUG) {
            if !((self.phase as u8) >= (min as u8)) {
                kairo::std::ice_fail(
                    r"CodegenContext: emitter ran before its precondition phase (driver schedule bug)",
                )
            }
        }
    }

    pub fn advance_phase(self, p: CodegenPhase) {
        eval if !defined!(NDEBUG) {
            if !((p as u8) > (self.phase as u8)) {
                kairo::std::ice_fail(
                    r"CodegenContext: phase must advance monotonically",
                )
            }
        }

        self.phase = p
    }
}
