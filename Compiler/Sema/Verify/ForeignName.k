/// --- The Kairo Project -------------------- Sema/Verify/ForeignName.k --- ///
///
/// Verify that every user-declared name is spellable as a C++
/// identifier. Kairo emits identical spellings across the FFI
/// boundary (no mangling), so a name that collides with a C++
/// keyword or a reserved identifier pattern cannot be emitted and
/// cannot be called from real C++.
///
///   \detail
///     Two rule families, both reported at the DECLARATION, never at a use:
///       1. C++ KEYWORDS   set built from clang's own tables (see
///          ForeignReservedWords.k), so it cannot drift from what clang rejects.
///       2. RESERVED PATTERNS   double underscore anywhere and leading
///          underscore + uppercase, which [lex.name]/3 reserves at every
///          scope, and a plain leading underscore, which C++ reserves only
///          at global scope. Not keywords, so clang accepts them; UB to
///          define where C++ reserves them, and an interop hazard.
///
///     The everywhere-reserved patterns apply to every user-written name,
///     locals and members included. A plain leading underscore is checked
///     only on a declaration C++ can name by its spelling (_exported): a
///     `pub` one, or an unmarked or `prot` one under a module.k, which the
///     C++ files of that directory see. A `priv` one, or any declaration of
///     a file with no module.k above it, is named only by Kairo, and C++
///     allows `_count` at class and local scope.
///
///     The same walk reports the naming conventions (SC388W, rules in
///     NamingStyle.k) through _style: user files only, never on a name C
///     or C++ spells (FFI linkage, imported, `@export`), a constructor, an
///     operator, `main` or a compiler-made declaration.
///
///     RecoveryDecl nodes never reach _check: their `kind` is RecoveryDecl,
///     so the RAV dispatch never routes them to a visit_*_decl hook.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   See: https://www.kairolang.org/LICENSE
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import AST::AttrFacts::AttrFacts
import AST::DeclFacts::{
    decl_has_ffi_linkage,
    decl_is_imported,
    decl_is_written_ctor,
}
import AST::ForeignReservedWords::{
    CxxKeywordSet,
    cxx_reserved_everywhere,
    cxx_reserved_reason,
    is_c_scalar_keyword,
}
import AST::LangItems::{
    LowerTargets,
    entry_point_name,
}
import AST::Mixin::Annotation::VisibilityKind
import AST::Node::Base::Decl
import AST::Node::CanonicalNodes::{
    is_reserved_lane_name,
    lane_shape_of,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
    isa_and_present,
}
import AST::Node::Declarations
import AST::Node::Expressions
import AST::Node::Patterns::BindingPattern
import AST::Node::Statements
import AST::Node::Types::ChainType
import AST::VisibilityFacts::tu_module_dir
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Diagnostic::Registry::DiagID
import Sema::SemaContext::{
    NamingPending,
    SemaContext,
}
import Sema::Verify::NamingStyle::{
    NameStyle,
    binding_name_style,
    name_style_message,
    name_style_suggestion,
}
import Support::NullAddr::is_null_addr
import Token::Token::Token
import Token::TokenKind::{
    TokenKind,
    is_annotation,
}

pub class CxxNameCheck derives RecursiveASTVisitor<CxxNameCheck> {
    pub var sc: *SemaContext
    var     kw: CxxKeywordSet ///< table-local index set; dies with the pass.
    /// Functions and closures being walked: a variable declared at depth 0
    /// is a module's or a type's, one deeper is a local, which C++ never names.
    priv var _fn_depth: u32 = 0
    /// Statement blocks being walked (bodies, a script's top-level `if`
    /// and loops): a binding inside one is a local, for the naming
    /// conventions (SC005W keeps _fn_depth). A file-scope `eval if` arm is
    /// not counted: its taken arm's declarations are the file's.
    priv var _stmt_depth: u32 = 0
    /// The next block is an arm of a file-scope `eval if`.
    priv var _eval_arm: bool = false
    /// Walking an out-of-line definition's signature: its parameter names
    /// repeat the declaration in the class, which is the one reported.
    priv var _ool_sig: bool = false
    /// The function whose parameters are being walked; null in a closure.
    priv var _cur_fn: *Declarations::FunctionDecl? = null
    /// Inside a declaration C or C++ spells (an FFI record, a bodiless FFI
    /// function's parameters): its names are not the user's to choose.
    priv var _ffi_depth: u32 = 0
    /// A user file: the library roots are not linted (SemaContext::in_library).
    priv var _style_on: bool = false

