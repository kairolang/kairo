/// --- The Kairo Project ------------------------ Native/ClangCopyWalk.k --- ///
///
///   Whether a C++ function's body copies a Kairo record that has no copy,
///   given to it by `const T&`: MoveCheck asks it of each C++ call that
///   passes such a value, and reports the copy at the argument before the
///   backend compiles the body (SC182E).
///
///   An answer of yes is an error, so it is given only where the copy is
///   certain for the real record. What the header set holds is the record's
///   stand-in (TypeExport): its copy and move are the record's, its other
///   members are not there. Anything that could have gone another way for
///   the real record is answered no, and the backend reports the call.
///
///     - A function of the toolchain's C++ library (push_back): its body and
///       the library bodies it calls are instantiated, and the answer is yes
///       when clang's errors in them are the deleted copy of this record and
///       nothing else. Which branch the library takes does not depend on a
///       record's other members, so the stand-in is enough, unless a
///       template argument is a class from a user's header (an allocator,
///       a comparator), whose code could look.
///     - Any other function: its PATTERN is read, for a copy of the
///       parameter written in it (`T c = t`, `return t`, `T(t)`, `new T(t)`,
///       a member initialised from it, a by-value parameter it is passed
///       to), outside any `if constexpr` and any lambda. A template
///       compiles every other statement for every T. The parameter is
///       followed into a method of the same class, into a function template
///       named with its scope and nothing to choose from, `max_depth`
///       calls, and into a method of a library container spelled out there.
///       A function that another template or constrained overload of the
///       same name competes with is not judged: the real record may select
///       the other one.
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
ffi "c++" import "clang/AST/Decl.h"
ffi "c++" import "clang/AST/DeclCXX.h"
ffi "c++" import "clang/AST/DeclTemplate.h"
ffi "c++" import "clang/AST/Expr.h"
ffi "c++" import "clang/AST/ExprCXX.h"
ffi "c++" import "clang/AST/Stmt.h"
ffi "c++" import "clang/AST/TemplateBase.h"
ffi "c++" import "clang/AST/TemplateName.h"
ffi "c++" import "clang/AST/Type.h"
ffi "c++" import "clang/Sema/Sema.h"
ffi "c++" import "llvm/ADT/SmallPtrSet.h"
ffi "c++" import "llvm/ADT/SmallVector.h"

import Native::ClangDiag::{
    CopyDeletedBy,
    clang_names_record,
    detail::copy_deleted,
}
import Native::ClangMoveWalk::{
    CxxLibRoots,
    CxxMoveCache,
    CxxMoveKey,
    cxx_body_of,
    cxx_unevaluated,
}

/// Library functions one question reads before it gives up.
eval COPY_WALK_BODIES: u32 = 256
/// How far a template argument is followed into its own arguments.
eval COPY_WALK_TYPE_DEPTH: u32 = 6

pub class CxxCopyWalk {
    priv var S:         unsafe *clang::Sema
    priv var C:         *CxxMoveCache
    priv var roots:     *const CxxLibRoots
    priv var max_depth: u32
    priv var name:      string              = "" ///< the record asked about, as clang names it.
    /// The walk of a library function: the functions read, and what their
    /// errors were about.
    priv var seen:   llvm::SmallPtrSet<unsafe *const clang::FunctionDecl, 32>
    priv var copied: bool                                                     = false
    priv var other:  bool                                                     = false
    /// The walk of any other function: the patterns read.
    priv var followed: llvm::SmallPtrSet<unsafe *const clang::FunctionDecl, 8>

    pub fn CxxCopyWalk(self,
                       s:     unsafe *clang::Sema,
                       c:     *CxxMoveCache,
                       depth: u32,
                       lib:   *const CxxLibRoots) {
        self.S         = s
        self.C         = c
        self.max_depth = depth
        self.roots     = lib
    }

