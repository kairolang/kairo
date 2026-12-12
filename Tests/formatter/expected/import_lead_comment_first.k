// RUN: %kfmt --stdout %s | diff -u %S/expected/import_lead_comment_first.k -
// RUN: %kfmt --check %S/expected/import_lead_comment_first.k
// RUN: %kfmt --stdout %S/inputs/import_lead_comment_top.k | diff -u %S/expected/import_lead_comment_top.k -
// RUN: %kfmt --check %S/expected/import_lead_comment_top.k
//
// Section 5: a comment directly above an import travels with it. When the
// sort puts that import first, its comment ends up above every code token,
// part of the output's header, and the check must read it so too.
// the alpha module
import self::alpha
import std::io

fn f() -> i32 {
    return 1
}
