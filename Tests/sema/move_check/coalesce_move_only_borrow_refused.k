// `??` borrows its operands only when its result is read in place. Every
// other use takes the value out, and a payload that cannot be copied then
// moves only out of a local or by-value parameter read for the last time:
// binding the result, passing it by value, calling a method that writes it,
// a `??` whose result is nullable, and a capture inside the closure body are
// each SC182E. Through a `?.` chain that ends in a field it is the same: a
// read in place borrows, a binding, a by-value argument or a writing method
// takes the value, and so does the chain alone passed to a `const` argument.

class Box {
    pub var s: string? = "x"
    pub var t: string  = "t"
    pub var u: string? = null
    fn Box(self) { }
}

class P {
    pub var name: string = "n"
    pub var nick: string? = null
    fn P(self) { }
}

fn take(s: string) -> usize { return s.size() }

fn bound(b: Box) -> usize {
    var x = b.s ?? b.t
    return x.size()
}

fn by_value(b: Box) -> usize {
    return take(b.s ?? "")
}

fn written(b: Box) {
    (b.s ?? b.t).reserve(8)
}

fn nullable_result(b: Box) -> usize {
    return ((b.s ?? b.u) ?? "").size()
}

fn captured(r: string?) -> usize {
    var f = fn ()|r| -> usize {
        var t = r ?? ""
        return t.size()
    }

    return f()
}

fn through_safe_access(p: P?) -> usize {
    return (p?.name ?? "").size()
}

fn safe_bound(p: P?) -> usize {
    var x = p?.name ?? ""
    return x.size()
}

fn safe_by_value(p: P?) -> usize {
    return take(p?.nick ?? "")
}

fn safe_written(p: P?) {
    (p?.name ?? "").reserve(8)
}

fn peek(const s: string?) -> bool { return s? }

fn safe_alone(p: P?) -> bool {
    return peek(p?.name)
}

fn mk() -> P? { return P() }

// A `?.` chain whose base is no name (a call, a subscript) takes the value
// even when it is read in place.
fn not_a_name(v: [P?]) -> usize {
    return (mk()?.name ?? "").size() + (v[0]?.name ?? "").size()
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK:      coalesce_move_only_borrow_refused.k:26:13: error [SC182E]: cannot copy a value of type 'string': '??' takes the value out of 'b.s' when it is not null, and that value cannot be copied
// CHECK:      coalesce_move_only_borrow_refused.k:26:20: error [SC182E]: cannot copy a value of type 'string': '??' yields its right operand 'b.t' when the left one is null, and that value cannot be copied
// CHECK:      coalesce_move_only_borrow_refused.k:31:17: error [SC182E]: {{.*}}'??' takes the value out of 'b.s'
// CHECK:      coalesce_move_only_borrow_refused.k:35:6: error [SC182E]: {{.*}}'??' takes the value out of 'b.s'
// CHECK:      coalesce_move_only_borrow_refused.k:35:13: error [SC182E]: {{.*}}'??' yields its right operand 'b.t'
// CHECK:      coalesce_move_only_borrow_refused.k:39:14: error [SC182E]: {{.*}}'??' takes the value out of 'b.s'
// CHECK:      coalesce_move_only_borrow_refused.k:39:21: error [SC182E]: {{.*}}'??' yields its right operand 'b.u'
// CHECK:      coalesce_move_only_borrow_refused.k:44:17: error [SC182E]: {{.*}}'??' takes the value out of 'r'
// CHECK-NEXT: coalesce_move_only_borrow_refused.k:44:17: note [I900N]: 'r' is not a local variable or by-value parameter read for the last time here
// CHECK:      coalesce_move_only_borrow_refused.k:56:13: error [SC182E]: cannot copy a value of type 'string': 'p?.name' copies the field out when the value is not null, and that value cannot be copied
// CHECK:      coalesce_move_only_borrow_refused.k:61:17: error [SC182E]: {{.*}}'p?.nick' copies the field out
// CHECK:      coalesce_move_only_borrow_refused.k:65:6: error [SC182E]: {{.*}}'p?.name' copies the field out
// CHECK:      coalesce_move_only_borrow_refused.k:71:17: error [SC182E]: {{.*}}'p?.name' copies the field out
// CHECK:      coalesce_move_only_borrow_refused.k:79:13: error [SC182E]: {{.*}}'mk()?.name' copies the field out
// CHECK:      coalesce_move_only_borrow_refused.k:79:41: error [SC182E]: {{.*}}'v[0]?.name' copies the field out