    /// The record parameter `idx` of `fd` takes by `const X&`, when it is
    /// the stand-in of a Kairo record that has no copy; else null. Reads no
    /// body, so it is asked first.
    pub static fn borrowed(fd:  unsafe *const clang::FunctionDecl,
                           idx: u32) -> unsafe *const clang::CXXRecordDecl {
        if fd == &null || idx >= fd->getNumParams() {
            return &null
        }

        var        pt  = fd->getParamDecl(idx)->getType()
        var        by  = CopyDeletedBy::Declared
        var unsafe *rd = Self::const_ref(pt)->getAsCXXRecordDecl()
        if !pt->isLValueReferenceType()
            || rd == &null
            || rd->getLocation().isValid()
            || !copy_deleted(rd, unsafe &by) {
            return &null
        }

        return rd
    }

    /// Does the body of `fd` copy what parameter `idx`, which takes `rec`
    /// (borrowed), refers to?
    pub fn copies(self,
                  fd:  unsafe *const clang::FunctionDecl,
                  idx: u32,
                  rec: unsafe *const clang::CXXRecordDecl) -> bool {
        var key   = CxxMoveKey { fd: fd, idx: idx as i32 }
        var *hit? = self.C->copied.get(key)
        if hit != &null {
            return *unwrap!(hit)
        }

        self.name = string(rec->getQualifiedNameAsString())
        self.followed.clear()
        var yes = if self.in_library(fd) => self.library(fd)
                  else => self.chosen(fd) && self.pattern(fd, fd, idx, 0)
        self.C->copied[key] = yes
        return yes
    }

    /// The referee of `const X&`, canonical and without its qualifiers, or
    /// `t` itself for any other type.
    priv static fn const_ref(t: clang::QualType) -> clang::QualType {
        var unsafe *r = t->getAs<clang::LValueReferenceType>()
        if r == &null {
            return t
        }

        var to = r->getPointeeType().getCanonicalType()
        if !to.isConstQualified() || to.isVolatileQualified() {
            return t
        }

        return to.getUnqualifiedType()
    }

    priv fn in_library(self, d: unsafe *const clang::Decl) -> bool {
        return self.roots->library_at(
            self.S->getSourceManager(),
            d->getLocation(),
            false,
        ) == 1
    }

    /// # a library function

    /// clang's errors in `fd`'s body and in the library bodies it calls are
    /// the deleted copy of the record, and only that.
    priv fn library(self, fd: unsafe *const clang::FunctionDecl) -> bool {
        if !self.plain_args(fd->getTemplateSpecializationArgs(), 0) {
            return false
        }

        var unsafe *dc = fd->getDeclContext()
        while dc->isRecord() {
            var unsafe *cs = llvm::dyn_cast<clang::ClassTemplateSpecializationDecl>(
                dc,
            )

            if cs != &null && !self.plain_args(unsafe &cs->getTemplateArgs(), 0) {
                return false
            }

            dc = dc->getParent()
        }

        self.seen.clear()
        self.copied = false
        self.other  = false
        self.reach(fd)
        return self.copied && !self.other
    }

    /// No argument is, or holds, a class or enum from a user's header.
    priv fn plain_args(self, al: unsafe *const clang::TemplateArgumentList, depth: u32) -> bool {
        if al == &null {
            return true
        }

        for a in al->asArray() {
            if a.getKind() == clang::TemplateArgument::Pack {
                for p in a.pack_elements() {
                    if !self.plain_arg(p, depth) {
                        return false
                    }
                }
            } else if !self.plain_arg(a, depth) {
                return false
            }
        }

        return true
    }

