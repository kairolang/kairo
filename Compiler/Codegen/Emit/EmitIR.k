/// --- The Kairo Project ------------------------ Codegen/Emit/EmitIR.k --- ///
///
/// The body emitter. Declarations are InterfaceEmitter's; this
/// writes what goes between the braces, plus the out-of-line
/// headers those braces hang off (`double Circle::area() {`).
///
///   \par Where its parts are
///     This file holds the class: its fields, construction, the TU entry
///     points (emit_tu, early, emit_bodies), the TU's trailing items (panic
///     sites, the ABI note, the global allocator) and the helpers every part
///     uses. The rest of its methods are `extend EmitIR` blocks, one file
///     per concern, reaching the fields as `prot` (Codegen/module.k makes
///     Codegen/ one module); a helper only its own part calls stays `priv`
///     there:
///       Decls.k            function, method and foreign template bodies
///       Ctors.k            split constructors, mem-initializer lists
///       Locals.k           locals, namespace-scope variables, union storage
///       Stmts.k            the statement dispatcher, return, yield, if, try
///       Loops.k            for, while, switch dispatch, eval for, pack for
///       Exprs.k            the expression dispatcher, closures, small forms
///       Convert.k          a value converted to its target type, casts
///       Names.k            names and member chains
///       Calls.k            calls and their arguments
///       Literals.k         literals and initializers
///       Operators.k        unary, binary and assignment operators
///       Forms.k            the checked arithmetic and binding forms
///
///   \par The core, and nothing else
///     This emitter knows the C++-shaped core: names, chains, calls,
///     literals, primitive operators, casts, if/while/for/return/break/
///     continue, locals, blocks, initializers, sizeof/alignof/delete. Every
///     other node ICEs NAMING THE LOWERING THAT OWNS IT. Lower/ reduces into
///     the core; the core never grows an arm for a node Lower/ removes.
///
///   \par No headroom
///     Sema decided everything. This file renders decisions and never lets
///     clang re-make one:
///       - every non-local name is spelled fully qualified from
///         `resolved_decl` (invariant 10: an alias never appears);
///       - `.` vs `->` comes from the base's canonical, not the source;
///       - a callee is the PROMOTED decl; a candidate_cell here is an X
///         gate failure;
///       - an argument whose type differs from the parameter's canonical is
///         cast to it, so every emitted call is Exact under C++'s ranking
///         and there is nothing left for overload resolution to choose;
///       - every compound expression is parenthesized, so Kairo's
///         precedence is the tree's and C++'s table never applies;
///       - a user operator is a CALL, and BinaryOperatorExpr carries no
///         callee. OperatorLowering rewrites it; a record operand here ICEs.
///
///   \par `self`
///     Bound to the `is_self` ParamDecl. Inside a method it is `this`; inside
///     an extension member it is the explicit first parameter and stays
///     `self`. Either way it is a pointer, so a step off it is `->`.
///
///   \par Where bodies land
///     Own functions and methods: this TU, inside the same namespace wrapper
///     InterfaceEmitter declared them in (an out-of-line definition names
///     the entity only if the scopes match). Template member bodies: this
///     TU if it owns the template, and every TU whose plan HOMES an instance
///     of it (Compiler/Spec/Generics.md#generics-across-modules). Extension
///         members: out-of-line definitions
///     of their scope's static members, in its namespace, receiver first.
///
///   \par Constructors that initialize a field in place
///     C++ wants a const member's value at the mem-initializer list, and a
///     member with no default constructor built there too, so a
///     constructor CtorInitCheck split (FunctionDecl::ci_split; the body is
///     `{ {S_pre} {S_post} }` after CtorInitLowering) becomes four
///     definitions (_split_ctor):
///
///       struct R::__kairo_ciK { ::__kairo_slot<T> x; ... };
///       auto R::__kairo_ctor_preK(__kairo_ciK&& __kairo_s, P& p) ->
///           __kairo_ciK& { S_pre; return static_cast<__kairo_ciK&>(__kairo_s);
///           }
///       R::R(__kairo_ciK&& __kairo_s, P& p) : B(...),
///           x(this->__kairo_ctor_preK(static_cast<__kairo_ciK&&>(__kairo_s), p).x.take()),
///           y(__kairo_s.y.take()) { S_post }
///       R::R(P p) : R(__kairo_ciK(), p) {}
///
///     S_pre runs once the bases are built and before any own field is, so
///     in it a base's field is `this->x`, `self.x = e` for an own field
///     fills a slot (`__kairo_s.x.init(e)`, `.put(e)` for a `var` field) and
///     `self.x` reads one; CtorInitCheck allows `self` nowhere else there.
///     With no field built from a slot, S_pre runs first in the body. A local of
///     S_pre that S_post reads is a slot in both halves. The slot record is
///     the public constructor's temporary, alive to the end of its
///     mem-initializer, which encloses the whole slot constructor; nothing
///     copies or moves it. A field S_pre assigns on every path is built from
///     its slot by mem-initializer, in declaration order; one it assigns on
///     some paths keeps its default and is assigned from the slot, if set,
///     before S_post. Parameters reach both halves by reference
///     (`__kairo_lref`), so what S_pre does to one S_post sees.
///
///   Import law: CodegenContext only. clang::tok is visible transitively.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "llvm/ADT/DenseMap.h"
ffi "c++" import "llvm/ADT/DenseSet.h"
ffi "c++" import "Native/Types.hh"
ffi "c++" import "Native/Shims.hh"
ffi "c++" import "clang/Basic/TokenKinds.h"
ffi "c++" import "vector"