    fn CxxNameCheck(self, sc: *SemaContext) {
        self.sc = sc
    }

    fn run(self) {
        var *tu? = self.sc->tu
        if tu == &null || tu->program == &null {
            return
        }

        // Requires a fully-populated imm table: see ForeignReservedWords.k.
        self.kw.build(self.sc->ctx->get_imm_table())
        self._style_on = !tu->is_foreign && !self.sc->in_library()
        self.sc->naming_pending.clear()

        self.run(tu)
    }

    /// `what` is the noun used in the message ("function", "class", ...).
    /// `exported` is whether C++ can name the declaration (_exported); a
    /// plain leading underscore is reported only then.
    priv fn _check(self, name: Token, const what: string, exported: bool) {
        // A primitive type's name always denotes the type, so a declaration
        // it names could never be used (S047E is the parser's half, for a
        // function's name). A name a macro made keeps its kind in the
        // expansion record.
        var kind = self.sc->ctx->unwrap_token(name).kind
        if is_annotation(kind) && kind != TokenKind::AtComment {
            var nm = self.sc->ctx->get_spelling(name)
            self.sc->diag->report(
                DiagID::SC331E,
                name.range.start,
                f"{what} name '{nm}' is the name of a primitive type, which it always denotes; choose another name",
            ).first(name.range)->emit()
            return
        }

        // get_ident_imm unwraps macro-expansion chains and yields u32(-1)
        // for anything that is not an identifier: an empty/absent name
        // token (anonymous module, unnamed param) lands there and is
        // correctly skipped.
        var imm = self.sc->ctx->get_ident_imm(name)
        if imm == u32::MAX {
            return
        }

        if self.kw.contains(imm) {
            var kw = self.sc->ctx->get_spelling(name)
            self.sc->diag->report(
                DiagID::SC004E,
                name.range.start,
                f"{what} name '{kw}' is a C++ keyword; C++ sees a Kairo name as written, so it cannot declare or name this one",
            ).first(name.range)->emit()
            return
        }

        var s = self.sc->ctx->get_spelling(name)

        // BEFORE the [lex.name] patterns below, not after: the reserved prefix
        // contains a double underscore, so cxx_reserved_reason would answer
        // first and report the generic pattern warning instead of this. The
        // compiler MINTS names with this prefix (LowerTargets: `op in` becomes
        // __kairo_contains, and so on), so a user declaring one risks UB:
        // it collides with an invented name in the emitted C++.
        var rp = LowerTargets::reserved_prefix()
        if s.starts_with(rp) {
            self.sc->diag->report(
                DiagID::SC017E,
                name.range.start,
                f"identifier '{s}' uses the reserved prefix '{rp}'",
            ).first(name.range)->emit()
            return
        }

        // The lane vector and `__builtin_simd_` names belong to the compiler
        // in every file, the builtin root's included.
        if is_reserved_lane_name(s) {
            var b = self.sc->diag->report(
                DiagID::SC402E,
                name.range.start,
                f"'{s}' is a compiler builtin and cannot be declared",
            )

            b.first(name.range)
            b.note(
                name.range.start,
                "every '__builtin_<lane>x<N>' and '__builtin_simd_*' name is reserved",
            )

            b.emit()
            return
        }

        // The builtin root IS the implementation the C++ rule reserves these
        // names for: a `__builtin_` intrinsic it declares (__builtin_niche_of)
        // is answered by the compiler, and spelled that way on purpose.
        if !is_null_addr(self.sc->g)
            && self.sc->g->is_builtin_fid(self.sc->ctx->fid)
            && self._is_intrinsic_name(s) {
            return
        }

        var why = cxx_reserved_reason(s)
        if !why.is_empty() {
            // Two messages, because only one of them is C++'s rule. A plain
            // `_lower` is reserved by C++ at global scope alone; Kairo
            // refuses it only where C++ code can spell the name (_exported).
            var msg = f"{what} name is reserved by C++ at every scope: {why}"
            if !cxx_reserved_everywhere(s) {
                if !exported {
                    return
                }

                msg = f"{what} name begins with an underscore, and C++ code can name it; it may collide with a name C++ reserves"
            }

            self.sc->diag->report(DiagID::SC005W, name.range.start, msg.copy()).first(
                name.range,
            )->emit()
        }
    }

