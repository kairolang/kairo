// --print-ir-include=GLOB prints only the units whose path matches some
// include glob, with the text plain --print-ir prints for them, from a
// full build that still links. A unit's path is relative to the working
// directory (builtin/... and std/... for the library); a glob that starts
// with a slash is matched against the absolute path. A star stays within
// one directory, a double star crosses them and with its slash also
// matches no directory, a question mark is one character.
// The fixture: main.k imports mid.k, which imports leaf.k.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf 'pub fn l() -> i32 { return 1 }\n' > %t.d/leaf.k
// RUN: printf 'import self::leaf\n\npub fn m() -> i32 { return leaf::l() + 1 }\n' > %t.d/mid.k
// RUN: printf 'import self::mid\n\nfn main() -> i32 { return mid::m() }\n' > %t.d/main.k
// RUN: cd %t.d && %kairo main.k --print-ir -o %t.d/full > %t.d/all.txt
// RUN: cd %t.d && %kairo main.k --print-ir-include='**/mid.k' -o %t.d/inc > %t.d/inc.txt
// RUN: %FileCheck %s --check-prefix=MID --input-file=%t.d/inc.txt
// RUN: test -e %t.d/inc
// RUN: sed -n '/^\/\/ =* CODEGEN [^:]*: .*\/mid\.k =*$/,/^\/\/ =*$/p' %t.d/all.txt > %t.d/all.mid
// RUN: sed -n '/^\/\/ =* CODEGEN [^:]*: .*\/mid\.k =*$/,/^\/\/ =*$/p' %t.d/inc.txt > %t.d/inc.mid
// RUN: cmp %t.d/all.mid %t.d/inc.mid
// MID: CODEGEN {{.*}}: {{.*}}/mid.k =
// MID-NOT: CODEGEN
// one star: the three files in the working directory, no library unit
// RUN: cd %t.d && %kairo main.k --print-ir-include='*.k' -o %t.d/star > %t.d/star.txt
// RUN: grep -c "CODEGEN" %t.d/star.txt | %FileCheck %s --check-prefix=THREE
// THREE: {{^}}3{{$}}
// absolute, with question marks
// RUN: %kairo %t.d/main.k '--print-ir-include=%t.d/l??f.k' -o %t.d/abs > %t.d/abs.txt
// RUN: %FileCheck %s --check-prefix=LEAF --input-file=%t.d/abs.txt
// LEAF: CODEGEN {{.*}}: {{.*}}/leaf.k =
// LEAF-NOT: CODEGEN