import API::LinkABI::{
    ABI_ALLOC_INLINES_SYSTEM,
    ABI_ALLOC_SETS_GLOBAL,
    ABI_FACT_ALLOC,
    ABI_FACT_HEADER,
    ABI_FACT_HOST,
    ABI_FACT_KAIRO,
    ABI_FACT_OOM_SET,
    ABI_NOTE_KIND_ALLOC,
    ABI_NOTE_KIND_CONV,
    ABI_NOTE_KIND_NUMBER,
    KAIRO_ABI_NUMBER,
    abi_note_magic,
    call_conv_note_bit,
}
import AST::Context::TranslationUnit::TranslationUnit
import AST::DeclFacts::{
    decl_extension_of,
    decl_fields,
    decl_is_ctor,
    decl_is_local,
}
import AST::Kind::DeclKind::to_string
import AST::Kind::ExprKind::to_string
import AST::Kind::StmtKind::to_string
import AST::Kind::TypeKind::{
    TypeKind,
    to_string,
}
import AST::LangItems::{
    AllocNames,
    GlobalAllocFn,
    LowerTargets,
    to_string,
}
import AST::Node::Base::{
    Decl,
    Expr,
    Stmt,
    Type,
}
import AST::Node::CanonicalNodes::{
    BuiltinKind,
    BuiltinType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast,
    dyn_cast_if_present,
    isa,
    isa_and_present,
}
import AST::Node::Declarations::{
    ClassDecl,
    EnumDecl,
    ExtensionDecl,
    FieldFold,
    FunctionDecl,
    ParamDecl,
    StructDecl,
    TypeAliasDecl,
    UnionDecl,
    VariableDecl,
}
import AST::Node::Expressions::{
    BinaryOperatorExpr,
    CallExpr,
    ClosureExpr,
    ParenExpr,
}
import AST::Node::PrimaryExpressions::{
    ChainExpr,
    NamedIdentExpr,
}
import AST::Node::Program::TopLevelKind
import AST::Node::Statements::{
    DeclStmt,
    ExpressionStmt,
}
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    PointerType,
}
import Codegen::CodegenContext::{
    CodegenContext,
    CodegenPhase,
}
import Codegen::CodegenICE::codegen_ice
import Codegen::Emit::Decls
import Codegen::Emit::Exprs
import Codegen::Emit::Locals
import Codegen::Emit::Stmts
import Codegen::Plan::EmitPlan::EmitPlan
import Codegen::Plan::Visitors::EarlyNeeds
import Codegen::Plan::Visitors::HoistedLocals
import Codegen::Spell::Spell::Speller
import Config::Target::ObjectFormat
import Diagnostic::Registry::DiagID
import Location::SourceManager::{
    FileID,
    SourceManager,
}
import Location::SourceRange::SourceRange
import Support::NullAddr::is_null_addr

/// Which of emit_tu's passes is running (Compiler/Spec/Eval.md#eval-fn):
/// the eval pass writes only compile-time bodies, eval free functions first
/// and records' compile-time methods second, and the runtime pass the rest.
pub enum EmitPass derives u8 {
    Runtime = 0,
    EvalFree,
    EvalRecords,
}

/// What this emitter already wrote of a decl, ahead of where the program
/// walk reaches it. Bits, not one state: an eval binding InterfaceEmitter
/// defined early can be one emit_tu hoists too.
pub enum BodyMark derives u8 {
    Done     = 1 << 0, ///< a compile-time body: the eval pass or an early item wrote it
    EarlyVar = 1 << 1, ///< an eval binding InterfaceEmitter defined (early)
    Hoisted  = 1 << 2, ///< an eval binding emit_tu defines ahead of the walk
}

/// What _agree_ident tells the sink of one macro-made function
/// (EmitSink::agree_ident). An empty `name`: nothing, the function is
/// alone at its position.
pub struct AgreeIdentMemo {
    pub var name: string
    pub var ord:  u32    = u32::MAX
    pub var n:    u32    = 0
}

/// The element `el` of a `[x; N]` in generic braces that is written once, as a
/// function each of its N places calls (Literals.k: _with_repeats).
pub struct RepeatedElement {
    pub var el:    *Expr
    pub var typed: *Expr?
    /// The type of the array's elements.
    pub var want: *Type?
    /// As _init_list's; "" where the class is asked (_asked).
    pub var own: string
    /// As _slot_value's.
    pub var copy: bool
}

/// Where a declaration that stands for the whole file goes: its first
/// byte, or the empty range at 0 of an empty file, which has no byte 0.
pub fn tu_start_range(sm: *SourceManager, fid: FileID) -> SourceRange {
    var len: usize = if (sm->get_file_size(fid) == 0) => (0) else => 1
    return sm->get_range(fid, 0, len)
}

