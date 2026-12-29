// $KAIRO_BUILD_LTO_CACHE gives the links of a toolchain build a ThinLTO cache
// of their own: the directory it names, or, set and empty, one of that build
// alone, which finds nothing an earlier build compiled. Without it, and for a
// linker with no such words, build.py adds nothing

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: env KAIRO_BUILD_LTO_CACHE=/named python3 -B -c "import sys; sys.path.insert(0, '%S/../../..'); import build; [print(o, *build.lto_cache_args(o, '/own')) for o in ('linux', 'macos', 'windows')]" | %FileCheck %s --check-prefix=NAMED --match-full-lines
// RUN: env KAIRO_BUILD_LTO_CACHE= python3 -B -c "import sys; sys.path.insert(0, '%S/../../..'); import build; [print(o, *build.lto_cache_args(o, '/own')) for o in ('linux', 'macos', 'windows')]" | %FileCheck %s --check-prefix=EMPTY --match-full-lines
// RUN: env -u KAIRO_BUILD_LTO_CACHE python3 -B -c "import sys; sys.path.insert(0, '%S/../../..'); import build; [print(o, *build.lto_cache_args(o, '/own')) for o in ('linux', 'macos')]" | %FileCheck %s --check-prefix=UNSET --match-full-lines
// NAMED: linux --ld-flags=--thinlto-cache-dir=/named --ld-flags=--thinlto-cache-policy=cache_size_bytes=8g
// NAMED-NEXT: macos --ld-flags=-cache_path_lto --ld-flags=/named --ld-flags=--thinlto-cache-policy=cache_size_bytes=8g
// NAMED-NEXT: windows
// EMPTY: linux --ld-flags=--thinlto-cache-dir=/own --ld-flags=--thinlto-cache-policy=cache_size_bytes=8g
// EMPTY-NEXT: macos --ld-flags=-cache_path_lto --ld-flags=/own --ld-flags=--thinlto-cache-policy=cache_size_bytes=8g
// EMPTY-NEXT: windows
// UNSET: linux
// UNSET-NEXT: macos

// A debug tool's link compiles LLVM's bitcode without optimizing it again; a
// release is linked as the shipped one is
// RUN: python3 -B -c "import sys; sys.path.insert(0, '%S/../../..'); import build; [print(o, d, [w for w in build.profile_args(d, False, o) if 'lto' in w]) for o in ('linux', 'macos', 'windows') for d in (True, False)]" | %FileCheck %s --check-prefix=LEVEL --match-full-lines
// LEVEL: linux True ['--ld-flags=--lto-O0']
// LEVEL-NEXT: linux False []
// LEVEL-NEXT: macos True ['--ld-flags=--lto-O0']
// LEVEL-NEXT: macos False []
// LEVEL-NEXT: windows True []
// LEVEL-NEXT: windows False []
