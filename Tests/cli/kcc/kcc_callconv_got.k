// A C file kcc compiles follows the rule of a Kairo file: a call of a
// preserve_most, preserve_all or preserve_none function that another image
// may define loads its target from the GOT, at every -O level, and a hidden
// function keeps its direct call. The bitcode of an LTO compile carries it.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-x86_64-linux-gnu, sysroot-aarch64-linux-gnu, sysroot-x86_64-linux-musl
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kcc --target=x86_64-linux-gnu -fPIC -O0 -S %S/inputs/callconv_got.c -o %t.d/x0.s
// RUN: %FileCheck %s --check-prefix=X0 < %t.d/x0.s
// X0-LABEL: {{^}}each:
// X0:       most@GOTPCREL(%rip)
// X0:       callq *
// X0:       all@GOTPCREL(%rip)
// X0:       callq *
// X0:       none@GOTPCREL(%rip)
// X0:       callq *
// X0:       callq hidden_most{{$}}
// X0:       callq plain@PLT
// X0:       retq

// RUN: %kcc --target=x86_64-linux-gnu -fPIC -O2 -S %S/inputs/callconv_got.c -o %t.d/x2.s
// RUN: %FileCheck %s --check-prefix=X2 < %t.d/x2.s
// X2-LABEL: {{^}}each:
// X2:       callq *most@GOTPCREL(%rip)
// X2:       callq *all@GOTPCREL(%rip)
// X2:       callq *none@GOTPCREL(%rip)
// X2:       callq hidden_most{{$}}
// X2:       {{callq|jmp}} plain@PLT
// X2-LABEL: {{^}}through:
// X2:       callq *none@GOTPCREL(%rip)
// X2-LABEL: {{^}}spread:
// X2:       callq *variadic@GOTPCREL(%rip)
// X2-LABEL: {{^}}tail:
// X2:       eleven_words@GOTPCREL(%rip)
// X2:       jmpq *
// X2-LABEL: {{^}}forward:
// X2:       callq *none@GOTPCREL(%rip)

// kairo compiles a C input alike.
// RUN: cd %t.d && %kairo %S/inputs/callconv_got.c -S --target=x86_64-linux-gnu -O2 -o %t.d/k2.s --cache-dir %t.d/k2
// RUN: %FileCheck %s --check-prefix=NAT < %t.d/k2.s
// NAT-LABEL: {{^}}each:
// NAT:       callq *most@GOTPCREL(%rip)

// A call of a constructor's alias calls the function the alias names.
// RUN: %kcc --target=x86_64-linux-gnu -fPIC -O0 -S %S/inputs/callconv_got_ctor.cc -o %t.d/ctor.s
// RUN: %FileCheck %s --check-prefix=CTOR < %t.d/ctor.s
// CTOR-LABEL: {{^}}made:
// CTOR:       _ZN4MostC2El@GOTPCREL(%rip)
// CTOR-NOT:   @PLT
// CTOR:       retq

// A tail call of twelve words through a value has no register for its target
// either, so it is an ordinary call.
// RUN: %kcc --target=x86_64-linux-gnu -fPIE -O2 -DVALUE -S %S/inputs/callconv_got.c -o %t.d/value.s
// RUN: %FileCheck %s --check-prefix=VALUE < %t.d/value.s
// VALUE-LABEL: {{^}}value:
// VALUE:       callq *
// VALUE:       retq

// RUN: %kcc --target=aarch64-linux-gnu -fPIC -O0 -S %S/inputs/callconv_got.c -o %t.d/a0.s
// RUN: %FileCheck %s --check-prefix=A64 < %t.d/a0.s
// RUN: %kcc --target=aarch64-linux-gnu -fPIC -O2 -S %S/inputs/callconv_got.c -o %t.d/a2.s
// RUN: %FileCheck %s --check-prefix=A64 < %t.d/a2.s
// A64-LABEL: {{^}}each:
// A64:       ldr {{.*}}:got_lo12:most
// A64:       blr
// A64:       ldr {{.*}}:got_lo12:all
// A64:       blr
// A64:       ldr {{.*}}:got_lo12:none
// A64:       blr
// A64:       bl hidden_most
// A64:       {{bl|b}} plain
// A64:       ret

// In a non-PIC file too: another image may define what this one declares. The
// address of such a function is its own, not a PLT entry's, so a call through
// a value does not go through one either.
// RUN: %kcc --target=x86_64-linux-gnu -fno-pic -O0 -S %S/inputs/callconv_got.c -o %t.d/nx0.s
// RUN: %FileCheck %s --check-prefix=NX0 < %t.d/nx0.s
// NX0-LABEL: {{^}}each:
// NX0:       most@GOTPCREL(%rip)
// NX0:       callq *
// NX0:       all@GOTPCREL(%rip)
// NX0:       callq *
// NX0:       none@GOTPCREL(%rip)
// NX0:       callq *
// NX0:       callq hidden_most{{$}}
// NX0:       callq plain{{$}}
// NX0-LABEL: {{^}}address:
// NX0:       movq most@GOTPCREL(%rip)
// RUN: %kcc --target=x86_64-linux-gnu -fno-pic -O2 -S %S/inputs/callconv_got.c -o %t.d/nx2.s
// RUN: %FileCheck %s --check-prefix=NX2 < %t.d/nx2.s
// NX2-LABEL: {{^}}each:
// NX2:       callq *most@GOTPCREL(%rip)
// NX2:       callq *all@GOTPCREL(%rip)
// NX2:       callq *none@GOTPCREL(%rip)
// NX2:       callq hidden_most{{$}}
// NX2:       {{callq|jmp}} plain{{$|[[:space:]]}}
// NX2-LABEL: {{^}}address:
// NX2:       movq most@GOTPCREL(%rip)
// RUN: %kcc --target=aarch64-linux-gnu -fno-pic -O0 -S %S/inputs/callconv_got.c -o %t.d/na0.s
// RUN: %FileCheck %s --check-prefixes=A64,NA64 < %t.d/na0.s
// RUN: %kcc --target=aarch64-linux-gnu -fno-pic -O2 -S %S/inputs/callconv_got.c -o %t.d/na2.s
// RUN: %FileCheck %s --check-prefixes=A64,NA64 < %t.d/na2.s
// NA64-LABEL: {{^}}address:
// NA64:       ldr {{.*}}:got_lo12:most