pub class EmitIR {
    /// The bodies and eval bindings the interface PCH this TU loads already
    /// defines (IncludedDecls::body_set, by decl address), or null: each is
    /// left out here, as a kcc include leaves out what an earlier one wrote.
    /// Shared and read-only during the fan-out.
    pub var pch_bodies: unsafe *llvm::DenseSet<u64> = &null
    /// The plan this TU's declarations are written from, or null: its
    /// entries are the order clang meets them in (_agree_plan_rank).
    pub var  plan:   *EmitPlan?      = null
    prot var _cg:    *CodegenContext
    prot var _spell: Speller
    /// The function whose body is being emitted. Decides what `self` means.
    prot var _cur_fn: *FunctionDecl? = null
    /// The adapting call (CallExpr::lane_adapt) whose wrapper is open: its
    /// own call inside is spelled plainly.
    prot var _adapt_open: *CallExpr? = null
    /// _agree's answer to plan_under_duck for the function it last asked
    /// about: every call of one body asks the same question.
    prot var _agree_fn:   *FunctionDecl? = null
    prot var _agree_duck: bool           = false
    /// _agree_ident's answer per function (by first declaration): every
    /// call of one function gets the same one, and working it out reads the
    /// function's whole scope.
    prot var _agree_ids: {usize: AgreeIdentMemo}
    /// The callee step of the call being emitted whose overload only an
    /// instance can pick because an argument is dependent (_dependent_arg_member).
    prot var _arg_dep_step: *ChainExpr::Step? = null
    prot var _cur_ext:      *ExtensionDecl?   = null ///< non-null inside an extension member.
    /// The method _body writes went out with its `requires` as a trailing
    /// clause (Speller::member_requires): no static_asserts for it.
    prot var _req_in_head: bool = false
    /// A split constructor whose slots are live (file header), its record,
    /// and whether this is its S_pre, where only the bases are built and
    /// an own field `self.x` is a slot.
    prot var _ci_fn:    *FunctionDecl? = null
    prot var _ci_owner: *Decl?         = null
    prot var _ci_pre:   bool           = false
    /// The closure whose body is being emitted, innermost: a `return` in it
    /// returns from the lambda, with the closure's type. `_cur_fn` stays
    /// the enclosing function, which still decides what `self` is.
    prot var _closure: *ClosureExpr? = null
    /// emit_tu's pass (EmitPass); the runtime pass skips what the eval pass
    /// wrote (BodyMark::Done).
    prot var _pass: EmitPass = EmitPass::Runtime
    /// `eval for` copies the current statement is inside (Compiler/Spec/Eval.md#eval-for), and
    /// the runtime loops opened inside the innermost copy: a `break` /
    /// `continue` with none is the eval for's own (the copy's `return`).
    prot var _ef_depth: u32 = 0
    /// Nesting depth of the binding operator forms (a division, a compound
    /// assignment to a place, a postfix's old value), for temporaries no
    /// inner form shadows: saved and restored around each, as _ef_depth is.
    prot var _bind_depth: u32 = 0
    /// Nesting depth of the constant expressions the backend evaluates
    /// outside a compile-time body: an eval binding's initializer, `eval e`,
    /// an `eval if` condition, a requires predicate, an `eval for`'s
    /// iterable (_in_eval).
    prot var _eval_ctx: u32 = 0
    /// The expression that is a whole statement (an ExpressionStmt's, a C
    /// for's update), parens stripped: a binding form there leaves its
    /// trailing value out, which clang warns is unused.
    prot var _stmt_node: *Expr? = null
    /// The innermost statement expression's value statement
    /// (stmt_expr_value): read, so never a _stmt_node.
    prot var _se_value: *ExpressionStmt? = null
    /// While _choice writes a number as one of the constants it can be: the
    /// type of the number, how many constants are written, and the value
    /// statement of the block being written, which is such a number too.
    prot var _way_type: *Type?           = null
    prot var _way_next: i32              = 0
    prot var _way_tail: *ExpressionStmt? = null
    /// The repeated elements of the braces being written that are functions
    /// (_with_repeats), the number in each one's name, and the next number.
    prot var _rep_elems: [*Expr]
    prot var _rep_names: [u32]
    prot var _rep_next:  u32     = 0
    /// The number types of the field being written, a bit per BuiltinKind: those it
    /// has in the declarations that serve an instance, and CLASS_KIND (_kinds_of).
    /// 0: a field of another type, or none is being written.
    prot var _field_kinds: u64 = 0
    /// A namespace-scope initializer is being emitted in place: no statement
    /// expression is allowed there, so a binding form is the body of a
    /// lambda called on the spot instead (no capture: nothing at namespace
    /// scope needs one).
    prot var _ns_init:  bool = false
    prot var _ef_loops: u32  = 0
    /// The binders of the C++-dependent `for`s being emitted, innermost last
    /// (_cxx_dependent_for): `auto`, typed by the instance alone.
    prot var _dep_binders: [*Decl]
    /// The locals of the function being written that are bound to a small
    /// closure and never rebound (EmitIR::_direct_closure), each with the
    /// closure it was declared in (null: the function itself). A call of
    /// one, written in that same closure, calls the lambda by its own name.
    prot var _dc_decl: [*Decl]
    prot var _dc_ctx:  [*ClosureExpr?]
    /// The closure _closure_expr writes as the bare lambda, with no `fn`
    /// value around it (_direct_closure).
    prot var _dc_bare: *ClosureExpr? = null
    /// A generator's push form is being written (Emit/Push.k): a `yield`
    /// calls the form's sink and a `return` ends the sequence.
    prot var _twin: bool = false
    /// Push-form loop bodies open around the current statement. Each is a
    /// lambda and counts in _ef_depth too, so `break` and `continue` leave
    /// it as they leave an `eval for` copy; a `return` (EmitIR::
    /// _push_return) and the loops themselves tell the two apart by this.
    prot var _pf_depth: u32 = 0
    /// Push-form loops written in the function so far, for their names.
    prot var _pf_seq: u32 = 0
    /// The generator call being written as a push-form call: _args appends
    /// `_push_arg`, the loop body, to its arguments and clears this.
    prot var _push_call: *CallExpr? = null
    prot var _push_arg:  string     = ""
    /// That call, for _agree: clang resolves it to the push form, which is
    /// not the function Sema bound.
    prot var _push_site: *CallExpr? = null
    /// The arguments being written belong to a call that leaves C++ to
    /// deduce its callee's arguments (_call_deduces): it reaches the
    /// callee's deducing overload, whose by-value parameters take an
    /// ordinary argument and hand nothing over.
    prot var _deduced_args: bool = false
    /// Eval generator iterables in the function, for unique names.
    prot var _ef_gens: usize = 0
    /// BodyMark bits by decl address (never a reserved key): the compile-time
    /// bodies already written, the eval bindings InterfaceEmitter defined as
    /// early items (EmitPlan::early, Compiler/Spec/Eval.md#value-nodes), and
    /// the ones emit_tu defines ahead of the program walk. A map, not lists
    /// scanned per decl: an eval-heavy TU asked once per body.
    priv var _marks: llvm::DenseMap<u64, u8>
    /// The namespace-scope variable whose initializer is being emitted.
    prot var _cur_global: *VariableDecl? = null
    /// The calling conventions this TU defines or calls a function with
    /// (bit cc-1 of FunctionDecl::call_conv), for the object's ABI note
    /// (_abi_note). Collected while the bodies are written, so a convention
    /// only an unused declaration names sets nothing.
    prot var _cc_bits: u32 = 0
    /// The union-stored locals (VariableDecl::dtor_mode is not Scope;
    /// Compiler/Spec/Lowering.md#union-storage-locals) whose declarations
    /// are out in the bodies being written, innermost body last: _body
    /// drops its own on the way out. Parallel: the storage (`__k_s_x`), the
    /// object as a use reads it (`__k_s_x.v`, `__k_s_x.s.v` when flagged),
    /// the sites written that end it; `_ul_row` finds the row by decl.
    prot var _ul_decl:  [*VariableDecl]
    prot var _ul_store: [string]
    prot var _ul_obj:   [string]
    prot var _ul_ends:  [usize]
    prot var _ul_row:   llvm::DenseMap<u64, u64>
    /// The borrowed temporaries built in the order written whose storage
    /// is declared ahead of their statement (_raw_temps): `_rt_row` finds
    /// the row by initializer, `_rt_store` names the storage (`__k_rtK`,
    /// K the row, so a name never repeats in the TU). A row lasts while
    /// its statement is written (EmitIR::emit).
    prot var _rt_row:   llvm::DenseMap<u64, u64>
    prot var _rt_store: [string]
    /// The value of the `return` being written when it is a union-stored
    /// local's name: spelled as a move, since C++ moves only a returned
    /// NAME on its own and the object is a member here.
    prot var _ret_move: *Expr? = null
    /// The returned value a `return` already wraps in LowerTargets::
    /// nonnull_ptr (_nonnull_return), so _value does not wrap it twice.
    prot var _nn_wrapped: *Expr? = null
    /// The variable a C-style `for` declares, while its declaration is
    /// written: one declaration is all the syntax holds there (_for). A
    /// local of a block or a closure inside its initializer is any other
    /// local.
    prot var _for_init: *VariableDecl? = null
    /// The condition of the `if` being written, when it is a call: a call of
    /// the Unpredictable lang item there is spelled bare (EmitIR::_call),
    /// since clang drops the hint when anything wraps it.
    prot var _if_cond: *Expr? = null
    /// The type comparison of the innermost `eval if` on one whose branch is
    /// being written. The typer reports nothing it refuses there, so emit does
    /// (EmitIR::_refused)
    prot var _type_test: *BinaryOperatorExpr? = null

