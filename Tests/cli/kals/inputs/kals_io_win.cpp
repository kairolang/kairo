// A program built for Windows that drives Analyzer/kals_io.h's child functions
// against a copy of itself: spawn on pipes, the command line's quoting, the
// non-blocking read, the poll bits, no handle inheritance between siblings, the
// liveness and the stop. Run under Wine (or on a Windows host); prints one line
// per check and exits 1 on the first failure.

#include "kals_io.h"

#include <fcntl.h>
#include <shellapi.h>

#include <string>
#include <vector>

static std::string utf8(const wchar_t *w) {
    int n = WideCharToMultiByte(CP_UTF8, 0, w, -1, NULL, 0, NULL, NULL);
    std::string s((size_t)n, '\0');
    WideCharToMultiByte(CP_UTF8, 0, w, -1, &s[0], n, NULL, NULL);
    s.resize((size_t)n - 1);
    return s;
}

static void fail(const char *what) {
    printf("FAIL: %s\n", what);
    fflush(stdout);
    exit(1);
}

#define CHECK(c, what)                                                                             \
    do {                                                                                           \
        if (!(c)) {                                                                                \
            fail(what);                                                                            \
        }                                                                                          \
    } while (0)

// The child: prints its words after "--echo" ('|'-joined, one line), then
// copies stdin to stdout until EOF.
static int child() {
    _setmode(0, _O_BINARY);
    _setmode(1, _O_BINARY);
    int      argc;
    wchar_t **argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    std::string line;
    for (int i = 2; i < argc; ++i) {
        line += utf8(argv[i]);
        line += i + 1 < argc ? "|" : "\n";
    }
    _write(1, line.data(), (unsigned int)line.size());
    char buf[4096];
    for (;;) {
        int n = _read(0, buf, sizeof buf);
        if (n <= 0) {
            return 0;
        }
        _write(1, buf, (unsigned int)n);
    }
}

static std::string exe_path() {
    wchar_t w[MAX_PATH * 4];
    GetModuleFileNameW(NULL, w, (DWORD)(sizeof w / sizeof w[0]));
    return utf8(w);
}

static long long spawn(const std::string &words, int *to, int *from) {
    return kals_child_spawn((const unsigned char *)words.data(), words.size(), to, from);
}

// Reads until `want` bytes arrived or two seconds passed, through the poll bit
// `bit` and the non-blocking read, as Transport.pump_ does.
static std::string take(int *fds, int n, int i, size_t want) {
    std::string got;
    for (int tries = 0; tries < 3000 && got.size() < want; ++tries) {
        int bits = kals_pollv(fds, n, 10);
        if (!(bits & (2 << i))) {
            Sleep(5); // stdin at EOF makes the poll return at once
        } else {
            unsigned char buf[4096];
            long long     r = kals_fd_read(fds[i], buf, sizeof buf);
            if (r == 0) {
                break;
            }
            if (r > 0) {
                got.append((const char *)buf, (size_t)r);
            }
        }
    }
    return got;
}

