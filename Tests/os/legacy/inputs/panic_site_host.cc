// Prints the file, line and column that ::builtin::site gives for a panic of
// panic_site_lib.k (no RUN line; panic_site_run.k).
#include "panic_site_lib.hh"

extern "C" void os_rt_say(const unsigned char *msg, __SIZE_TYPE__ len);

static void say(const char *s) {
    os_rt_say(reinterpret_cast<const unsigned char *>(s), __builtin_strlen(s));
}

static void say(unsigned n) {
    char  b[12];
    char *p = b + sizeof(b) - 1;
    *p      = 0;
    do { *--p = static_cast<char>('0' + n % 10); } while (n /= 10);
    say(p);
}

extern "C" void panic_site_report() {
    auto right = panic_site_lib::half(4);
    say(::builtin::site(right).file ? "a result has a site\n" : "a result has no site\n");
    auto raised = panic_site_lib::half(5);
    auto at     = ::builtin::site(raised);
    say("raised at ");
    say(at.file ? at.file : "nowhere");
    say(":");
    say(at.line);
    say(":");
    say(at.col);
    say(", done\n");
}