    priv fn plain_arg(self, const a: clang::TemplateArgument, depth: u32) -> bool {
        if a.getKind() == clang::TemplateArgument::Integral {
            return true
        }

        if a.getKind() != clang::TemplateArgument::Type || depth > COPY_WALK_TYPE_DEPTH {
            return false
        }

        var t = a.getAsType().getCanonicalType()
        loop {
            var to = t->getPointeeType()
            if to.isNull() {
                break
            }

            t = to.getCanonicalType()
        }

        if t->isBuiltinType() {
            return true
        }

        var unsafe *td = t->getAsTagDecl()
        if td == &null {
            return false
        }

        // A stand-in has no place in any file.
        if !td->getLocation().isValid() {
            return true
        }

        var unsafe *cs = llvm::dyn_cast<clang::ClassTemplateSpecializationDecl>(
            td,
        )

        return self.in_library(td)
            && (cs == &null || self.plain_args(unsafe &cs->getTemplateArgs(), depth + 1))
    }

    /// Reads `fd`'s body and those of the library functions it calls.
    priv fn reach(self, fd: unsafe *const clang::FunctionDecl) {
        if fd == &null || self.other || !self.in_library(fd) || !self.seen.insert(fd).second {
            return
        }

        if self.seen.size() > COPY_WALK_BODIES {
            self.other = true
            return
        }

        var        failed = false
        var unsafe *def   = cxx_body_of(self.S, &self.C->faults, fd, &failed)
        if failed {
            self.C->faults.failed.insert(fd)
        }

        var *f? = self.C->faults.of(fd)
        if f != &null {
            if f->other
                || !f->assigned.is_empty() && !clang_names_record(f->assigned, self.name)
                || !f->copied.is_empty() && !clang_names_record(f->copied, self.name) {
                self.other = true
                return
            }

            self.copied = self.copied || !f->copied.is_empty()
        }

        if def == &null {
            return
        }

        var unsafe *ctor = llvm::dyn_cast<clang::CXXConstructorDecl>(def)
        if ctor != &null {
            for ci in ctor->inits() {
                self.calls(ci->getInit())
            }
        }

        self.calls(def->getBody())
    }

    priv fn calls(self, s: unsafe *const clang::Stmt) {
        if s == &null || self.other || cxx_unevaluated(s) {
            return
        }

        var unsafe *c = llvm::dyn_cast<clang::CallExpr>(s)
        if c != &null {
            self.reach(c->getDirectCallee())
        }

        var unsafe *ce = llvm::dyn_cast<clang::CXXConstructExpr>(s)
        if ce != &null {
            self.reach(ce->getConstructor())
        }

        for child in s->children() {
            self.calls(child)
        }
    }

    /// # a function of any other header

    /// `fd` is the only candidate its arguments' other members can select:
    /// no other function template or constrained function has its name
    /// there, and no partial specialization competes for its class.
    priv static fn chosen(fd: unsafe *const clang::FunctionDecl) -> bool {
        var unsafe *pat = fd->getTemplateInstantiationPattern()
        if pat == &null {
            return false
        }

        var unsafe *own   = pat->getDescribedFunctionTemplate()
        var unsafe *self_ = pat->getCanonicalDecl()
        for r in pat->getDeclContext()->getRedeclContext()->lookup(pat->getDeclName()) {
            var unsafe *u  = r->getUnderlyingDecl()
            var unsafe *ft = llvm::dyn_cast<clang::FunctionTemplateDecl>(u)
            if ft != &null && (own == &null || ft->getCanonicalDecl() != own->getCanonicalDecl()) {
                return false
            }

            var unsafe *f = llvm::dyn_cast<clang::FunctionDecl>(u)
            if f != &null
                && f->getCanonicalDecl() != self_
                && f->getTrailingRequiresClause().ConstraintExpr != &null {
                return false
            }
        }

        var unsafe *dc = fd->getDeclContext()
        while dc->isRecord() {
            var unsafe *cs = llvm::dyn_cast<clang::ClassTemplateSpecializationDecl>(
                dc,
            )

            if cs != &null {
                var ps: llvm::SmallVector<unsafe *clang::ClassTemplatePartialSpecializationDecl, 2>
                cs->getSpecializedTemplate()->getPartialSpecializations(&ps)
                if !ps.empty() {
                    return false
                }
            }

            dc = dc->getParent()
        }

        return true
    }

