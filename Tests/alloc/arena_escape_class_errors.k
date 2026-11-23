// A value that owns memory leaving the arena of a `@set_scoped_allocator`
// object is SC368E, with a note at the class's attribute. In a method:
// returning a copy of a field or the field itself, storing into another
// object. From outside the class's methods (a free function, another
// object's method, an outer arena object's method reaching an inner
// object's field, a derived class): a call of a method that is not const
// on an owning field, an assignment to it or to an owning element of it,
// and a move out of it.
import builtin::base::alloc::*
import inputs::counting_arenas::*

@set_scoped_allocator(Arenas)
class Log {
    pub var text:  string
    pub var items: [i32]
    pub var names: [string]
    pub var inner: Note

    fn snapshot(const self) -> string {
        return self.text.copy()
    }

    fn take_text(self) -> string {
        return self.text
    }

    fn into(self, other: *Log) {
        var s = "into another object ...............................".to_owned()
        other->text = s
    }

    fn other_grows(self, other: *Log) {
        other->items.push(1)
    }

    fn inner_grows(self) {
        self.inner.text.push_str("the inner object's arena is not open ..........")
    }
}

@set_scoped_allocator(Arenas)
class Note {
    pub var text: string
}

class Derived derives Log {
    fn grow(self) {
        self.items.push(2)
    }
}

fn outside(l: *Log) {
    l->items.push(3)
    l->text += "more"
    l->text = "replaced"
    l->names[0] = "an owning element"
}

fn move_out() -> usize {
    var l = Log()
    var v = l.items
    var t = l.text
    return v.size() + t.size()
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: arena_escape_class_errors.k:20:16: error [SC368E]: 'string' owns memory, and this value of it is returned from the method; a method of 'Log' allocates it in the object's arena, which nothing outside the object can grow or free
// CHECK: arena_escape_class_errors.k:12:1: note [SC368N]: each 'Log' allocates in an arena of its own from here
// CHECK: arena_escape_class_errors.k:24:16: error [SC368E]: 'string' owns memory, and this value of it is returned from the method; a method of 'Log' allocates it in the object's arena, which nothing outside the object can grow or free
// CHECK: arena_escape_class_errors.k:12:1: note [SC368N]: each 'Log' allocates in an arena of its own from here
// CHECK: arena_escape_class_errors.k:29:9: error [SC368E]: the field 'text' of 'Log' holds memory from the object's arena, which is open only in the methods of 'Log': here it is assigned to
// CHECK: arena_escape_class_errors.k:12:1: note [SC368N]: each 'Log' allocates in an arena of its own from here
// CHECK: arena_escape_class_errors.k:33:9: error [SC368E]: the field 'items' of 'Log' holds memory from the object's arena, which is open only in the methods of 'Log': here it is changed by 'push', which is not 'const'
// CHECK: arena_escape_class_errors.k:12:1: note [SC368N]: each 'Log' allocates in an arena of its own from here
// CHECK: arena_escape_class_errors.k:37:9: error [SC368E]: the field 'text' of 'Note' holds memory from the object's arena, which is open only in the methods of 'Note': here it is changed by 'push_str', which is not 'const'
// CHECK: arena_escape_class_errors.k:41:1: note [SC368N]: each 'Note' allocates in an arena of its own from here
// CHECK: arena_escape_class_errors.k:48:9: error [SC368E]: the field 'items' of 'Log' holds memory from the object's arena, which is open only in the methods of 'Log': here it is changed by 'push', which is not 'const'
// CHECK: arena_escape_class_errors.k:12:1: note [SC368N]: each 'Log' allocates in an arena of its own from here
// CHECK: arena_escape_class_errors.k:53:5: error [SC368E]: the field 'items' of 'Log' holds memory from the object's arena, which is open only in the methods of 'Log': here it is changed by 'push', which is not 'const'
// CHECK: arena_escape_class_errors.k:12:1: note [SC368N]: each 'Log' allocates in an arena of its own from here
// CHECK: arena_escape_class_errors.k:54:5: error [SC368E]: the field 'text' of 'Log' holds memory from the object's arena, which is open only in the methods of 'Log': here it is assigned to
// CHECK: arena_escape_class_errors.k:12:1: note [SC368N]: each 'Log' allocates in an arena of its own from here
// CHECK: arena_escape_class_errors.k:55:5: error [SC368E]: the field 'text' of 'Log' holds memory from the object's arena, which is open only in the methods of 'Log': here it is assigned to
// CHECK: arena_escape_class_errors.k:12:1: note [SC368N]: each 'Log' allocates in an arena of its own from here
// CHECK: arena_escape_class_errors.k:56:5: error [SC368E]: the field 'names' of 'Log' holds memory from the object's arena, which is open only in the methods of 'Log': here a part of it that owns memory is assigned to
// CHECK: arena_escape_class_errors.k:12:1: note [SC368N]: each 'Log' allocates in an arena of its own from here
// CHECK: arena_escape_class_errors.k:61:13: error [SC368E]: the field 'items' of 'Log' holds memory from the object's arena, which is open only in the methods of 'Log': here it is moved out
// CHECK: fix-it:"{{.*}}arena_escape_class_errors.k":{61:20-61:20}:".copy()"
// CHECK: arena_escape_class_errors.k:12:1: note [SC368N]: each 'Log' allocates in an arena of its own from here
// CHECK: arena_escape_class_errors.k:62:13: error [SC368E]: the field 'text' of 'Log' holds memory from the object's arena, which is open only in the methods of 'Log': here it is moved out
// CHECK: fix-it:"{{.*}}arena_escape_class_errors.k":{62:19-62:19}:".copy()"
// CHECK: arena_escape_class_errors.k:12:1: note [SC368N]: each 'Log' allocates in an arena of its own from here