    /// SC388W when `name` breaks `style`. `what` is the message's noun.
    /// Holds SC388W for `d` named `name` when the name breaks `style`;
    /// NamingFixIts reports it once the uses are bound. `what` is the
    /// message's noun.
    priv fn _style(self, d: *Decl?, name: Token, style: NameStyle, const what: string) {
        if !self._style_on || self._ffi_depth > 0 {
            return
        }

        // A macro expansion made the name: the user never spelled it here.
        // The decl keeps the wrapped token; get_ident_imm unwraps it.
        if name.kind == TokenKind::TkMacroExpand {
            return
        }

        // Not an identifier (an anonymous or recovered name, a primitive
        // type's name, which SC331E reports).
        if self.sc->ctx->get_ident_imm(name) == u32::MAX {
            return
        }

        var s = self.sc->ctx->get_spelling(name)
        // A reserved lane name is already SC402E (_check).
        if is_reserved_lane_name(s) {
            return
        }

        // The compiler made the name (an implicit decl, or one spelled with
        // `@` like `@global_allocator`, which no identifier can be): there is
        // nothing the user could rename.
        if (d != &null && unwrap!(d)->is_implicit) || (!s.is_empty() && s.data()[0] == ('@' as u8)) {
            return
        }

        var msg = name_style_message(what, s, style)
        if msg.is_empty() {
            return
        }

        var p = NamingPending()
        p.decl = d
        p.at   = name.range
        p.orig = s.copy()
        p.good = name_style_suggestion(s, style)
        p.msg  = msg.copy()
        if self._cur_fn != &null && isa_and_present<Declarations::ParamDecl>(d) {
            p.fn_of = self._cur_fn
            p.param_index = cast<Declarations::ParamDecl>(unwrap!(d))->index
        }

        self.sc->naming_pending.push(p)
    }

    /// `d`'s spelling is C's or C++'s: written with an FFI linkage, or
    /// imported from a header.
    priv fn _foreign_spelled(self, d: *Decl) -> bool {
        return decl_has_ffi_linkage(d) || decl_is_imported(d)
    }

    /// A record whose members C or C++ spell: none of its names are checked.
    priv fn _enter_record(self, d: *Decl) -> bool {
        if self._foreign_spelled(d) {
            self._ffi_depth++
            return true
        }

        return false
    }

    /// A type's name, once: at its definition, so a forward declaration
    /// before it is not a second report. Compiler-made records are skipped.
    priv fn _style_type(self, d: *Decl, name: Token, is_definition: bool, const what: string) {
        if is_definition && !d->is_implicit {
            self._style(d, name, NameStyle::Pascal, what)
        }
    }