    /// One pattern read for a copy of its parameter.
    class Body {
        pub var p:     unsafe *const clang::ParmVarDecl  = &null ///< `const T& p`.
        pub var t:     clang::QualType ///< T.
        pub var ret:   clang::QualType ///< the declared return type.
        pub var inst:  unsafe *const clang::FunctionDecl = &null ///< the instance of the pattern, or null.
        pub var depth: u32                               = 0
    }

    /// The pattern of `fd` copies its parameter `idx`. `inst` is the
    /// instance being asked about when `fd` is its pattern, or null.
    priv fn pattern(self,
                    fd:    unsafe *const clang::FunctionDecl,
                    inst:  unsafe *const clang::FunctionDecl,
                    idx:   u32,
                    depth: u32) -> bool {
        var pat: unsafe *const clang::FunctionDecl = fd->getTemplateInstantiationPattern()
        if pat == &null {
            pat = fd
        }

        var def: unsafe *const clang::FunctionDecl = &null
        if depth > self.max_depth
            || !pat->hasBody(&def)
            || def == &null
            || def->getBody() == &null
            || idx >= def->getNumParams()
            || def->getNumParams() != fd->getNumParams()
            || !self.followed.insert(def).second {
            return false
        }

        var b = CxxCopyWalk::Body()
        b.p     = def->getParamDecl(idx)
        b.t     = Self::const_ref(b.p->getType())
        b.ret   = def->getReturnType()
        b.inst  = inst
        b.depth = depth
        // A `T` the arguments give; a reference to anything else is not
        // what `const X&` was made from.
        if b.t->isReferenceType() || !b.t->isDependentType() {
            return false
        }

        var unsafe *ctor = llvm::dyn_cast<clang::CXXConstructorDecl>(def)
        if ctor != &null {
            for ci in ctor->inits() {
                if ci->isMemberInitializer()
                    && Self::is_t(b, ci->getMember()->getType())
                    && Self::is_p(b, ci->getInit()) {
                    return true
                }

                if self.read(b, ci->getInit()) {
                    return true
                }
            }
        }

        return self.read(b, def->getBody())
    }

    /// `t` is T itself, by value.
    priv static fn is_t(const b: CxxCopyWalk::Body, t: clang::QualType) -> bool {
        return !t.isNull()
            && !t->isReferenceType()
            && t.getCanonicalType().getUnqualifiedType() == b.t
    }

    /// `e_in` is the parameter, alone or as the one value of a `(p)`.
    priv static fn is_p(const b: CxxCopyWalk::Body, e_in: unsafe *const clang::Expr) -> bool {
        var unsafe *e = e_in
        if e != &null {
            var unsafe *pl = llvm::dyn_cast<clang::ParenListExpr>(e)
            if pl != &null {
                if pl->getNumExprs() != 1 {
                    return false
                }

                e = pl->getExpr(0)
            }
        }

        if e == &null {
            return false
        }

        var unsafe *d = llvm::dyn_cast<clang::DeclRefExpr>(
            e->IgnoreParenImpCasts(),
        )

        return d != &null && d->getDecl() == b.p
    }

    priv fn read(self, const b: CxxCopyWalk::Body, s: unsafe *const clang::Stmt) -> bool {
        if s == &null
            || cxx_unevaluated(s)
            || llvm::isa<clang::LambdaExpr>(s)
            || llvm::isa<clang::GenericSelectionExpr>(s)
            || llvm::isa<clang::ChooseExpr>(s) {
            return false
        }

        // The branch not taken is never compiled.
        var unsafe *i = llvm::dyn_cast<clang::IfStmt>(s)
        if i != &null && (i->isConstexpr() || i->isConsteval()) {
            return false
        }

        if Self::copy_here(b, s) {
            return true
        }

        var unsafe *c = llvm::dyn_cast<clang::CallExpr>(s)
        if c != &null && self.passed(b, c) {
            return true
        }

        for child in s->children() {
            if self.read(b, child) {
                return true
            }
        }

        return false
    }