    fn EmitIR(self, cg: *CodegenContext) {
        self._cg    = cg
        self._spell = Speller(cg)
    }

    /// # Entry

    /// Every body this TU defines: its own decls in source order, then every
    /// foreign template and `inline` body visible here.
    fn emit_tu(self, plan: *EmitPlan) {
        self._cg->require_phase(CodegenPhase::Planned)
        self.plan = plan
        var *tu? = self._cg->tu
        if tu == &null {
            kairo::std::ice_fail("EmitIR: no TU")
        }

        var *items = &unwrap!(tu->program)->items

        // Every consteval body first, foreign then own: a constant
        // expression may call a consteval function only where it is already
        // DEFINED, and Kairo declarations have no order (Compiler/Spec/Eval.md#eval-fn). A
        // consteval body only names other consteval bodies and declarations,
        // so it can always go first.
        // A constexpr body (the string literal constructor, an eval class's
        // field default, Compiler/Spec/Eval.md#strings-at-compile-time / 7b) goes with them: a constant
        // expression needs it defined as much.
        var hoisted = plan->include_eval_vars()
        for var i: usize = 0; i < hoisted.size(); ++i {
            self._mark(unsafe (hoisted[i] as *Decl), BodyMark::Hoisted)
        }

        // An eval field's thunk is evaluated by the field's definition right
        // after its body, so the foreign ones wait for every other body
        // (_thunk_reads_first).
        var vis = plan->visible_bodies()
        for var i: usize = 0; i < vis.size(); ++i {
            if self._compile_time(vis[i]) && !self._done(vis[i]) && !self._eval_thunk(vis[i]) {
                self._visible_body(vis[i])
            }
        }

        // Free functions first, then records' compile-time methods: an eval
        // field's definition follows its thunk's body and is evaluated right
        // there, so what the thunk calls must already be defined, and the
        // eval bindings it reads (_thunk_reads_first).
        for var round: u32 = 0; round < 2; ++round {
            self._pass = if (round == 1) => (EmitPass::EvalRecords) else => EmitPass::EvalFree
            if round == 1 {
                for var i: usize = 0; i < vis.size(); ++i {
                    if self._compile_time(vis[i])
                        && !self._done(vis[i])
                        && self._eval_thunk(vis[i]) {
                        self._thunk_reads_first(vis[i], &hoisted)
                        self._visible_body(vis[i])
                    }
                }
            }

            for var i: usize = 0; i < items->size(); ++i {
                var item = *items->get(i)
                if item.kind == TopLevelKind::Decl {
                    if round == 1 {
                        var fields = decl_fields(item.as_decl())
                        for var k: usize = 0; k < fields.size(); ++k {
                            var *fd = fields[k]
                            if !is_null_addr(fd)
                                && fd->is_eval()
                                && fd->init_fold == FieldFold::Thunk
                                && isa_and_present<FunctionDecl>(fd->init_thunk) {
                                self._thunk_reads_first(
                                    cast<FunctionDecl>(unwrap!(fd->init_thunk)),
                                    &hoisted,
                                )
                            }
                        }
                    }

                    self.emit(item.as_decl())
                }
            }
        }

        self._pass = EmitPass::Runtime
        // Then every eval binding's definition, foreign (Compiler/Spec/Eval.md#eval-bindings) and
        // own, dependencies first: each reads those bodies, and one may read
        // another declared below it or in another file. The own ones are
        // skipped where the program walk below reaches them.

        self._eval_vars(hoisted, true)

        for var i: usize = 0; i < items->size(); ++i {
            var item = *items->get(i)
            match item.kind {
                case TopLevelKind::Decl {
                    self.emit(item.as_decl())
                } case TopLevelKind::Stmt {
                    // File-scope `var`/`const`/`static`/`eval` parse as a
                    // DeclStmt (ASTParse::_build_symbols); the decl is the
                    // namespace-scope variable. Nothing else at file scope
                    // has a C++ form: ScriptLowering moves a script's
                    // statements into its `main`, and Sema rejects them in
                    // any other file, so reaching here means it did not run.
                    var *s   = item.as_stmt()
                    var *ds? = dyn_cast<DeclStmt>(s)
                    if ds == &null || is_null_addr(ds->decl) || !isa<VariableDecl>(ds->decl) {
                        self._ice(
                            s->range,
                            f"EmitIR: a top-level {to_string(s->kind)} reached codegen; ScriptLowering should have moved it into the script's 'main' (only variable declarations stay at file scope)",
                        )
                    }

                    self.emit(unwrap!(ds)->decl)
                } default {
                    self._ice(
                        item.as_expr()->range,
                        "EmitIR: a top-level expression reached codegen; ScriptLowering should have moved it into the script's 'main'",
                    )
                }
            }
        }

        // The bodies of what the program's functions declare locally,
        // hoisted to namespace scope (Speller::is_hoisted_local); the plan
        // declared each, so order among them does not matter.
        var walked: [*Decl]
        var *locals         = HoistedLocals::of(tu, &walked)
        for var i: usize = 0; i < locals->size(); ++i {
            self.emit((*locals)[i])
        }

        for var i: usize = 0; i < vis.size(); ++i {
            if !self._compile_time(vis[i]) {
                self._visible_body(vis[i])
            }
        }

        self._panic_sites(tu)
        self._abi_note(tu)
        self._global_allocator(tu)
    }

