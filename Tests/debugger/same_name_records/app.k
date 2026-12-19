import self::left
import self::right

// Two modules each declare a `Circle`, and one a generic `Holder` both
// use. A type's debug name is the same in every unit, since a debugger
// joins a type one unit only declares to the unit that defines it by
// name; so the two `Holder<Circle>` need two names, or a value of one is
// read through the other's layout. Each is spelled with its module path.
//
// `[usize]` and `[u64]` are one type on a target where both are 64 bits
// wide, and have one name: `[u64]`.
//
// values_lldb.k and values_gdb.k print the values.
fn stop(n: usize) -> i32 {
    return n as i32
}

fn main() -> i32 {
    var v_sizes  = left::sizes()
    var v_widths = right::sizes()
    var v_left   = left::held()
    var v_right  = right::held()
    var v_left_opt: left::Circle?   = left::Circle()
    var v_right_opt: right::Circle? = right::Circle()
    return stop(v_sizes.size() + v_widths.size())
}

// --- lit wiring ---
// REQUIRES: dwarfdump
// RUN: rm -f %t.exe
// RUN: %kairo -g -O0 %s -o %t.exe --cache-dir %t.cache
// RUN: %t.exe; test $? -eq 5
//
// RUN: %dwarfdump --regex --name='^v_' %t.exe | grep -E 'DW_TAG_variable|DW_AT_(name|type)' | %FileCheck %s --check-prefix=VAR
// VAR:      DW_TAG_variable
// VAR-NEXT: DW_AT_name{{.*}}("v_sizes")
// VAR-NEXT: DW_AT_type{{.*}} "{{\[u64\]|builtin::containers::vector::Vector<unsigned long>}}")
// VAR-NEXT: DW_TAG_variable
// VAR-NEXT: DW_AT_name{{.*}}("v_widths")
// VAR-NEXT: DW_AT_type{{.*}} "[u64]")
// VAR-NEXT: DW_TAG_variable
// VAR-NEXT: DW_AT_name{{.*}}("v_left")
// VAR-NEXT: DW_AT_type{{.*}} "left::Holder<left::Circle>")
// VAR-NEXT: DW_TAG_variable
// VAR-NEXT: DW_AT_name{{.*}}("v_right")
// VAR-NEXT: DW_AT_type{{.*}} "left::Holder<right::Circle>")
// VAR-NEXT: DW_TAG_variable
// VAR-NEXT: DW_AT_name{{.*}}("v_left_opt")
// VAR-NEXT: DW_AT_type{{.*}} "left::Circle?")
// VAR-NEXT: DW_TAG_variable
// VAR-NEXT: DW_AT_name{{.*}}("v_right_opt")
// VAR-NEXT: DW_AT_type{{.*}} "right::Circle?")
//
// The unit that only declares a type and the unit that defines it agree
// on its name, and each `Circle` has its own fields.
// RUN: %dwarfdump --name='left::Holder<left::Circle>' --name='left::Holder<right::Circle>' --name='[u64]' %t.exe | grep -E 'DW_AT_(name|declaration)' | sort | uniq | %FileCheck %s --check-prefixes=%if host-darwin %{PAIR%} %else %{PAIR,PAIR-DECL%}
// PAIR-DECL: DW_AT_declaration{{.*}}(true)
// PAIR:      DW_AT_name{{.*}}("[u64]")
// PAIR-NEXT: DW_AT_name{{.*}}("left::Holder<left::Circle>")
// PAIR-NEXT: DW_AT_name{{.*}}("left::Holder<right::Circle>")
//
// RUN: %dwarfdump --name='left::Circle' --name='right::Circle' -c %t.exe | grep -E 'DW_TAG_member|DW_AT_name' | uniq | %FileCheck %s --check-prefix=FIELDS
// FIELDS-DAG: DW_AT_name{{.*}}("left::Circle")
// FIELDS-DAG: DW_AT_name{{.*}}("r")
// FIELDS-DAG: DW_AT_name{{.*}}("right::Circle")
// FIELDS-DAG: DW_AT_name{{.*}}("w")
// FIELDS-DAG: DW_AT_name{{.*}}("h")
//
// RUN: { %dwarfdump --name='Circle' --name='Holder<Circle>' --name='[usize]' --name='Vector<unsigned long>' %t.exe | grep -c DW_AT_name || true; } | %FileCheck %s --check-prefix=GONE
// GONE: {{^0$}}