    /// `s` itself copies the parameter. A braced `T{p}` is left out: it may
    /// select a constructor that takes a list.
    priv static fn copy_here(const b: CxxCopyWalk::Body, s: unsafe *const clang::Stmt) -> bool {
        var unsafe *ds = llvm::dyn_cast<clang::DeclStmt>(s)
        if ds != &null {
            for d in ds->decls() {
                var unsafe *v = llvm::dyn_cast<clang::VarDecl>(d)
                if v == &null || !Self::is_p(b, v->getInit()) {
                    continue
                }

                var unsafe *au = llvm::dyn_cast<clang::AutoType>(
                    v->getType().getTypePtr(),
                )

                if Self::is_t(b, v->getType())
                    || au != &null && !au->isConstrained() && !au->isDecltypeAuto() {
                    return true
                }
            }

            return false
        }

        var unsafe *r = llvm::dyn_cast<clang::ReturnStmt>(s)
        if r != &null {
            return Self::is_t(b, b.ret) && Self::is_p(b, r->getRetValue())
        }

        var unsafe *u = llvm::dyn_cast<clang::CXXUnresolvedConstructExpr>(s)
        if u != &null {
            return !u->isListInitialization()
                && u->getNumArgs() == 1
                && Self::is_t(b, u->getTypeAsWritten())
                && Self::is_p(b, u->getArg(0))
        }

        if llvm::isa<clang::CXXFunctionalCastExpr>(s)
            || llvm::isa<clang::CXXStaticCastExpr>(s)
            || llvm::isa<clang::CStyleCastExpr>(s) {
            var unsafe *x = llvm::cast<clang::ExplicitCastExpr>(s)
            return Self::is_t(b, x->getTypeAsWritten()) && Self::is_p(b, x->getSubExpr())
        }

        var unsafe *n = llvm::dyn_cast<clang::CXXNewExpr>(s)
        return n != &null
            && !n->isArray()
            && Self::is_t(b, n->getAllocatedType())
            && Self::is_p(b, n->getInitializer())
    }

    /// The call `c` hands the parameter to a function that copies it: by
    /// value, or by `const T&` to one whose body does.
    priv fn passed(self, const b: CxxCopyWalk::Body, c: unsafe *const clang::CallExpr) -> bool {
        var   at: u32 = 0
        const n:  u32 = c->getNumArgs()
        while at < n && !Self::is_p(b, c->getArg(at)) {
            at += 1
        }

        if at == n {
            return false
        }

        var unsafe *callee = c->getCallee()->IgnoreParenImpCasts()
        var unsafe *dm = llvm::dyn_cast<clang::CXXDependentScopeMemberExpr>(
            callee,
        )

        if dm != &null {
            return self.contained(b, c, dm, at)
        }

        var to: unsafe *const clang::FunctionDecl = &null
        var unsafe *me = llvm::dyn_cast<clang::MemberExpr>(callee)
        if me != &null {
            // A method of the class being defined, with one declaration.
            var unsafe *md = llvm::dyn_cast<clang::CXXMethodDecl>(
                me->getMemberDecl(),
            )

            if md == &null || md->isVirtual() {
                return false
            }

            to = md
        }

        var unsafe *ul = llvm::dyn_cast<clang::UnresolvedLookupExpr>(callee)
        if ul != &null {
            // An unqualified name also finds functions beside the record.
            if ul->requiresADL() || ul->hasExplicitTemplateArgs() || ul->getNumDecls() != 1 {
                return false
            }

            var unsafe *ft = llvm::dyn_cast<clang::FunctionTemplateDecl>(
                (*ul->decls_begin())->getUnderlyingDecl(),
            )

            if ft == &null
                || ft->hasAssociatedConstraints()
                || ft->getTemplateParameters()->size() != 1 {
                return false
            }

            to = ft->getTemplatedDecl()
        }

        if to == &null || at >= to->getNumParams() {
            return false
        }

        // T, or the callee's own U that T deduces.
        var pt = to->getParamDecl(at)->getType()
        var ct = pt.getCanonicalType().getUnqualifiedType()
        var of = Self::const_ref(pt)
        if ul == &null && of != b.t
            || ul != &null && !llvm::isa<clang::TemplateTypeParmType>(of.getTypePtr()) {
            return false
        }

        return ct == of || self.pattern(to, self.called(b.inst, c), at, b.depth + 1)
    }