    /// `@global_allocator(A)` (TranslationUnit::global_alloc): the five
    /// symbols the builtin's Global calls, defined here as forwarders to A's
    /// static functions. Strong definitions; the runtime's are weak and
    /// forward to System (Lib/rt/global_alloc.c), so this file's win the
    /// link and a second file's are a duplicate-symbol error kld names both
    /// objects in. Signatures are the ABI rt/global_alloc.h declares, which
    /// is in every TU through the builtin's alloc.h: they must agree to the
    /// noexcept. Global scope, after everything: A is complete here.
    priv fn _global_allocator(self, tu: *TranslationUnit) {
        if tu->global_alloc == &null {
            return
        }

        var *ta? = dyn_cast_if_present<TypeAliasDecl>(tu->global_alloc)
        if ta == &null || ta->aliased == &null || unwrap!(ta->aliased)->canonical == &null {
            return
        }

        var a   = self._spell._type(unwrap!(ta->aliased)->canonical)
        var at  = tu->global_alloc_at
        var pre = "extern \"C\" "
        var sz  = LowerTargets::cxx_size_t()
        var p   = "unsigned char * "
        // Each forwarder: the C symbol, and A's function of the same row.
        var s_alloc = LowerTargets::global_alloc_symbol(GlobalAllocFn::Alloc)
        var m_alloc = a.copy() + "::" + AllocNames::global_alloc_member(
            GlobalAllocFn::Alloc,
        )

        var s_free = LowerTargets::global_alloc_symbol(GlobalAllocFn::Free)
        var m_free = a.copy() + "::" + AllocNames::global_alloc_member(
            GlobalAllocFn::Free,
        )

        var s_rsz = LowerTargets::global_alloc_symbol(GlobalAllocFn::Resize)
        var m_rsz = a.copy() + "::" + AllocNames::global_alloc_member(
            GlobalAllocFn::Resize,
        )

        var s_real = LowerTargets::global_alloc_symbol(GlobalAllocFn::Realloc)
        var m_real = a.copy() + "::" + AllocNames::global_alloc_member(
            GlobalAllocFn::Realloc,
        )

        var s_zero = LowerTargets::global_alloc_symbol(
            GlobalAllocFn::AllocZeroed,
        )

        var m_zero = a + "::" + AllocNames::global_alloc_member(
            GlobalAllocFn::AllocZeroed,
        )

        self._cg->out()->spell(
            at,
            pre.copy() + p + s_alloc + "(" + sz + " size, " + sz + " align) noexcept { return " + m_alloc + "(size, align); }",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            pre.copy() + "void " + s_free + "(" + p + "ptr, " + sz + " size, " + sz + " align) noexcept { " + m_free + "(ptr, size, align); }",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            pre.copy() + "bool " + s_rsz + "(" + p + "ptr, " + sz + " old_size, " + sz + " new_size, " + sz + " align) noexcept { return " + m_rsz + "(ptr, old_size, new_size, align); }",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            pre.copy() + p + s_real + "(" + p + "ptr, " + sz + " old_size, " + sz + " new_size, " + sz + " align) noexcept { return " + m_real + "(ptr, old_size, new_size, align); }",
        )

        self._cg->out()->brk()
        self._cg->out()->spell(
            at,
            pre + p + s_zero + "(" + sz + " size, " + sz + " align) noexcept { return " + m_zero + "(size, align); }",
        )

        self._cg->out()->brk()
    }

    /// Records `f`'s calling convention, if it has one, for the ABI note.
    prot fn _cc_mark(self, f: *FunctionDecl?) {
        if f == &null {
            return
        }

        var        cc = f->call_conv
        var unsafe *c = f->canonical_decl()
        if cc == 0 && c != &null {
            cc = c->call_conv
        }

        if cc != 0 {
            self._cc_bits |= call_conv_note_bit(cc)
        }
    }

    /// The object's ABI note (c-cpp-abi.mdx): used, internal byte records in
    /// a section of their own, which kld reads back from every input object
    /// (Linker::API::LinkABI). Each is the magic `\x7f K A B I`, a kind and
    /// its payload.
    ///
    /// Kind 2, the global allocator: a flags byte, 1 when this TU was
    /// compiled without __KAIRO_GLOBAL_ALLOCATOR_SET__ (its Global is System,
    /// inlined), 2 when it sets the global allocator (_global_allocator: the
    /// strong kairo_global_* definitions). kld refuses a link holding both
    /// bits, in one object or two: the first object's allocations would bypass
    /// the allocator the second installs. Not written when neither holds: a TU
    /// built with the macro that sets no allocator.
    ///
    /// Kind 3, the Kairo ABI number: every TU writes exactly one, so a Kairo
    /// object without it is known to be older (_abi_number). With it go facts
    /// of the object (LinkABI's ABI_FACT_*).
    ///
    /// Kind 1, the calling conventions: the bitset (1 preserve_most, 2
    /// preserve_all, 4 preserve_none) and the LLVM major the code was
    /// generated by, only when the TU defines or calls a function with one.
    /// These conventions are not stable across LLVM releases, so kld refuses
    /// to mix majors. The major is the LLVM this compiler links: its clang IS
    /// the code generator. (Not `__clang_major__`: the C++ goes to clang as
    /// tokens, and no preprocessor expands a macro among them.)
    priv fn _abi_note(self, tu: *TranslationUnit) {
        var *ci        = self._cg->ctx->ci
        var flags: u32 = 0
        if !is_null_addr(ci) && !ci->pp.global_allocator_set {
            flags |= ABI_ALLOC_INLINES_SYSTEM
        }

        if tu->global_alloc != &null {
            flags |= ABI_ALLOC_SETS_GLOBAL
        }

        var facts = ABI_FACT_KAIRO
        if flags != 0 {
            facts |= ABI_FACT_ALLOC
            self._abi_record(
                tu,
                self._abi_section(),
                LowerTargets::abi_alloc_note_symbol(),
                f"{ABI_NOTE_KIND_ALLOC}, {flags}",
            )
        }

        self._abi_number(
            tu,
            self._abi_section(),
            LowerTargets::abi_number_symbol(),
            self._abi_facts(facts),
        )

        if self._cc_bits == 0 {
            return
        }

        var major: u32 = (kairo::llvm_version_major() as u32)
        self._abi_record(
            tu,
            self._abi_section(),
            LowerTargets::abi_note_symbol(),
            f"{ABI_NOTE_KIND_CONV}, {self._cc_bits}, {major}",
        )
    }

    /// The ABI note of a C++ object that includes a .k: the number alone.
    fn abi_host_number(self, tu: *TranslationUnit) {
        self._abi_number(
            tu,
            self._abi_section(),
            LowerTargets::abi_number_symbol(),
            self._abi_facts(ABI_FACT_HOST),
        )
    }

