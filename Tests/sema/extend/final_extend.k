// A `final extend` closes its target: every other extend of that target in
// a file that sees the final block is SC393E at that block, with a note at
// the final one. One file: before and after the final block, plain and
// impl, primitives, and the generic cases. Blocks no final block closes
// compile without a word.
interface Show { fn show(const self) -> i32 }

struct Point { pub var x: i32 = 1 }
extend Point { pub fn before(const self) -> i32 { return 0 } }
final extend Point { pub fn len(const self) -> i32 { return self.x } }
extend Point { pub fn after(const self) -> i32 { return 2 } }
extend Point impl Show { pub fn show(const self) -> i32 { return 3 } }

final extend u16 { pub fn wide(const self) -> u32 { return self } }
extend u16 { pub fn narrow(const self) -> u8 { return 0 } }

class <T> Box { pub var v: T }
final extend Box<i32> { pub fn one(const self) -> i32 { return 1 } }
extend Box<i32> { pub fn two(const self) -> i32 { return 2 } }
extend Box<i64> { pub fn three(const self) -> i32 { return 3 } }
extend <T> Box<T> { pub fn four(const self) -> i32 { return 4 } }

class <T> Bag { pub var v: T }
final extend <T> Bag<T> { pub fn one(const self) -> i32 { return 1 } }
extend Bag<i32> { pub fn two(const self) -> i32 { return 2 } }
extend <U> Bag<U> { pub fn three(const self) -> i32 { return 3 } }

class <T> Cell { pub var v: T }
final extend <T> Cell<*T> { pub fn one(const self) -> i32 { return 1 } }
extend Cell<*i32> { pub fn two(const self) -> i32 { return 2 } }
extend Cell<i32> { pub fn three(const self) -> i32 { return 3 } }
extend <U> Cell<U> { pub fn four(const self) -> i32 { return 4 } }

struct Free { pub var x: i32 = 0 }
extend Free { pub fn a(const self) -> i32 { return 1 } }
extend Free impl Show { pub fn show(const self) -> i32 { return 2 } }

struct Twin { pub var x: i32 = 0 }
final extend Twin { pub fn a(const self) -> i32 { return 1 } }
final extend Twin { pub fn b(const self) -> i32 { return 2 } }

struct Inner { pub var x: i32 = 0 }
module m { final extend Inner { pub fn a(const self) -> i32 { return 1 } } }
extend Inner { pub fn b(const self) -> i32 { return 2 } }

final extend Point? { pub fn n1(const self) -> i32 { return 1 } }
extend Point? { pub fn n2(const self) -> i32 { return 2 } }

final extend <T> [T] { pub fn a1(const self) -> i32 { return 1 } }
extend [i32] { pub fn a2(const self) -> i32 { return 2 } }
extend [i32]? { pub fn a3(const self) -> i32 { return 3 } }

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: final_extend.k:9:1: error [SC393E]: 'Point' cannot be extended here: a 'final extend' closes it
// CHECK-DAG: final_extend.k:11:1: error [SC393E]: 'Point' cannot be extended here: a 'final extend' closes it
// CHECK-DAG: final_extend.k:12:1: error [SC393E]: 'Point' cannot be extended here: a 'final extend' closes it
// CHECK-DAG: final_extend.k:10:1: note [SC393N]: this 'final extend' closes 'Point'
// CHECK-DAG: final_extend.k:15:1: error [SC393E]: 'u16' cannot be extended here: a 'final extend' closes it
// CHECK-DAG: final_extend.k:14:1: note [SC393N]: this 'final extend' closes 'u16'
// CHECK-DAG: final_extend.k:19:1: error [SC393E]: 'Box<i32>' cannot be extended here: a 'final extend' closes it
// CHECK-DAG: final_extend.k:18:1: note [SC393N]: this 'final extend' closes 'Box<i32>'
// CHECK-DAG: final_extend.k:25:1: error [SC393E]: 'Bag<i32>' cannot be extended here: a 'final extend' closes it
// CHECK-DAG: final_extend.k:26:1: error [SC393E]: 'Bag<{{[A-Z]}}>' cannot be extended here: a 'final extend' closes it
// CHECK-DAG: final_extend.k:30:1: error [SC393E]: 'Cell<{{.*}}i32>' cannot be extended here: a 'final extend' closes it
// CHECK-DAG: final_extend.k:24:1: note [SC393N]: this 'final extend' closes 'Bag<i32>'
// CHECK-DAG: final_extend.k:29:1: note [SC393N]: this 'final extend' closes 'Cell<{{.*}}i32>'
// Two final blocks that see each other: each is an error, noted at the other.
// CHECK-DAG: final_extend.k:39:1: error [SC393E]: 'Twin' cannot be extended here: a 'final extend' closes it
// CHECK-DAG: final_extend.k:40:1: note [SC393N]: this 'final extend' closes 'Twin'
// CHECK-DAG: final_extend.k:40:1: error [SC393E]: 'Twin' cannot be extended here: a 'final extend' closes it
// CHECK-DAG: final_extend.k:39:1: note [SC393N]: this 'final extend' closes 'Twin'
// A final block inside a module of the same file closes a file-scope extend.
// CHECK-DAG: final_extend.k:44:1: error [SC393E]: 'Inner' cannot be extended here: a 'final extend' closes it
// CHECK-DAG: final_extend.k:43:12: note [SC393N]: this 'final extend' closes 'Inner'
// A nullable of a record, and the array pattern; `[i32]?` is another type.
// CHECK-DAG: final_extend.k:47:1: error [SC393E]: 'Point?' cannot be extended here: a 'final extend' closes it
// CHECK-DAG: final_extend.k:46:1: note [SC393N]: this 'final extend' closes 'Point?'
// CHECK-DAG: final_extend.k:50:1: error [SC393E]: '{{.*}}i32{{.*}}' cannot be extended here: a 'final extend' closes it
// CHECK-DAG: final_extend.k:49:1: note [SC393N]: this 'final extend' closes '{{.*}}i32{{.*}}'
