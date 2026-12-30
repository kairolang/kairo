// kals' #line and layout headers shield themselves from the includer's
// macros the way a plain header does (emit_headers_macro_guard.k): Darwin's
// <signal.h> defines SIGINT, and the builtin SignalNumber enum spells it. A #line
// header keeps its attribution: every `#line` that names the header's own
// file still names the line it is on. A layout header's lines are pinned to
// the Kairo file, so its pushes and undefs sit in the prelude and its pops
// follow its last line.

pub enum Signal derives i32 {
    HANGUP    = 1,
    INTERRUPT = 2,
}

pub fn count(s: Signal) -> i32 {
    return s as i32
}

// --- lit wiring ---
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cd %S && %kairo emit_headers_macro_guard_bridge_modes.k --type-check-only --emit-headers %t.d/lines --emit-headers-line-directives
// RUN: %FileCheck %s --check-prefix=LINES < %t.d/lines/emit_headers_macro_guard_bridge_modes.hh
// RUN: cd %S && %kairo emit_headers_macro_guard_bridge_modes.k --type-check-only --emit-headers %t.d/lay --emit-headers-layout
// RUN: %FileCheck %s --check-prefix=PRE < %t.d/lay/emit_headers_macro_guard_bridge_modes.hh.prelude
// RUN: %FileCheck %s --check-prefix=LAY < %t.d/lay/emit_headers_macro_guard_bridge_modes.hh
// RUN: python3 %S/inputs/check_self_line_directives.py %t.d/lines/emit_headers_macro_guard_bridge_modes.hh

// LINES: #pragma push_macro("HANGUP")
// LINES: #pragma push_macro("INTERRUPT")
// LINES: #undef HANGUP
// LINES: #undef INTERRUPT
// LINES: #pragma pop_macro("HANGUP")
// LINES: #pragma pop_macro("INTERRUPT")
// LINES-NOT: kairo_macro_guard

// PRE: #pragma push_macro("HANGUP")
// PRE: #undef HANGUP
// PRE-NOT: kairo_macro_guard

// LAY-NOT: kairo_macro_guard
// LAY: #pragma pop_macro("HANGUP")