    /// The number record of an emitted header, for the C++ objects that include
    /// it: they hold its inline code and its types' layouts. The facts are this
    /// run's, whose `eval if`s the header's text has settled. An object includes
    /// many headers: those of like runs leave one record between them, and two
    /// that differ leave both, for kld to compare. The C++ compile's target
    /// decides the section, not this run's: a header may be written on one system
    /// for another, and clang refuses the other formats' name on Mach-O.
    fn abi_header_number(self, tu: *TranslationUnit) {
        var facts = self._abi_facts(ABI_FACT_HEADER)
        var id    = f"{KAIRO_ABI_NUMBER}_{facts}"
        var guard = LowerTargets::abi_header_guard(id)
        var name  = LowerTargets::abi_header_symbol(id)
        var at    = tu_start_range(self._cg->ctx->sm, tu->fid)
        self._cg->out()->directive(at, "#ifndef " + guard)
        self._cg->out()->directive(at, "#define " + guard)
        self._cg->out()->directive(at, "#if defined(__APPLE__)")
        self._abi_number(
            tu,
            LowerTargets::abi_note_section_macho(),
            name,
            facts,
        )

        self._cg->out()->directive(at, "#else")
        self._abi_number(tu, LowerTargets::abi_note_section(), name, facts)
        self._cg->out()->directive(at, "#endif")
        self._cg->out()->directive(at, "#endif")
    }

    /// `facts` and what the run's options add to them.
    priv fn _abi_facts(self, facts: u32) -> u32 {
        var set = self._cg->opts.oom_handler || self._cg->opts.no_builtins
        return if (set) => facts | ABI_FACT_OOM_SET else => facts
    }

    /// The ABI note's number record (_abi_note).
    priv fn _abi_number(self,
                        tu:            *TranslationUnit,
                        const section: string,
                        const symbol:  string,
                        facts:         u32) {
        self._abi_record(
            tu,
            section,
            symbol,
            f"{ABI_NOTE_KIND_NUMBER}, {KAIRO_ABI_NUMBER}, {facts}",
            retain: true,
        )
    }

    /// The note's section in the objects this run writes.
    priv fn _abi_section(self) -> string {
        var *ci = self._cg->ctx->ci
        if !is_null_addr(ci) && ci->target.object_format_kind == ObjectFormat::MachO {
            return LowerTargets::abi_note_section_macho()
        }

        return LowerTargets::abi_note_section()
    }

    /// One ABI note record: the byte array `symbol` in the note's `section`,
    /// LinkABI's magic and then `payload`, the kind and what follows it as
    /// the text of a C++ initializer. `retain`: a linked file keeps it too;
    /// `used` alone does not hold it against an ELF link's --gc-sections.
    priv fn _abi_record(self,
                        tu:            *TranslationUnit,
                        const section: string,
                        const symbol:  string,
                        const payload: string,
                        retain:        bool = false) {
        var keep = if (retain) => "gnu::used, gnu::retain" else => "gnu::used"
        self._cg->out()->spell(
            tu_start_range(self._cg->ctx->sm, tu->fid),
            "[[" + keep + ", gnu::section(\"" + section + "\")]] static const unsigned char " + symbol + "[] = { " + self._abi_magic_cxx() + payload + " };",
        )

        self._cg->out()->brk()
    }

    /// LinkABI's magic as the head of a C++ initializer, each byte in
    /// lowercase hex with its separator: `0x7f, 0x4b, 0x41, 0x42, 0x49, `.
    priv fn _abi_magic_cxx(self) -> string {
        var digits = "0123456789abcdef"
        var m      = abi_note_magic()
        var out    = ""
        for var k: usize = 0; k < m.size(); ++k {
            var b = ((m.data()[k]) as u32) & (255 as u32)
            out += "0x"
            out.push(digits.data()[(b >> (4 as u32)) as usize])
            out.push(digits.data()[(b & (15 as u32)) as usize])
            out += ", "
        }

        return out
    }

    /// The TU's panic site table (Compiler/Spec/Panic.md#site-ids; TranslationUnit::
    /// panic_sites): one `__kairo_panic_site {id, line, col, file}` per site
    /// in the linker-collected `__kairo_panic_sites` section, which the
    /// lookup searches by id. Internal and `used`: every TU keeps its own
    /// records, so a `.k` that kcc includes into several TUs has its sites
    /// written once per TU, as identical records. The lookup treats equal
    /// records as one site, and only differing records with one id as the
    /// ambiguity it prints in full.
    priv fn _panic_sites(self, tu: *TranslationUnit) {
        if tu->panic_sites.size() == 0 {
            return
        }

        var at  = tu_start_range(self._cg->ctx->sm, tu->fid)
        var st  = LowerTargets::panic_site_type()            // InterfaceEmitter defines it.
        var sec = LowerTargets::panic_sites_section()
        var *ci = self._cg->ctx->ci
        if !is_null_addr(ci) && ci->target.object_format_kind == ObjectFormat::MachO {
            sec = LowerTargets::panic_sites_section_macho()
        } else if !is_null_addr(ci) && ci->target.object_format_kind == ObjectFormat::Coff {
            sec = LowerTargets::panic_sites_section_coff()
        }

        var *sm = self._cg->ctx->sm
        for var i: usize = 0; i < tu->panic_sites.size(); ++i {
            var r   = tu->panic_sites[i]
            var lc  = sm->reported(r.at)
            var lit = Speller::c_string(sm->program_filename(r.at))
            self._cg->out()->spell(
                at,
                "[[gnu::used, gnu::section(\"" + sec + "\")]] static const ::" + st + " " + LowerTargets::panic_site_record(
                    r.key,
                ) + " = { " + f"{r.id}" + "u, " + f"{lc.line}" + "u, " + f"{lc.column}" + "u, " + lit + " };",
            )
        }

        self._cg->out()->brk()
    }

    /// Whether the interface PCH this TU loads already defines `d`'s body.
    prot fn _in_pch(self, d: *Decl) -> bool {
        return self.pch_bodies != &null && self.pch_bodies->contains(d as usize as u64)
    }

    /// A body a constant expression may run: `consteval` or `constexpr`.
    prot fn _compile_time(self, f: *FunctionDecl) -> bool {
        return f->is_eval() || f->is_constexpr()
    }

    /// Whether the expression being spelled may be constant-evaluated: its
    /// float arithmetic then goes through the lane float routines,
    /// since the backend's evaluator refuses a NaN result or a zero divisor.
    /// The routines' helpers keep the operator at run time, so a constexpr
    /// body run at run time computes as before, uncontracted.
    prot fn _in_eval(self) -> bool {
        if self._eval_ctx > 0 {
            return true
        }

        var *f? = self._cur_fn
        return f != &null && self._compile_time(unwrap!(f))
    }

