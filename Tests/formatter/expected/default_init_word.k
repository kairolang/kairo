// RUN: %kfmt --stdout %s | diff -u %S/expected/default_init_word.k -
// RUN: %kfmt --check %S/expected/default_init_word.k
//
// `default` is an initializer cell like any other (11.2): it lines up with
// its neighbors in a run of declarations, in a body, a class and at file
// scope, and a comment after it stays

var    g_one:  i32    = default
var    g_text: string = "a"
static g_flag: i32    = default

class Doc {
    pub var kind: i32    = 0
    pub var text: string = default
    pub var rows: [i32]
    const   id:   u8     = default
    fn Doc(self) = default
}

fn f() {
    var    n:     u32    = 0
    const  total: u64    = default
    var    name:  string = default // a name
    static runs:  i32

    var alone: i32 = default
    for var i: i32 = default; i < 3; ++i { }
    var q: *i32? = /* why */ default
}
