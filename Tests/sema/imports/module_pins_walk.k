// Which directories are searched for pinned files.
//
//   p/link           a link to ../out, which is outside the search directory:
//                    what it holds is not found through it
//   p/again          a link to p/real: its files are found once, where they lie
//   p/co             a checkout of its own (it holds a `.git`): searched when
//                    it is a search directory itself; the error of an import
//                    that fails names a file in it

// --- lit wiring -----------------------------------------------------------
// `ln -s` needs a privilege a Windows host does not grant by default.
// UNSUPPORTED: host-windows
// RUN: rm -rf %t.d && mkdir -p %t.d/p/co %t.d/p/real %t.d/out
// RUN: printf 'module far::away\n\npub fn a() -> i32 { return 0 }\n' > %t.d/out/a.k
// RUN: printf 'module once::only\n\npub fn a() -> i32 { return 0 }\n' > %t.d/p/real/a.k
// RUN: printf 'module near::by\n\npub fn a() -> i32 { return 0 }\n' > %t.d/p/co/a.k
// RUN: printf 'gitdir: elsewhere\n' > %t.d/p/co/.git
// RUN: ln -s ../out %t.d/p/link && ln -s real %t.d/p/again && ln -s .. %t.d/p/up
//
// RUN: printf 'import far::away\n\nfn main() -> i32 { return away::a() }\n' > %t.d/p/link.k
// RUN: cd %t.d/p && { %kairo link.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=LINK
// LINK: link.k:1:1: error [R011E]: failed to resolve import path 'far::away'
// LINK-NOT: pins module
// RUN: cd %t.d/p && %kairo link.k -I ../out --type-check-only
//
// RUN: printf 'import once::only\n\nfn main() -> i32 { return only::a() }\n' > %t.d/p/once.k
// RUN: cd %t.d/p && %kairo once.k --type-check-only
//
// RUN: printf 'import near::by\n\nfn main() -> i32 { return by::a() }\n' > %t.d/p/nested.k
// RUN: cd %t.d/p && { %kairo nested.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=NEAR
// NEAR: nested.k:1:1: error [R011E]: failed to resolve import path 'near::by'
// NEAR: '{{.*}}co/a.k' pins module 'near::by', but it lies in '{{.*}}/p/co', a checkout of its own (it holds a .git), which is not searched; pass '-I {{.*}}/p/co'
// RUN: cd %t.d/p && %kairo nested.k -I co --type-check-only
//
// A library's file does not search a directory with no name, so no -I helps.
// RUN: mkdir -p %t.d/p/own && printf 'module own\n' > %t.d/p/own/module.k
// RUN: printf 'import near::by\n\npub fn f() -> i32 { return by::a() }\n' > %t.d/p/own/x.k
// RUN: cd %t.d/p && { %kairo own/x.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=LIBFILE
// LIBFILE: x.k:1:1: error [R011E]: failed to resolve import path 'near::by'
// LIBFILE: '{{.*}}co/a.k' pins module 'near::by', but {{.*}} (it holds a .git), which is not searched{{$}}
//
// A library's own checkout is left out of it likewise. An -I to it would find
// nothing, since the file is still the library's.
// RUN: mkdir -p %t.d/q/lib/copy/a
// RUN: printf 'module proj\n' > %t.d/q/lib/module.k
// RUN: printf 'gitdir: elsewhere\n' > %t.d/q/lib/copy/.git
// RUN: printf 'module proj::shapes\n\npub fn a() -> i32 { return 0 }\n' > %t.d/q/lib/copy/a/s.k
// RUN: printf 'import proj::shapes\n\nfn main() -> i32 { return shapes::a() }\n' > %t.d/q/main.k
// RUN: cd %t.d/q && { %kairo main.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=OWN
// OWN: main.k:1:14: error [R015E]: 'shapes' is not declared in module 'proj'
// OWN: '{{.*}}s.k' pins module 'proj::shapes', but it lies in '{{.*}}/lib/copy', a checkout of its own (it holds a .git), which is not searched{{$}}
//
// Nor when the path goes on past the first name the library does not have: the
// longest path that a file pins is named.
// RUN: printf 'module proj::deep::one\n\npub fn a() -> i32 { return 0 }\n' > %t.d/q/lib/copy/a/d.k
// RUN: printf 'import proj::deep::one::a\n\nfn main() -> i32 { return a() }\n' > %t.d/q/deep.k
// RUN: cd %t.d/q && { %kairo deep.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DEEP
// DEEP: deep.k:1:14: error [R015E]: 'deep' is not declared in module 'proj'
// DEEP: '{{.*}}d.k' pins module 'proj::deep::one', but it lies in '{{.*}}/lib/copy', a checkout of its own (it holds a .git), which is not searched{{$}}
//
// An item in braces names a declaration of the module and never a file.
// RUN: printf 'import proj::{shapes}\n\nfn main() -> i32 { return shapes::a() }\n' > %t.d/q/item.k
// RUN: cd %t.d/q && { %kairo item.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=ITEM
// ITEM: item.k:1:15: error [R015E]: 'shapes' is not declared in module 'proj'
// ITEM-NOT: pins module
//
// A copy of the whole library would be a second one of its name.
// RUN: cp %t.d/q/lib/module.k %t.d/q/lib/copy
// RUN: cd %t.d/q && { %kairo main.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=OWN --implicit-check-not=R018E
//
// Another library in a checkout is found by its own directory.
// RUN: mkdir -p %t.d/r/co/libs/geo
// RUN: printf 'gitdir: elsewhere\n' > %t.d/r/co/.git
// RUN: printf 'module geo\n' > %t.d/r/co/libs/geo/module.k
// RUN: printf 'module geo::shapes\n\npub fn a() -> i32 { return 0 }\n' > %t.d/r/co/libs/geo/r.k
// RUN: printf 'import geo::shapes\n\nfn main() -> i32 { return shapes::a() }\n' > %t.d/r/main.k
// RUN: cd %t.d/r && { %kairo main.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=OTHER
// OTHER: main.k:1:1: error [R011E]: failed to resolve import path 'geo::shapes'
// OTHER: '{{.*}}r.k' pins module 'geo::shapes', but it lies in '{{.*}}/r/co', a checkout of its own (it holds a .git), which is not searched; pass '-I {{.*}}/co/libs/geo'
// RUN: cd %t.d/r && %kairo main.k -I co/libs/geo --type-check-only