    /// `c` calls a method of a library container spelled out in the pattern
    /// (`std::vector<T> v; v.push_back(p)`) that copies its argument. The
    /// type is read from the pattern, where no trait can have chosen it, and
    /// the method from the instance.
    priv fn contained(self,
                      const b: CxxCopyWalk::Body,
                      c:       unsafe *const clang::CallExpr,
                      dm:      unsafe *const clang::CXXDependentScopeMemberExpr,
                      at:      u32) -> bool {
        var t = dm->getBaseType()
        if dm->isArrow() && !t.isNull() {
            t = t->getPointeeType()
        }

        if t.isNull() || !self.spelled(b, t, 0) {
            return false
        }

        var unsafe *fd = self.called(b.inst, c)
        var unsafe *rd = Self::borrowed(fd, at)
        return rd != &null
            && clang_names_record(
                string(rd->getQualifiedNameAsString()),
                self.name,
            )
            && self.in_library(fd)
            && self.library(fd)
    }

    /// `t_in` is a library class template over T, builtin types and others
    /// like it.
    priv fn spelled(self, const b: CxxCopyWalk::Body, t_in: clang::QualType, depth: u32) -> bool {
        var        t   = t_in.getCanonicalType()
        var unsafe *ts = t->getAs<clang::TemplateSpecializationType>()
        if ts == &null || depth > COPY_WALK_TYPE_DEPTH {
            return false
        }

        var unsafe *td = ts->getTemplateName().getAsTemplateDecl()
        if td == &null || !llvm::isa<clang::ClassTemplateDecl>(td) || !self.in_library(td) {
            return false
        }

        for a in ts->template_arguments() {
            if a.getKind() != clang::TemplateArgument::Type {
                return false
            }

            if !Self::is_t(b, a.getAsType())
                && !a.getAsType()->isBuiltinType()
                && !self.spelled(b, a.getAsType(), depth + 1) {
                return false
            }
        }

        return true
    }

    /// The function the instance `inst` calls where its pattern has `c`, or
    /// null: an instantiated call keeps its place in the header.
    priv fn called(self,
                   inst: unsafe *const clang::FunctionDecl,
                   c:    unsafe *const clang::CallExpr) -> unsafe *const clang::FunctionDecl {
        if inst == &null {
            return &null
        }

        var        failed = false
        var unsafe *def   = cxx_body_of(self.S, &self.C->faults, inst, &failed)
        if failed {
            self.C->faults.failed.insert(inst)
        }

        return if def == &null => &null else => Self::call_at(def->getBody(), c->getRParenLoc())
    }

    priv static fn call_at(s:  unsafe *const clang::Stmt,
                           at: clang::SourceLocation) -> unsafe *const clang::FunctionDecl {
        if s == &null {
            return &null
        }

        var unsafe *c = llvm::dyn_cast<clang::CallExpr>(s)
        if c != &null && c->getRParenLoc() == at {
            return c->getDirectCallee()
        }

        for child in s->children() {
            var unsafe *f = Self::call_at(child, at)
            if f != &null {
                return f
            }
        }

        return &null
    }
}
