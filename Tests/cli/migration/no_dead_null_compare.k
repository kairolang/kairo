// The compiler's own sources hold no dead null test. A safe `*T` is never
// null, so `p == &null` on one has a fixed answer (SC403W). A slot that
// still holds the null address at run time (an AST link filled in later, a
// list a pass leaves a hole in) is tested through is_null_addr until its
// type is `*T?`; one that never does has no test.
//
// The whole-compiler type-check is the check: the sources type-check, and
// the output names no SC403W.

// --- lit wiring ---
// RUN: rm -f %t.out
// RUN: %kairo %S/../../../Compiler/Driver/Kairo.k --type-check-only -I %S/../../../Compiler -I %S/../../../Linker -fno-strict-cxx-moves -fduck-generics --ffi-include %llvm_gen_include --ffi-include %S/../../../Lib/llvm-runtimes/llvm/include --ffi-include %S/../../../Lib/llvm-runtimes/lld/include --ffi-include %S/../../../Lib/llvm-runtimes/clang/include --ffi-include %llvm_tree/tools/clang/include > %t.out 2>&1
// RUN: not grep -a "SC403W" %t.out
