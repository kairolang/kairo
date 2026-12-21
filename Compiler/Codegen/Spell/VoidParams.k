/// --- The Kairo Project ------------- Codegen/Spell/VoidParams.k --- ///
///
/// What a generic's type parameter is used as, which decides its C++
/// argument at `void`. A parameter that holds an object of its argument
/// somewhere (a value, a reference, a read or a step through `*T`) is the
/// unit class there, C++ having no object of type `void`. One that is only
/// pointed to is C++'s `void`, so its `*T` is the `void*` a written
/// `*void` is and a value crosses between the two in every position.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c++" import "Native/Types.hh"

import AST::ASTSupport::FrozenList
import AST::Context::InstantiationRegistry::InstanceEntry
import AST::DeclFacts::{
    decl_extension_of,
    decl_is_imported,
    decl_is_instance,
    decl_written_type,
    peel_ref,
    representative,
}
import AST::ExprFacts::callee_decl
import AST::Kind::TypeKind::TypeKind
import AST::Node::Base::{
    Decl,
    Expr,
    Type,
}
import AST::Node::CanonicalNodes::{
    RecordType,
    canon_unqual,
}
import AST::Node::Casting::{
    cast,
    dyn_cast_if_present,
}
import AST::Node::Declarations::FunctionDecl
import AST::Node::Expressions::{
    AssignOperatorExpr,
    BinaryOperatorExpr,
    CallExpr,
    UnaryOperatorExpr,
}
import AST::Node::PrimaryExpressions::NamedIdentExpr
import AST::Node::Types::{
    CXXLValueRefType,
    CXXRValueRefType,
    FixedArrayType,
    FunctionPointerType,
    GenericParamType,
    MapType,
    NullableType,
    PointerType,
    SetType,
    TupleType,
    VectorType,
}
import AST::Visitor::RecursiveASTVisitor::RecursiveASTVisitor
import Codegen::Spell::Facts
import Codegen::Spell::Spell::Speller
import Codegen::Spell::Types
import Support::NullAddr::is_null_addr
import Token::TokenKind::TokenKind

/// One parameter of one generic declaration, read over the declaration (its
/// members and bodies included). `object`: the parameter holds an object of
/// its argument there. `passed` and `at`: the generics it is handed to
/// bare, as their argument `at` (`G<T>`, `g<T>(...)`), whose own use
/// decides it as well: an instance's argument is one C++ type for both.
pub class VoidParamScan derives RecursiveASTVisitor<VoidParamScan> {
    pub var owner:  *Decl
    pub var index:  u32
    pub var object: bool    = false
    pub var passed: [*Decl]
    pub var at:     [u32]

    pub fn VoidParamScan(self, owner: *Decl, index: u32) {
        self.owner = owner
        self.index = index
    }

    fn visit_decl(self, n: *Decl) -> bool {
        self.note(decl_written_type(n))
        var *f? = dyn_cast_if_present<FunctionDecl>(n)
        if f != &null {
            self.note(unwrap!(f)->return_type)
        }

        return true
    }

    fn visit_expr(self, n: *Expr) -> bool {
        self.note(n->type_)
        if self._steps(n) {
            self.object = true
        }

        var *c? = dyn_cast_if_present<CallExpr>(n)
        if c != &null {
            self._instance(unwrap!(c)->instance)
            var *cd? = callee_decl(c)
            for var i: usize = 0; i < unwrap!(c)->dep_args.size(); ++i {
                self._arg(cd, unwrap!(c)->dep_args[i], i)
            }
        }

        var *ni? = dyn_cast_if_present<NamedIdentExpr>(n)
        if ni != &null {
            self._instance(unwrap!(ni)->value_instance)
        }

        return true
    }

    /// `t` holds an object of the parameter, or hands it on (passed).
    pub fn note(self, t: *Type?) {
        if self._holds(t) {
            self.object = true
        }
    }

    priv fn _mine(self, t: *Type?) -> bool {
        var *g? = dyn_cast_if_present<GenericParamType>(canon_unqual(t))
        return g != &null
            && unwrap!(g)->param_index == self.index
            && unwrap!(g)->owner != &null
            && representative(unwrap!(g)->owner) == self.owner
    }

    /// `p` is a `*T` of the parameter, a reference to one included.
    priv fn _points_here(self, p: *Type?) -> bool {
        if p == &null || p->canonical == &null {
            return false
        }

        var *pt? = dyn_cast_if_present<PointerType>(
            canon_unqual(peel_ref(canon_unqual(p->canonical))),
        )

        return pt != &null && self._mine(unwrap!(pt)->pointee)
    }

    /// A step through a `*T`: `p + i`, `p - q`, `p += i`, `++p`. Its
    /// stride is the size of T's object.
    priv fn _steps(self, n: *Expr) -> bool {
        var *b? = dyn_cast_if_present<BinaryOperatorExpr>(n)
        if b != &null {
            var k = unwrap!(b)->op_token.kind
            return (k == TokenKind::OpPlus || k == TokenKind::OpMinus)
                && (self._points_here(unwrap!(b)->lhs->type_) || self._points_here(unwrap!(b)->rhs->type_))
        }

        var *a? = dyn_cast_if_present<AssignOperatorExpr>(n)
        if a != &null {
            var k = unwrap!(a)->op_token.kind
            return (k == TokenKind::OpPlusEqual || k == TokenKind::OpMinusEqual)
                && self._points_here(unwrap!(a)->lhs->type_)
        }

        var *u? = dyn_cast_if_present<UnaryOperatorExpr>(n)
        if u != &null {
            var k = unwrap!(u)->op_token.kind
            return (k == TokenKind::OpPlusPlus || k == TokenKind::OpMinusMinus)
                && self._points_here(unwrap!(u)->operand->type_)
        }

        return false
    }

