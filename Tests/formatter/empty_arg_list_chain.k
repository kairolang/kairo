// RUN: %kfmt --stdout %s | diff -u %S/expected/empty_arg_list_chain.k -
// RUN: %kfmt --check %S/expected/empty_arg_list_chain.k
//
// A written empty argument list on a `::` step stays: `m::Counter<>` names
// the empty instance of an all-pack type, `m::Counter` the pattern.

class <...T> Counter {
    static fn make() -> i32 {
        return 5
    }
}

fn f() -> i32 {
    return m::Counter<>::make() + m::Counter<>::make()
}