int main() {
    int argc;
    wchar_t **argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    if (argc > 1 && utf8(argv[1]) == "--echo") {
        return child();
    }
    _setmode(1, _O_BINARY);

    // Words with a space, a trailing backslash, quotes, an empty word and
    // non-ASCII text come back as they went in.
    const char *words[] = {"a b", "c:\\dir with space\\", "say \"hi\"", "", "back\\\\slash", "h\xc3\xa9llo \xe2\x9c\x93", "plain"};
    std::string cmd = exe_path() + "\n--echo";
    std::string want;
    for (size_t i = 0; i < sizeof words / sizeof words[0]; ++i) {
        cmd += "\n";
        cmd += words[i];
        want += i ? "|" : "";
        want += words[i];
    }
    want += "\n";

    int       to[3], from[3];
    long long pid[3];
    pid[0] = spawn(cmd, &to[0], &from[0]);
    CHECK(pid[0] > 0, "spawn returned no pid");
    CHECK(to[0] >= 0 && from[0] >= 0, "spawn returned no descriptors");
    CHECK(kals_child_alive(pid[0]) == 1, "a fresh child is alive");
    CHECK(kals_child_rss_mb(pid[0]) >= 0, "the child's size is known");
    printf("spawned\n");

    std::string seen = take(&from[0], 1, 0, want.size());
    if (seen != want) {
        printf("wanted [%s] saw [%s]\n", want.c_str(), seen.c_str());
    }
    CHECK(seen == want, "the command line did not round-trip");
    printf("words round-trip\n");

    CHECK(kals_fd_read(from[0], (unsigned char *)&want[0], 1) == -2, "an empty pipe reads as -2");
    printf("empty pipe reads -2\n");

    // Bytes a text-mode pipe would change: CR LF, Ctrl-Z, NUL.
    std::string payload;
    for (int i = 0; i < 5000; ++i) {
        payload += "x\r\n\x1a";
        payload.push_back('\0');
        payload += "\n";
    }
    std::string echoed;
    for (size_t off = 0; off < payload.size(); off += 1000) {
        size_t n = payload.size() - off < 1000 ? payload.size() - off : 1000;
        CHECK(kals_fd_write(to[0], (const unsigned char *)payload.data() + off, n) == (long long)n, "write");
        echoed += take(&from[0], 1, 0, n);
    }
    CHECK(echoed == payload, "binary bytes came back changed");
    printf("echo is byte exact\n");

    // A second child. Closing the first child's write end must give the first
    // an EOF: it does only if the second did not inherit that end.
    pid[1] = spawn(exe_path() + "\n--echo\nx", &to[1], &from[1]);
    CHECK(pid[1] > 0, "second spawn");
    int both[2] = {from[0], from[1]};
    std::string hello = take(both, 2, 1, 1);
    CHECK(!hello.empty(), "second child answers");
    // pollv reports the descriptor that has data, by its index, and stdin's
    // bit is not the descriptor's.
    kals_fd_write(to[1], (const unsigned char *)"z", 1);
    int bits = 0;
    for (int i = 0; i < 100 && !(bits & 4); ++i) {
        bits = kals_pollv(both, 2, 10);
    }
    CHECK((bits & 4) && !(bits & 2), "pollv bit of the second descriptor only");
    printf("pollv bits\n");
    CHECK(take(both, 2, 1, 1) == "z", "second child echoes");
    CHECK(kals_fd_write(to[1], (const unsigned char *)"z", 1) == 1, "write again");

    _close(to[0]);
    long long r = -3;
    for (int i = 0; i < 300 && r != 0; ++i) {
        (void)kals_poll2(from[0], 10);
        Sleep(5);
        unsigned char b[16];
        r = kals_fd_read(from[0], b, sizeof b);
    }
    CHECK(r == 0, "no EOF after closing the write end: a handle leaked into the sibling");
    for (int i = 0; i < 300 && kals_child_alive(pid[0]); ++i) {
        Sleep(10);
    }
    CHECK(kals_child_alive(pid[0]) == 0, "a child at EOF has exited");
    printf("eof and exit\n");
    kals_child_stop(pid[0], -1, from[0]);

    CHECK(kals_child_alive(pid[1]) == 1, "the sibling is still alive");
    kals_child_stop(pid[1], to[1], from[1]);
    CHECK(kals_child_alive(pid[1]) == 0, "a stopped child is not alive");
    CHECK(kals_child_rss_mb(pid[1]) == -1, "a stopped child has no size");
    printf("stopped\n");

    // A program that does not exist: no child, no descriptors to leak.
    CHECK(spawn("no-such-program.exe", &to[2], &from[2]) == -1, "a missing program is -1");
    printf("missing program is -1\n");
    printf("done\n");
    return 0;
}