    priv fn _instance(self, e: *InstanceEntry?) {
        if e == &null {
            return
        }

        for var i: usize = 0; i < unwrap!(e)->args.size(); ++i {
            self._arg(unwrap!(e)->primary, unwrap!(e)->args[i], i)
        }
    }

    /// `a`, argument `i` of the generic `g`.
    priv fn _arg(self, g: *Decl?, a: *Type?, i: usize) {
        if !self._mine(a) {
            self.note(a)
            return
        }

        var *rg? = representative(g)
        if rg == &null {
            self.object = true
            return
        }

        self.passed.push(unwrap!(rg))
        self.at.push(i as u32)
    }

    priv fn _list(self, const l: FrozenList<*Type>) -> bool {
        for var i: usize = 0; i < l.size(); ++i {
            if self._holds(l[i]) {
                return true
            }
        }

        return false
    }

    /// `t` holds an object of the parameter: names it other than as a
    /// pointee. A record argument that is the parameter itself is handed on
    /// (passed). A dependent type this does not take apart holds one: the
    /// unit class is the answer that needs nothing of the type.
    priv fn _holds(self, t: *Type?) -> bool {
        if t == &null {
            return false
        }

        var *c? = canon_unqual(
            if (t->canonical != &null) => (t->canonical) else => t,
        )

        if c == &null {
            return false
        }

        match unwrap!(c)->kind {
            case TypeKind::GenericParamType {
                return self._mine(c)
            } case TypeKind::PointerType {
                var *pe? = cast<PointerType>(unwrap!(c))->pointee
                return !self._mine(pe) && self._holds(pe)
            } case TypeKind::RecordType {
                var *r = cast<RecordType>(unwrap!(c))
                if r->decl != &null && decl_is_instance(r->decl) {
                    return false
                }

                for var i: usize = 0; i < r->args.size(); ++i {
                    self._arg(r->decl, r->args[i], i)
                }

                return false
            } case TypeKind::NullableType {
                return self._holds(cast<NullableType>(unwrap!(c))->inner)
            } case TypeKind::CXXLValueRefType {
                return self._holds(cast<CXXLValueRefType>(unwrap!(c))->referee)
            } case TypeKind::CXXRValueRefType {
                return self._holds(cast<CXXRValueRefType>(unwrap!(c))->referee)
            } case TypeKind::VectorType {
                return self._holds(cast<VectorType>(unwrap!(c))->element)
            } case TypeKind::FixedArrayType {
                return self._holds(cast<FixedArrayType>(unwrap!(c))->element)
            } case TypeKind::SetType {
                return self._holds(cast<SetType>(unwrap!(c))->element)
            } case TypeKind::MapType {
                var *m = cast<MapType>(unwrap!(c))
                return self._holds(m->key) || self._holds(m->value)
            } case TypeKind::TupleType {
                return self._list(cast<TupleType>(unwrap!(c))->elements)
            } case TypeKind::FunctionPointerType {
                var *f = cast<FunctionPointerType>(unwrap!(c))
                return self._list(f->params) || self._holds(f->return_type)
            } case TypeKind::BuiltinType {
                return false
            }
            default { }
        }

        return unwrap!(c)->is_dependent()
    }
}

extend Speller {
    /// Parameter `i` of the generic `d` holds an object of its argument
    /// (VoidParamScan), or hands it to a generic whose parameter does: at
    /// `void` its argument is the unit class. False: it is only pointed to,
    /// and its argument at `void` is C++'s `void`. A pack, an extension's
    /// member (whose arguments are the extension's and then its own) and an
    /// imported template keep the unit class.
    fn void_param_holds(self, d: *Decl?, i: usize) -> bool {
        var *r? = Speller::rep(d)
        if r == &null
            || i >= (64 as usize)
            || i >= Speller::pack_start(r)
            || decl_extension_of(r) != &null
            || decl_is_imported(r) {
            return true
        }

        var key = (unsafe (unwrap!(r) as unsafe *void) as usize as u64) * (64 as u64) + (i as u64)
        var it  = self._void_holds.find(key)
        if it != self._void_holds.end() {
            if it->second == (1 as u8) {
                self._void_cycle = true
            }

            return it->second == (3 as u8)
        }

        self._void_holds[key] = 1
        var outer = self._void_cycle
        self._void_cycle = false
        self._void_depth += 1
        var scan = VoidParamScan(unwrap!(r), i as u32)
        scan.dispatch_decl(r)
        var holds = scan.object
        for var j: usize = 0; !holds && j < scan.passed.size(); ++j {
            holds = self.void_param_holds(scan.passed[j], scan.at[j] as usize)
        }

        self._void_depth -= 1
        // A "no" that leaned on an answer still being worked out is the
        // fixed point only for the outermost question; inside it, it is
        // asked again.
        if !holds && self._void_cycle && self._void_depth > 0 {
            self._void_holds.erase(key)
        } else {
            self._void_holds[key] = if (holds) => (3) else => 2
        }

        self._void_cycle = self._void_cycle || outer
        return holds
    }

    /// `<...>` of the instance `e`, its `void` arguments as its primary
    /// uses them (void_param_holds).
    fn instance_args(self, e: *InstanceEntry?) -> string {
        return self.args_str(unwrap!(e)->args, &null, &null, false, 0, true, unwrap!(e)->primary)
    }

    /// `<...>` of `args`, arguments of the generic `of`.
    fn args_of(self, const args: [*Type], of: *Decl?) -> string {
        return self.args_str(args, &null, &null, false, 0, true, of)
    }
}