    /// Whether `+ - * /` on f32 and f64 here runs on the float routines: in an
    /// eval context, and everywhere when x87 is the only float unit. x87
    /// computes with a 64-bit significand and the backend leaves a result in
    /// its register unrounded, so `a * b == c` would compare the wrong value
    /// and a stored one is rounded twice.
    prot fn _float_routed(self) -> bool {
        return self._cg->opts.x87_only || self._in_eval()
    }

    /// `f` is an eval field's initializer thunk (FieldInitLowering): a
    /// compiler-made consteval function the field's definition calls.
    prot fn _eval_thunk(self, f: *FunctionDecl) -> bool {
        return f->is_eval() && f->is_implicit
    }

    /// An eval field's thunk `f` (`eval H: usize = HDR` in a class) is
    /// called by the field's definition right after its body
    /// (EmitIR::_eval_field_def), a constant expression evaluated there: the
    /// eval bindings it reads are defined first, with every binding before
    /// them in `vars` (the plan's order puts a binding's own dependencies
    /// ahead of it). Any other compile-time body is evaluated only later.
    priv fn _thunk_reads_first(self, f: *FunctionDecl, vars: *[*VariableDecl]) {
        if !self._eval_thunk(f) || vars->size() == 0 {
            return
        }

        var n = EarlyNeeds()
        n.dispatch_decl(f)
        var last = usize::MAX
        for var i: usize = 0; i < vars->size(); ++i {
            for var k: usize = 0; k < n.items.size(); ++k {
                if n.items[k] == (*vars)[i] {
                    last = i
                }
            }
        }

        if last == usize::MAX {
            return
        }

        for var i: usize = 0; i <= last; ++i {
            self.early(unsafe ((*vars)[i] as *Decl))
        }
    }

    /// Eval bindings' `inline constexpr` definitions, in the plan's order
    /// (dependencies first), each in its namespace (Compiler/Spec/Eval.md#eval-bindings).
    /// With `merge`, consecutive bindings of one namespace share one block:
    /// clang walks every earlier opening of a namespace each time the TU
    /// reopens it, so a block per binding costs time quadratic in the
    /// module's constants. Without it each binding gets its own block, the
    /// shape a header's layout reads (a block's first declaration is the
    /// block's own).
    priv fn _eval_vars(self, list: [const *VariableDecl;], merge: bool) {
        var last: *VariableDecl? = null
        var key                  = ""
        var wrap: u32            = 0
        for var i: usize = 0; i < list.size(); ++i {
            if self._marked(unsafe (list[i] as *Decl), BodyMark::EarlyVar) {
                continue
            }

            if !merge {
                self._global_var(list[i])
                continue
            }

            var *v = list[i]
            if self._in_pch(v) { // an eval binding the PCH defines.
                continue
            }

            // What _open_ns opens: the named namespace, and the unnamed one
            // inside it (a join never ends in `::`, so the mark is unambiguous).
            var d: *Decl = v
            var ns       = self._spell.ns_segments(d)
            var k        = self._spell.ns_join(ns)
            if Speller::is_anon(d) {
                k += "::"
            }

            if last == &null || k != key {
                if last != &null {
                    self._close_ns(unwrap!(last)->range, wrap)
                }

                wrap = self._open_ns(d, Speller::at(d))
                key  = k
            }

            self._global_var_def(v)
            last = v
        }

        if last != &null {
            self._close_ns(unwrap!(last)->range, wrap)
        }
    }

    /// Whether `d` carries mark `m` (_marks).
    prot fn _marked(self, d: *Decl?, m: BodyMark) -> bool {
        var it = self._marks.find((if (d != null) => (unwrap!(d) as usize) else => (0 as usize)) as u64)
        if it == self._marks.end() {
            return false
        }

        return (it->second & (m as u8)) != 0
    }

    priv fn _mark(self, d: *Decl?, m: BodyMark) {
        var *slot = &self._marks[(if (d != null) => (unwrap!(d) as usize) else => (0 as usize)) as u64]
        (*slot) = (*slot) | (m as u8)
    }

    /// Whether compile-time body `f` is already written (the eval pass, or
    /// an early item).
    prot fn _done(self, f: *FunctionDecl) -> bool {
        return self._marked(f, BodyMark::Done)
    }

    prot fn _mark_done(self, f: *FunctionDecl) {
        self._mark(f, BodyMark::Done)
    }

    /// One early item (EmitPlan::early, Compiler/Spec/Eval.md#value-nodes), defined where
    /// InterfaceEmitter's tier 1 stands: a compile-time body (in its
    /// owner's wrapper, a method out of line, an eval field's definition
    /// after its thunk), or an eval binding's `inline constexpr`
    /// definition. Recorded, so emit_tu / emit_bodies do not write it again.
    fn early(self, d: *Decl?) {
        var *f? = dyn_cast_if_present<FunctionDecl>(d)
        if f != &null {
            if self._done(f) {
                return
            }

            self._mark_done(f)
            self._visible_body(f)
            return
        }

        var *v? = dyn_cast_if_present<VariableDecl>(d)
        if v == &null {
            return
        }

        if self._marked(d, BodyMark::EarlyVar) {
            return
        }

        self._mark(d, BodyMark::EarlyVar)
        self._global_var(v)
    }

    /// Every template and inline definition visible here (EmitPlan::
    /// visible_bodies): FOREIGN ones in a preamble, the module's own in a
    /// header. A template's definition must be visible in every TU that can
    /// instantiate it, and clang instantiates some Kairo never names; an
    /// inline body is part of the interface by declaration. The list is the
    /// plan's, the same one it walked for dependencies, so nothing emitted
    /// here goes unplanned, and each body comes once.
    fn emit_visible(self, plan: *EmitPlan) {
        self.emit_bodies(plan->visible_bodies(), plan->visible_eval_vars())
    }

    /// The body of `f`, a witness member's that its row holds
    /// (ConformanceRow::bodies), written as every body is.
    fn witness_body(self, f: *FunctionDecl) {
        self._body(f, &null)
    }