    /// Whether C++ can name a declaration of visibility `v` by its spelling:
    /// a `pub` one always; an unmarked, `prot` or internal one when a module.k
    /// is above its file, which shares it with every file of that directory,
    /// the C++ files beside it included; a `priv` one never.
    priv fn _exported(self, v: VisibilityKind) -> bool {
        if v == VisibilityKind::Public {
            return true
        }

        if v == VisibilityKind::Private {
            return false
        }

        return !tu_module_dir(self.sc->tu).is_empty()
    }

    /// A bodiless FFI function's parameter names are usually the header's;
    /// a body makes them the user's again.
    fn traverse_function_decl(self, n: *Declarations::FunctionDecl) -> *Declarations::FunctionDecl {
        var foreign = !n->has_body() && self._foreign_spelled(n)
        if foreign {
            self._ffi_depth++
        }

        var sig     = self._ool_sig
        var *outer? = self._cur_fn
        self._ool_sig = n->is_out_of_line()
        self._cur_fn  = n
        self._fn_depth++
        var *r = RecursiveASTVisitor<CxxNameCheck>::traverse_function_decl(
            self,
            n,
        )

        self._fn_depth--
        self._ool_sig = sig
        self._cur_fn  = outer
        if foreign {
            self._ffi_depth--
        }

        return r
    }

    fn traverse_struct_decl(self, n: *Declarations::StructDecl) -> *Declarations::StructDecl {
        var foreign = self._enter_record(n)
        var *r = RecursiveASTVisitor<CxxNameCheck>::traverse_struct_decl(
            self,
            n,
        )

        if foreign {
            self._ffi_depth--
        }

        return r
    }

    fn traverse_class_decl(self, n: *Declarations::ClassDecl) -> *Declarations::ClassDecl {
        var foreign = self._enter_record(n)
        var *r = RecursiveASTVisitor<CxxNameCheck>::traverse_class_decl(self, n)
        if foreign {
            self._ffi_depth--
        }

        return r
    }

    fn traverse_union_decl(self, n: *Declarations::UnionDecl) -> *Declarations::UnionDecl {
        var foreign = self._enter_record(n)
        var *r = RecursiveASTVisitor<CxxNameCheck>::traverse_union_decl(self, n)
        if foreign {
            self._ffi_depth--
        }

        return r
    }

    fn traverse_enum_decl(self, n: *Declarations::EnumDecl) -> *Declarations::EnumDecl {
        var foreign = self._enter_record(n)
        var *r = RecursiveASTVisitor<CxxNameCheck>::traverse_enum_decl(self, n)
        if foreign {
            self._ffi_depth--
        }

        return r
    }

    fn traverse_interface_decl(self,
                               n: *Declarations::InterfaceDecl) -> *Declarations::InterfaceDecl {
        var foreign = self._enter_record(n)
        var *r = RecursiveASTVisitor<CxxNameCheck>::traverse_interface_decl(
            self,
            n,
        )

        if foreign {
            self._ffi_depth--
        }

        return r
    }

    fn traverse_compound_stmt(self, n: *Statements::CompoundStmt) -> *Statements::CompoundStmt {
        var arm = self._eval_arm
        var sig = self._ool_sig
        self._eval_arm = false
        self._ool_sig  = false
        if !arm {
            self._stmt_depth++
        }

        var *r = RecursiveASTVisitor<CxxNameCheck>::traverse_compound_stmt(
            self,
            n,
        )

        if !arm {
            self._stmt_depth--
        }

        self._eval_arm = arm
        self._ool_sig  = sig
        return r
    }

    fn traverse_conditional_stmt(self,
                                 n: *Statements::ConditionalStmt) -> *Statements::ConditionalStmt {
        var saved = self._eval_arm
        self._eval_arm = n->is_eval && self._at_file_scope()
        var *r = RecursiveASTVisitor<CxxNameCheck>::traverse_conditional_stmt(
            self,
            n,
        )

        self._eval_arm = saved
        return r
    }