// Mach-O's lazy entry is a stub. On arm64 the backend follows the mark under
// an option of its own; other -mllvm words stand beside it, and a word that
// names it is the user's to give.
// RUN: %if sysroot-arm64-macosx %{ %kcc --target=arm64-apple-macosx11.0 -O0 -S %S/inputs/callconv_got.c -o %t.d/m0.s && %FileCheck %s --check-prefix=MAC < %t.d/m0.s %}
// RUN: %if sysroot-arm64-macosx %{ %kcc --target=arm64-apple-macosx11.0 -O2 -mllvm -enable-misched=0 -S %S/inputs/callconv_got.c -o %t.d/m2.s && %FileCheck %s --check-prefix=MAC < %t.d/m2.s %}
// RUN: %if sysroot-arm64-macosx %{ %kcc --target=arm64-apple-macosx11.0 -O2 -mllvm -aarch64-macho-enable-nonlazybind=false -S %S/inputs/callconv_got.c -o %t.d/moff.s && %FileCheck %s --check-prefix=MOFF < %t.d/moff.s %}
// RUN: %if sysroot-x86_64-macosx %{ %kcc --target=x86_64-apple-macosx10.15 -O2 -S %S/inputs/callconv_got.c -o %t.d/mx.s && %FileCheck %s --check-prefix=MACX < %t.d/mx.s %}
// MAC-LABEL: {{^}}_each:
// MAC:       ldr {{.*}}_most@GOTPAGEOFF
// MAC:       blr
// MAC:       ldr {{.*}}_all@GOTPAGEOFF
// MAC:       blr
// MAC:       ldr {{.*}}_none@GOTPAGEOFF
// MAC:       blr
// MAC:       bl _hidden_most
// MAC:       {{bl|b}} _plain
// MOFF-LABEL: {{^}}_each:
// MOFF:       bl _most
// MACX-LABEL: {{^}}_each:
// MACX:       callq *_most@GOTPCREL(%rip)
// MACX:       callq *_all@GOTPCREL(%rip)
// MACX:       callq *_none@GOTPCREL(%rip)
// MACX:       callq _hidden_most

// A kernel has no loader and may have no GOT, and musl's loader binds nothing
// lazily: their files keep the direct call.
// RUN: %kcc --target=x86_64-linux-gnu -fno-pic -mcmodel=kernel -O2 -S %S/inputs/callconv_got.c -o %t.d/kern.s
// RUN: %FileCheck %s --check-prefix=DIRECT < %t.d/kern.s
// RUN: %kcc --target=x86_64-linux-musl -O2 -S %S/inputs/callconv_got.c -o %t.d/musl.s
// RUN: %FileCheck %s --check-prefix=DIRECT < %t.d/musl.s
// DIRECT-LABEL: {{^}}each:
// DIRECT:       callq most{{$|@PLT}}

// A `musttail` call of twelve words on x86-64 cannot load its target: it
// still compiles, and keeps its PLT entry.
// RUN: %kcc --target=x86_64-linux-gnu -fPIC -O2 -DMUST -S %S/inputs/callconv_got.c -o %t.d/must.s
// RUN: %FileCheck %s --check-prefix=MUST < %t.d/must.s
// MUST-LABEL: {{^}}must:
// MUST:       jmp none@PLT

// RUN: %kcc --target=x86_64-linux-gnu -fPIC -O2 -flto -S -emit-llvm %S/inputs/callconv_got.c -o %t.d/full.ll
// RUN: %FileCheck %s --check-prefix=IR < %t.d/full.ll
// RUN: %kcc --target=x86_64-linux-gnu -fPIC -O2 -flto=thin -S -emit-llvm %S/inputs/callconv_got.c -o %t.d/thin.ll
// RUN: %FileCheck %s --check-prefix=IR < %t.d/thin.ll
// IR-DAG: declare preserve_mostcc {{.*}}@most({{.*}} #[[MOST:[0-9]+]]
// IR-DAG: declare preserve_allcc {{.*}}@all({{.*}} #[[MOST]]
// IR-DAG: declare preserve_nonecc {{.*}}@none({{.*}} #[[MOST]]
// IR-DAG: declare i64 @plain({{.*}} #[[PLAIN:[0-9]+]]
// IR-DAG: attributes #[[MOST]] = { nonlazybind
// IR-DAG: attributes #[[PLAIN]] = { null_pointer_is_valid

// 32-bit x86-64 (x32) has no such call: the backend cannot select one.
// RUN: %kcc --target=x86_64-linux-gnux32 --sysroot=%t.d -fPIC -O2 -S %S/inputs/callconv_got.c -o %t.d/x32.s
// RUN: %FileCheck %s --check-prefix=X32 < %t.d/x32.s
// X32: callq most@PLT