    /// Bodies and eval bindings from lists the plan made (EmitPlan::
    /// include_bodies / include_eval_vars, pruned by the caller), each
    /// emitted as emit_visible emits one: the compile-time bodies, then the
    /// eval bindings that read them, then the rest (as emit_tu orders them).
    fn emit_bodies(self, list: [const *FunctionDecl;], vars: [*VariableDecl]) {
        self._cg->require_phase(CodegenPhase::Planned)
        for var i: usize = 0; i < list.size(); ++i {
            if self._compile_time(list[i]) && !self._done(list[i]) && !self._eval_thunk(list[i]) {
                self._visible_body(list[i])
            }
        }

        for var i: usize = 0; i < list.size(); ++i {
            if self._compile_time(list[i]) && !self._done(list[i]) && self._eval_thunk(list[i]) {
                self._thunk_reads_first(list[i], &vars)
                self._visible_body(list[i])
            }
        }

        self._eval_vars(vars, false)
        for var i: usize = 0; i < list.size(); ++i {
            if !self._compile_time(list[i]) {
                self._visible_body(list[i])
            }
        }
    }

    /// ## Namespace wrapper

    /// ## Functions

    /// ## Constructors that initialize a field in place (file header)

    /// The length of `t` when it is a fixed array of known length (the one
    /// kind of field whose slot hands its value over element by element),
    /// else u64::MAX. CtorInitCheck gated a generic length.
    prot fn _array_extent(self, t: *Type?) -> u64 {
        if t == &null || t->canonical == &null {
            return u64::MAX
        }

        var *c? = canon_unqual(t->canonical)
        if c == &null || !isa<FixedArrayType>(c) {
            return u64::MAX
        }

        var *a = cast<FixedArrayType>(c)
        if !a->has_number() {
            return u64::MAX
        }

        return a->size_bits
    }

    prot fn tu_is_void(self, t: *Type?) -> bool {
        var *c? = canon_unqual(t)
        if c == &null || !isa<BuiltinType>(c) {
            return false
        }

        var k = cast<BuiltinType>(c)->builtin
        return k == BuiltinKind::Void || k == BuiltinKind::Never
    }

    /// ## Names

    prot fn _is_self_decl(self, d: *Decl?) -> bool {
        var *p? = dyn_cast_if_present<ParamDecl>(d)
        return p != &null && p->is_self
    }

    prot fn _is_local(self, d: *Decl) -> bool {
        return decl_is_local(d)
    }

    /// ## Chains

    prot fn _base_is_self(self, e: *Expr) -> bool {
        var *ni? = dyn_cast<NamedIdentExpr>(e)
        if ni == &null {
            return false
        }

        return self._is_self_decl(ni->resolved_decl)
    }

    /// `t`'s canonical form with its own qualifiers and a C++ reference
    /// peeled: the type a read of it has as a value. A C++ reference to a
    /// pointer is that pointer: `ptrs[0]->id` on a `vector<*Node>` steps
    /// through `reference` (`Node*&`), and `.` there is clang's "is a pointer;
    /// did you mean '->'" (CL001E).
    prot fn _value_type(self, t: *Type?) -> *Type? {
        if t == &null {
            return &null
        }

        var *c? = t->canonical
        if c == &null {
            c = t
        }

        c = canon_unqual(c)
        if isa_and_present<CXXLValueRefType>(c) {
            c = canon_unqual(cast<CXXLValueRefType>(unwrap!(c))->referee)
        } else if isa_and_present<CXXRValueRefType>(c) {
            c = canon_unqual(cast<CXXRValueRefType>(unwrap!(c))->referee)
        }

        return c
    }

    prot fn _type_is_pointer(self, t: *Type?) -> bool {
        var *c? = self._value_type(t)
        return c != &null && c->kind == TypeKind::PointerType
    }

    /// ## Calls

    /// ## Closures

    prot fn _is_extension_member(self, d: *Decl?) -> bool {
        return decl_extension_of(d) != &null
    }

    prot fn _is_type_decl(self, d: *Decl?) -> bool {
        return isa_and_present<ClassDecl>(d)
            || isa_and_present<StructDecl>(d)
            || isa_and_present<UnionDecl>(d)
            || isa_and_present<EnumDecl>(d)
    }

    /// An untyped `e` reached codegen: I011W at its source (CodegenICE).
    prot fn _ice_untyped(self, e: *Expr, const msg: string) {
        codegen_ice(
            self._cg->ctx,
            DiagID::I011W,
            e->range,
            f"{msg} ({to_string(e->kind)})",
        )
    }

    /// ICE naming the Kairo source at `at` (CodegenICE).
    prot fn _ice(self, at: SourceRange, const msg: string) {
        codegen_ice(self._cg->ctx, at, msg)
    }

    /// The file whose tables the body being emitted indexes: its function's,
    /// which for a foreign template or inline body is not this TU's; or the
    /// namespace-scope variable's whose initializer is emitted (a foreign
    /// eval binding's, Compiler/Spec/Eval.md#eval-bindings).
    prot fn _owning_fid(self) -> u32 {
        if self._cur_fn != &null {
            return Speller::fid_of(self._cur_fn)
        }

        if self._cur_global != &null {
            return Speller::fid_of(self._cur_global)
        }

        return unwrap!(self._cg->tu)->fid
    }

    /// ## Base initializers

    prot fn _is_ctor(self, f: *FunctionDecl?) -> bool {
        return decl_is_ctor(f, self._cg->ctx)
    }

    /// ## Operators

    /// ## Integer arithmetic: the wrap forms
    ///
    /// Kairo's integer `+ - *`, unary `-` and `~`, `++`/`--`, shifts and the
    /// matching compound assignments compute modulo 2^width of the node's
    /// type, and no C++ promotion is observable. Each is spelled inline in an
    /// unsigned carrier never narrower than `unsigned int` (Speller::
    /// wrap_carrier), which clang compiles to the instructions of the plain
    /// operator wherever that one has no UB. Division and remainder check a
    /// zero divisor (a crash) and `MIN / -1`. A form that needs an operand
    /// twice, or must evaluate a place once, binds it in a statement
    /// expression. Imported C++ keeps C++ semantics; floats, pointers, enums
    /// and records are untouched. `no_wrap` (proven not to overflow) prints
    /// C++'s operator.

    /// `e`, parens aside.
    prot fn _strip(self, e: *Expr?) -> *Expr? {
        var *x? = e
        while x != &null && isa<ParenExpr>(x) {
            x = cast<ParenExpr>(x)->inner
        }

        return x
    }

    /// ## dependent operands (a duck `<T: type>` body)
    ///
    /// Whether T is an integer is decided at instantiation: the operands are
    /// bound, and a lambda chooses with `if constexpr` between the wrap form
    /// on T's carrier (`__make_unsigned(T)` promoted to at least `unsigned`)
    /// and T's own operator. Clang folds the choice away; the lambda is local
    /// and unnamed, so no helper symbol exists.

    /// ## Initializers
}
