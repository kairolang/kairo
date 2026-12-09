// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl --mcpu baseline 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// The string of `@target`: feature names of the compile's
// architecture, comma separated, and at most one `arch=<level>`.
// Nothing that removes, replaces or tunes is taken. Errors are SC144E
// for the string and for the levels.

@target("avx2")
fn one() { }

@target("avx2,fma,bmi2")
fn several() { }

@target("arch=x86-64-v3")
fn level_alone() { }

@target("arch=x86-64-v2,avx2")
fn level_and_names() { }

// CHECK: grammar.k:[[@LINE+1]]:9: error [SC144E]: '@target' has an empty feature name
@target("")
fn empty() { }

// CHECK: grammar.k:[[@LINE+1]]:9: error [SC144E]: '@target' has an empty feature name
@target("avx2,")
fn empty_element() { }

// CHECK: grammar.k:[[@LINE+1]]:9: error [SC144E]: unknown target feature ' fma' for x86-64
@target("avx2, fma")
fn spaces() { }

// CHECK: grammar.k:[[@LINE+1]]:9: error [SC144E]: unknown target feature '+avx2' for x86-64
@target("+avx2")
fn plus() { }

// CHECK: grammar.k:[[@LINE+1]]:9: error [SC144E]: '@target' only adds features: 'no-avx' is not accepted
@target("no-avx")
fn removes() { }

// CHECK: grammar.k:[[@LINE+1]]:9: error [SC144E]: '@target' does not take 'cpu=' or 'tune='
@target("cpu=haswell")
fn cpu() { }

// CHECK: grammar.k:[[@LINE+1]]:9: error [SC144E]: '@target' does not take 'cpu=' or 'tune='
@target("tune=haswell")
fn tune() { }

// CHECK: grammar.k:[[@LINE+1]]:1: error [SC144E]: '@target' takes one string of feature names
@target(3)
fn not_a_string() { }

// CHECK: grammar.k:[[@LINE+2]]:1: error [SC144E]: '@target' takes one string of feature names
@target("avx2")
@target("fma")
fn two_attributes() { }

// CHECK: grammar.k:[[@LINE+1]]:9: error [SC144E]: target feature 'avx2' is named twice
@target("avx2,avx2")
fn repeated() { }

// CHECK: grammar.k:[[@LINE+1]]:9: error [SC144E]: '@target' names 'arch=' twice
@target("arch=x86-64-v2,arch=x86-64-v3")
fn two_levels() { }

// CHECK: grammar.k:[[@LINE+1]]:9: error [SC144E]: unknown target feature 'sve' for x86-64
@target("sve")
fn other_arch() { }

// CHECK: grammar.k:[[@LINE+2]]:9: error [SC144E]: unknown arch level 'x86-64-v5' for x86-64
// CHECK: grammar.k:[[@LINE+1]]:9: note [I900N]: the levels are x86-64, x86-64-v2, x86-64-v3 and x86-64-v4
@target("arch=x86-64-v5")
fn level_v5() { }

// A CPU name is no level.
// CHECK: grammar.k:[[@LINE+2]]:9: error [SC144E]: unknown arch level 'haswell' for x86-64
// CHECK: grammar.k:[[@LINE+1]]:9: note [I900N]: the levels are
@target("arch=haswell")
fn level_cpu() { }

// CHECK: grammar.k:[[@LINE+2]]:9: error [SC144E]: unknown arch level 'native' for x86-64
// CHECK: grammar.k:[[@LINE+1]]:9: note [I900N]: the levels are
@target("arch=native")
fn level_native() { }

// CHECK: grammar.k:[[@LINE+2]]:9: error [SC144E]: unknown arch level 'armv8.2-a' for x86-64
// CHECK: grammar.k:[[@LINE+1]]:9: note [I900N]: the levels are
@target("arch=armv8.2-a")
fn level_other_arch() { }

// Guarded by the architecture, the function compiles everywhere.
eval if defined!(__x86_64__) {
    @target("avx2")
    fn guarded() { }
}

fn main() -> i32 { return 0 }