    /// No function, closure or statement block encloses the walk: a binding
    /// here is a global (a script's top-level bindings stay globals).
    priv fn _at_file_scope(self) -> bool {
        return self._fn_depth == 0 && self._stmt_depth == 0
    }

    fn traverse_closure_expr(self, n: *Expressions::ClosureExpr) -> *Expressions::ClosureExpr {
        var sig     = self._ool_sig
        var *outer? = self._cur_fn
        self._ool_sig = false
        self._cur_fn  = &null
        self._fn_depth++
        var *r = RecursiveASTVisitor<CxxNameCheck>::traverse_closure_expr(
            self,
            n,
        )

        self._fn_depth--
        self._ool_sig = sig
        self._cur_fn  = outer
        return r
    }

    /// `s` starts `__builtin_`.
    priv fn _is_intrinsic_name(self, const s: string) -> bool {
        return s.starts_with(LowerTargets::clang_builtin_prefix())
    }

    /// Operators carry no user identifier: `op_token` is the spelling and
    /// its C++ form is synthesized by Lower/, not written by the user. Ctors
    /// share the type name and are checked at the type decl.
    fn visit_function_decl(self, n: *Declarations::FunctionDecl) -> bool {
        if n->is_operator {
            return true
        }

        self._check(n->name, "function", self._exported(n->visibility))
        if !self._fn_style_exempt(n) {
            self._style(n, n->name, NameStyle::Snake, "function")
        }

        return true
    }

    /// A function whose name is not the user's to style: compiler-made; C
    /// or C++ spells it (FFI, imported, `@export`); a constructor (named
    /// after its type); `main`; an override (its base's name); a prototype
    /// or out-of-line definition, whose declaration elsewhere is the one
    /// reported (classes-out-of-line.mdx: an out-of-line method is
    /// declared in its class).
    priv fn _fn_style_exempt(self, n: *Declarations::FunctionDecl) -> bool {
        if n->is_implicit || n->is_out_of_line() || n->abi == Declarations::AbiKind::Override {
            return true
        }

        if self._foreign_spelled(n) || !AttrFacts::export_name(n).is_empty() {
            return true
        }

        if n->is_method() {
            return decl_is_written_ctor(n, self.sc->ctx)
        }

        if !n->has_body() {
            return true
        }

        return self.sc->ctx->get_spelling(n->name) == entry_point_name()
    }

    /// A local or field the compiler made before this pass (the guards and
    /// the arena fields of `@allocator`) carries the reserved
    /// prefix on purpose.
    fn visit_variable_decl(self, n: *Declarations::VariableDecl) -> bool {
        if n->is_implicit {
            return true
        }

        self._check(
            n->name,
            "variable",
            self._fn_depth == 0 && self._exported(n->visibility),
        )

        if !self._foreign_spelled(n) {
            var style = binding_name_style(
                n->is_eval(),
                n->storage == Declarations::StorageClass::Const || n->const_binding,
                self._at_file_scope(),
            )

            self._style(
                n,
                n->name,
                style,
                if (style == NameStyle::UpperSnake) => ("constant") else => ("variable"),
            )
        }

        return true
    }

    fn visit_field_decl(self, n: *Declarations::FieldDecl) -> bool {
        if n->is_implicit {
            return true
        }

        self._check(n->name, "field", self._exported(n->visibility))
        var style = binding_name_style(n->is_eval(), n->is_const(), false)
        self._style(
            n,
            n->name,
            style,
            if (style == NameStyle::UpperSnake) => ("constant") else => ("field"),
        )

        return true
    }

    /// `self` is synthesized-by-grammar and never emitted as a C++ param
    /// name; `unname` params have no name to emit.
    fn visit_param_decl(self, n: *Declarations::ParamDecl) -> bool {
        if n->is_self {
            return true
        }

        if n->unname {
            return true
        }

        self._check(n->name, "parameter", false)
        if !self._ool_sig {
            self._style(n, n->name, NameStyle::Snake, "parameter")
        }

        return true
    }

