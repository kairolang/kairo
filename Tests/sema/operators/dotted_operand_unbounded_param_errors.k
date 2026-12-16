// A `.V` beside a parameter that has no bound has no enum to resolve against,
// but the operator on the parameter is refused whatever the other operand is,
// as it is for `t == u` and `t == 5` (generics.mdx, Type parameter
// constraints): R051E, on either side, for `!=` and for the relational
// operators. A `.V` against an enum, and a `match` on the parameter, are as
// they were.

enum Dir { North, South }

fn <T> eq_left(t: T) -> bool { return .North == t }
fn <T> eq_right(t: T) -> bool { return t == .North }
fn <T> ne_left(t: T) -> bool { return .North != t }
fn <T> ne_right(t: T) -> bool { return t != .North }
fn <T> less(t: T) -> bool { return t < .North }

fn <T> in_if(t: T) -> i32 {
    if t == .South {
        return 1
    }

    return 0
}

fn <T> matched(t: T) -> i32 {
    match t {
        case .North { return 1 }
        default { return 0 }
    }
}

fn ok_concrete(d: Dir) -> bool { return .North == d }

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: dotted_operand_unbounded_param_errors.k:10:39: error [R051E]: '==' on 'T' needs a bound that declares 'op =='
// CHECK-NEXT: dotted_operand_unbounded_param_errors.k:10:5: note [R051N]: 'T' is declared with no bound
// CHECK: dotted_operand_unbounded_param_errors.k:11:40: error [R051E]: '==' on 'T' needs a bound that declares 'op =='
// CHECK-NEXT: dotted_operand_unbounded_param_errors.k:11:5: note [R051N]: 'T' is declared with no bound
// CHECK: dotted_operand_unbounded_param_errors.k:12:39: error [R051E]: '!=' on 'T' needs a bound that declares 'op !=' or 'op =='
// CHECK-NEXT: dotted_operand_unbounded_param_errors.k:12:5: note [R051N]: 'T' is declared with no bound
// CHECK: dotted_operand_unbounded_param_errors.k:13:40: error [R051E]: '!=' on 'T' needs a bound that declares 'op !=' or 'op =='
// CHECK-NEXT: dotted_operand_unbounded_param_errors.k:13:5: note [R051N]: 'T' is declared with no bound
// CHECK: dotted_operand_unbounded_param_errors.k:14:36: error [R051E]: '<' on 'T' needs a bound that declares 'op <' or 'op <=>'
// CHECK-NEXT: dotted_operand_unbounded_param_errors.k:14:5: note [R051N]: 'T' is declared with no bound
// CHECK: dotted_operand_unbounded_param_errors.k:17:8: error [R051E]: '==' on 'T' needs a bound that declares 'op =='
// CHECK: dotted_operand_unbounded_param_errors.k:26:14: error [SC257E]: a value of type 'T' can only be matched by a binding, '_' or 'default' (with a 'where' guard)