    fn visit_generic_param_decl(self, n: *Declarations::GenericParamDecl) -> bool {
        self._check(n->name, "generic parameter", false)
        // A value parameter (`eval N: usize`) is a compile-time constant.
        if self._ool_sig {
            return true
        }

        if n->is_const_param {
            self._style(
                n,
                n->name,
                binding_name_style(true, true, false),
                "generic parameter",
            )
        } else {
            self._style(n, n->name, NameStyle::Pascal, "generic parameter")
        }

        return true
    }

    fn visit_struct_decl(self, n: *Declarations::StructDecl) -> bool {
        self._check(n->name, "struct", self._exported(n->visibility))
        self._style_type(n, n->name, n->is_this_definition, "struct")
        return true
    }

    fn visit_class_decl(self, n: *Declarations::ClassDecl) -> bool {
        self._check(n->name, "class", self._exported(n->visibility))
        self._style_type(n, n->name, n->is_this_definition, "class")
        return true
    }

    fn visit_interface_decl(self, n: *Declarations::InterfaceDecl) -> bool {
        self._check(n->name, "interface", self._exported(n->visibility))
        self._style_type(n, n->name, n->is_this_definition, "interface")
        return true
    }

    fn visit_enum_decl(self, n: *Declarations::EnumDecl) -> bool {
        self._check(n->name, "enum", self._exported(n->visibility))
        self._style_type(n, n->name, n->is_this_definition, "enum")
        return true
    }

    fn visit_enum_variant_decl(self, n: *Declarations::EnumVariantDecl) -> bool {
        self._check(n->name, "enum variant", self._exported(n->visibility))
        return true
    }

    fn visit_union_decl(self, n: *Declarations::UnionDecl) -> bool {
        self._check(n->name, "union", self._exported(n->visibility))
        self._style_type(n, n->name, n->is_this_definition, "union")
        return true
    }

    fn visit_type_alias_decl(self, n: *Declarations::TypeAliasDecl) -> bool {
        // std::ctypes names C's `long` `long`: a top-level alias is never
        // declared to C++, and its uses are spelled as the C type itself.
        var c_scalar = self.sc->in_library()
            && self._fn_depth == 0
            && is_c_scalar_keyword(self.sc->ctx->get_spelling(n->name))
        if !c_scalar {
            self._check(n->name, "type alias", self._exported(n->visibility))
        }

        // `type f32x4 = __builtin_f32x4`: the lane type's own short name
        // is not a PascalCase miss.
        if !self._foreign_spelled(n) && !self._lane_short_alias(n) {
            self._style(n, n->name, NameStyle::Pascal, "type alias")
        }

        return true
    }

    /// `n` names one of the 42 lane types by its spelling minus `__builtin_`.
    priv fn _lane_short_alias(self, n: *Declarations::TypeAliasDecl) -> bool {
        var *ct? = dyn_cast_if_present<ChainType>(n->aliased)
        if ct == &null || ct->segments.size() != 1 {
            return false
        }

        var *seg0? = ct->segments.get(0)
        if seg0 == &null || is_null_addr(seg0->name) {
            return false
        }

        var target = self.sc->ctx->get_spelling(seg0->name->name)
        return lane_shape_of(target).ok
            && "__builtin_" + self.sc->ctx->get_spelling(n->name) == target
    }

    /// Anonymous modules have no name token; get_ident_imm rejects it.
    fn visit_module_decl(self, n: *Declarations::ModuleDecl) -> bool {
        if n->is_anonymous {
            return true
        }

        self._check(n->name, "module", self._exported(n->visibility))
        return true
    }

    /// Pattern bindings become C++ locals after match lowering.
    fn visit_binding_pattern(self, n: *BindingPattern) -> bool {
        self._check(n->name, "binding", false)
        self._style(n->decl, n->name, NameStyle::Snake, "binding")
        return true
    }
}
