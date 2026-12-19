/* --- The Kairo Project ---------------------------- Analyzer/kals_io.h --- *
 *
 *   What kals needs from the OS that is not in Lib/std yet and differs per
 *   platform: "is there input within N ms", a raw read, and a
 *   child on pipes (the persistent syntax worker) whose answers wake the
 *   same wait. One header so the C preprocessor picks the platform (an ffi
 *   import cannot be chosen per target from Kairo).
 *
 *   WHY A TIMED WAIT AND NOT A READER THREAD: the server is one loop that
 *   interleaves requests with worker processes finishing. Waiting on stdin
 *   with a timeout is the whole of what that needs; a thread would add a
 *   queue, a lock and a shutdown order for the same effect.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#pragma once

#include <stdio.h>

#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#include <stdlib.h>
#include <string.h>
#include <windows.h>
#include <psapi.h> /* after windows.h: it uses its types */
#else
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>
#endif

#ifdef _WIN32
/* A pipe handle is not waitable, so a wait on one is PeekNamedPipe in 10 ms
 * steps (below a keystroke's latency). A broken pipe counts as readable: the
 * read then sees EOF. */
static inline int kals_win_ready(HANDLE h) {
    DWORD avail = 0;
    if (GetFileType(h) == FILE_TYPE_PIPE) {
        return !PeekNamedPipe(h, NULL, 0, NULL, &avail, NULL) || avail > 0;
    }
    return WaitForSingleObject(h, 0) == WAIT_OBJECT_0;
}

/* The bits kals_pollv reports: 1 for stdin, (2 << i) for descriptor fds[i]. */
static inline int kals_win_poll(const int *fds, int n, int ms) {
    if (n > 30) {
        n = 30;
    }
    for (int waited = 0;; waited += 10) {
        int bits = kals_win_ready(GetStdHandle(STD_INPUT_HANDLE)) ? 1 : 0;
        for (int i = 0; i < n; ++i) {
            HANDLE h = fds[i] >= 0 ? (HANDLE)_get_osfhandle(fds[i]) : INVALID_HANDLE_VALUE;
            if (h == INVALID_HANDLE_VALUE || kals_win_ready(h)) {
                bits |= 2 << i;
            }
        }
        if (bits != 0 || waited >= ms) {
            return bits;
        }
        Sleep(10);
    }
}
#endif

/* 1: stdin has bytes (or is at EOF, which a read then reports); 0: nothing
 * within `ms`; -1: error. */
static inline int kals_stdin_wait(int ms) {
#ifdef _WIN32
    return kals_win_poll(NULL, 0, ms);
#else
    struct pollfd p;
    p.fd = 0;
    p.events = POLLIN;
    p.revents = 0;
    int r = poll(&p, 1, ms);
    if (r < 0) {
        return -1;
    }
    return r > 0 ? 1 : 0;
#endif
}

/* Bytes read (0 at EOF, negative on error). Never blocks past the first byte
 * available: it returns what the pipe holds, up to `cap`. */
static inline long long kals_stdin_read(unsigned char *buf, unsigned long long cap) {
#ifdef _WIN32
    return (long long)_read(0, buf, (unsigned int)cap);
#else
    return (long long)read(0, buf, (size_t)cap);
#endif
}

static inline long long kals_stdout_write(const unsigned char *buf, unsigned long long n) {
#ifdef _WIN32
    return (long long)_write(1, buf, (unsigned int)n);
#else
    return (long long)write(1, buf, (size_t)n);
#endif
}

static inline void kals_sleep_ms(int ms) {
#ifdef _WIN32
    Sleep((DWORD)ms);
#else
    (void)poll(NULL, 0, ms);
#endif
}

/* --- a child on pipes: the persistent syntax worker (section 11, 2a) -------
 *
 * llvm::sys::ExecuteNoWait redirects to files only; the syntax worker is fed
 * buffers on its stdin and answers on its stdout, so it needs pipes, and the
 * server's loop needs the answer pipe in the same wait as stdin, so an
 * answer wakes it the moment it is written rather than on the next idle
 * tick. */

#ifdef _WIN32
/* The process handles of the children kals_child_spawn started, by pid: a
 * held handle keeps the pid from being reused while the server still asks
 * about it. */
#define KALS_WIN_MAX_CHILDREN 64
static struct {
    DWORD  pid;
    HANDLE h;
} kals_win_procs[KALS_WIN_MAX_CHILDREN];

static inline int kals_win_find(long long pid) {
    for (int i = 0; i < KALS_WIN_MAX_CHILDREN; ++i) {
        if (kals_win_procs[i].h != NULL && (long long)kals_win_procs[i].pid == pid) {
            return i;
        }
    }
    return -1;
}
#endif

/* Starts the program \p argv names ('\n'-separated words in \p argv, \p n
 * bytes; the first is the executable path) with its stdin and stdout on
 * pipes and its stderr inherited. *to_child is where requests are written,
 * *from_child (non-blocking) where answers are read. The pid, or -1 when no
 * child was started (the caller falls back to a process per pass). */
static inline long long kals_child_spawn(const unsigned char *argv, unsigned long long n, int *to_child,
                                         int *from_child) {
#ifdef _WIN32
    /* The server loop is one thread, so the table needs no lock. */
    int slot = 0;
    while (slot < KALS_WIN_MAX_CHILDREN && kals_win_procs[slot].h != NULL) {
        ++slot;
    }
    if (slot == KALS_WIN_MAX_CHILDREN) {
        return -1;
    }

    /* The command line, quoted so that CommandLineToArgvW (the child's
     * runtime) splits it back into the same words: a word with a space, a tab
     * or a quote is wrapped, backslashes before a quote are doubled, and so
     * are those before the closing quote. */
    char *cmd = (char *)malloc(n * 2 + 8 * (n + 1) + 1);
    if (cmd == NULL) {
        return -1;
    }
    size_t len = 0;
    for (unsigned long long start = 0; start <= n;) {
        unsigned long long end = start;
        while (end < n && argv[end] != '\n') {
            ++end;
        }
        int plain = end > start;
        for (unsigned long long i = start; i < end; ++i) {
            if (argv[i] == ' ' || argv[i] == '\t' || argv[i] == '"') {
                plain = 0;
            }
        }
        if (len > 0) {
            cmd[len++] = ' ';
        }
        if (!plain) {
            cmd[len++] = '"';
        }
        for (unsigned long long i = start; i < end; ++i) {
            unsigned long long bs = 0;
            while (i < end && argv[i] == '\\') {
                ++bs;
                ++i;
            }
            if (i == end) {
                bs *= plain ? 1 : 2;
            } else if (argv[i] == '"') {
                bs = bs * 2 + 1;
            }
            while (bs-- > 0) {
                cmd[len++] = '\\';
            }
            if (i < end) {
                cmd[len++] = (char)argv[i];
            }
        }
        if (!plain) {
            cmd[len++] = '"';
        }
        start = end + 1;
    }
    cmd[len] = 0;
    int     wn  = MultiByteToWideChar(CP_UTF8, 0, cmd, -1, NULL, 0);
    wchar_t *wc = wn > 0 ? (wchar_t *)malloc(sizeof(wchar_t) * (size_t)wn) : NULL;
    if (wc == NULL || MultiByteToWideChar(CP_UTF8, 0, cmd, -1, wc, wn) == 0) {
        free(cmd);
        free(wc);
        return -1;
    }
    free(cmd);

    /* Only these three handles are inherited (PROC_THREAD_ATTRIBUTE_HANDLE_LIST),
     * so a sibling worker never holds this child's pipe ends. stderr is
     * duplicated as inheritable (or NUL when there is none) because the list
     * refuses a handle that is not inheritable. */
    SECURITY_ATTRIBUTES sa = {sizeof sa, NULL, TRUE};
    HANDLE              in_r = NULL, in_w = NULL, out_r = NULL, out_w = NULL, err = NULL;
    HANDLE              list[3];
    SIZE_T              asz = 0;
    STARTUPINFOEXW      si;
    PROCESS_INFORMATION pi;
    BOOL                ok;
    int                 wfd, rfd;
    HANDLE cur = GetCurrentProcess();
    HANDLE se  = GetStdHandle(STD_ERROR_HANDLE);
    if (!CreatePipe(&in_r, &in_w, &sa, 0) || !CreatePipe(&out_r, &out_w, &sa, 0) ||
        !SetHandleInformation(in_w, HANDLE_FLAG_INHERIT, 0) ||
        !SetHandleInformation(out_r, HANDLE_FLAG_INHERIT, 0)) {
        goto fail;
    }
    if (se == NULL || se == INVALID_HANDLE_VALUE ||
        !DuplicateHandle(cur, se, cur, &err, 0, TRUE, DUPLICATE_SAME_ACCESS)) {
        err = CreateFileW(L"NUL", GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, &sa, OPEN_EXISTING,
                          FILE_ATTRIBUTE_NORMAL, NULL);
        if (err == INVALID_HANDLE_VALUE) {
            err = NULL;
            goto fail;
        }
    }

    list[0] = in_r;
    list[1] = out_w;
    list[2] = err;
    memset(&si, 0, sizeof si);
    memset(&pi, 0, sizeof pi);
    (void)InitializeProcThreadAttributeList(NULL, 1, 0, &asz);
    si.lpAttributeList = (LPPROC_THREAD_ATTRIBUTE_LIST)malloc(asz);
    if (si.lpAttributeList == NULL) {
        goto fail;
    }
    if (!InitializeProcThreadAttributeList(si.lpAttributeList, 1, 0, &asz)) {
        free(si.lpAttributeList);
        goto fail;
    }
    si.StartupInfo.cb         = sizeof si;
    si.StartupInfo.dwFlags    = STARTF_USESTDHANDLES;
    si.StartupInfo.hStdInput  = in_r;
    si.StartupInfo.hStdOutput = out_w;
    si.StartupInfo.hStdError  = err;
    ok = UpdateProcThreadAttribute(si.lpAttributeList, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, list,
                                        sizeof list, NULL, NULL) &&
              CreateProcessW(NULL, wc, NULL, NULL, TRUE, EXTENDED_STARTUPINFO_PRESENT | CREATE_NO_WINDOW, NULL,
                             NULL, &si.StartupInfo, &pi);
    DeleteProcThreadAttributeList(si.lpAttributeList);
    free(si.lpAttributeList);
    if (!ok) {
        goto fail;
    }
    free(wc);
    CloseHandle(pi.hThread);
    CloseHandle(in_r);
    CloseHandle(out_w);
    CloseHandle(err);

    /* The CRT descriptors the callers hold; binary, so no line-ending
     * translation touches the framed bytes. */
    wfd = _open_osfhandle((intptr_t)in_w, _O_BINARY);
    rfd = _open_osfhandle((intptr_t)out_r, _O_RDONLY | _O_BINARY);
    if (wfd < 0 || rfd < 0) {
        if (wfd >= 0) {
            _close(wfd);
        } else {
            CloseHandle(in_w);
        }
        if (rfd >= 0) {
            _close(rfd);
        } else {
            CloseHandle(out_r);
        }
        TerminateProcess(pi.hProcess, 1);
        CloseHandle(pi.hProcess);
        return -1;
    }
    kals_win_procs[slot].pid = pi.dwProcessId;
    kals_win_procs[slot].h   = pi.hProcess;
    *to_child                = wfd;
    *from_child              = rfd;
    return (long long)pi.dwProcessId;

fail:
    free(wc);
    HANDLE all[5];
    all[0] = in_r;
    all[1] = in_w;
    all[2] = out_r;
    all[3] = out_w;
    all[4] = err;
    for (int i = 0; i < 5; ++i) {
        if (all[i] != NULL) {
            CloseHandle(all[i]);
        }
    }
    return -1;
#else
    /* A write to a child that died must be an error the caller sees, not a
     * signal that takes the editor's connection with it. */
    signal(SIGPIPE, SIG_IGN);

    char  *words = (char *)malloc(n + 1);
    char **av    = (char **)malloc(sizeof(char *) * (n + 2));
    if (words == NULL || av == NULL) {
        free(words);
        free(av);
        return -1;
    }
    memcpy(words, argv, n);
    words[n] = 0;
    int    ac = 0;
    char  *s  = words;
    av[ac++]  = s;
    for (unsigned long long i = 0; i < n; ++i) {
        if (words[i] == '\n') {
            words[i] = 0;
            av[ac++] = &words[i + 1];
        }
    }
    av[ac] = NULL;

    int in_p[2], out_p[2];
    if (pipe(in_p) != 0) {
        free(words);
        free(av);
        return -1;
    }
    if (pipe(out_p) != 0) {
        close(in_p[0]);
        close(in_p[1]);
        free(words);
        free(av);
        return -1;
    }
    /* Our ends must not leak into the child (or into the next worker this
     * server starts): a leaked write end keeps the child's stdin open after
     * we close ours, and it would never see EOF. */
    (void)fcntl(in_p[1], F_SETFD, FD_CLOEXEC);
    (void)fcntl(out_p[0], F_SETFD, FD_CLOEXEC);

    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_adddup2(&fa, in_p[0], 0);
    posix_spawn_file_actions_adddup2(&fa, out_p[1], 1);
    posix_spawn_file_actions_addclose(&fa, in_p[0]);
    posix_spawn_file_actions_addclose(&fa, out_p[1]);
    pid_t pid = 0;
    extern char **environ;
    int   rc  = posix_spawn(&pid, av[0], &fa, NULL, av, environ);
    posix_spawn_file_actions_destroy(&fa);
    close(in_p[0]);
    close(out_p[1]);
    free(words);
    free(av);
    if (rc != 0) {
        close(in_p[1]);
        close(out_p[0]);
        return -1;
    }

    (void)fcntl(out_p[0], F_SETFL, fcntl(out_p[0], F_GETFL) | O_NONBLOCK);
    *to_child   = in_p[1];
    *from_child = out_p[0];
    return (long long)pid;
#endif
}

/* Waits up to \p ms for input on stdin or on \p fd (-1: stdin alone). Bit 1:
 * stdin has bytes or is at EOF; bit 2: \p fd has bytes, EOF or an error (a
 * read then says which). 0 on timeout, -1 on error. */
static inline int kals_poll2(int fd, int ms) {
#ifdef _WIN32
    return kals_win_poll(&fd, fd >= 0 ? 1 : 0, ms);
#else
    struct pollfd p[2];
    p[0].fd      = 0;
    p[0].events  = POLLIN;
    p[0].revents = 0;
    p[1].fd      = fd;
    p[1].events  = POLLIN;
    p[1].revents = 0;
    int r        = poll(p, fd >= 0 ? 2 : 1, ms);
    if (r < 0) {
        return -1;
    }
    int bits = 0;
    if (p[0].revents != 0) {
        bits |= 1;
    }
    if (fd >= 0 && p[1].revents != 0) {
        bits |= 2;
    }
    return bits;
#endif
}

/* kals_poll2 for several children: waits up to \p ms for input on stdin or
 * on any of the \p n descriptors in \p fds (at most 30). Bit 1: stdin; bit
 * (2 << i): fds[i] has bytes, EOF or an error. 0 on timeout, -1 on error. */
static inline int kals_pollv(const int *fds, int n, int ms) {
#ifdef _WIN32
    return kals_win_poll(fds, n, ms);
#else
    struct pollfd p[31];
    if (n > 30) {
        n = 30;
    }
    p[0].fd      = 0;
    p[0].events  = POLLIN;
    p[0].revents = 0;
    for (int i = 0; i < n; ++i) {
        p[i + 1].fd      = fds[i];
        p[i + 1].events  = POLLIN;
        p[i + 1].revents = 0;
    }
    int r = poll(p, (nfds_t)(n + 1), ms);
    if (r < 0) {
        return -1;
    }
    int bits = 0;
    for (int i = 0; i <= n; ++i) {
        if (p[i].revents != 0) {
            bits |= 1 << i;
        }
    }
    return bits;
#endif
}

/* A non-blocking read of \p fd: bytes read, 0 at EOF, -2 when nothing is
 * there yet, -1 on error. */
static inline long long kals_fd_read(int fd, unsigned char *buf, unsigned long long cap) {
#ifdef _WIN32
    /* _read on a pipe blocks until bytes come: take only what is there. */
    DWORD avail = 0;
    if (!PeekNamedPipe((HANDLE)_get_osfhandle(fd), NULL, 0, NULL, &avail, NULL)) {
        return GetLastError() == ERROR_BROKEN_PIPE ? 0 : -1;
    }
    if (avail == 0) {
        return -2;
    }
    return (long long)_read(fd, buf, avail < cap ? (unsigned int)avail : (unsigned int)cap);
#else
    ssize_t r = read(fd, buf, (size_t)cap);
    if (r < 0 && (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR)) {
        return -2;
    }
    return (long long)r;
#endif
}

/* Writes all \p n bytes to \p fd (blocking); bytes written, or -1 when the
 * reader is gone. */
static inline long long kals_fd_write(int fd, const unsigned char *buf, unsigned long long n) {
#ifdef _WIN32
    return (long long)_write(fd, buf, (unsigned int)n);
#else
    unsigned long long off = 0;
    while (off < n) {
        ssize_t w = write(fd, buf + off, (size_t)(n - off));
        if (w < 0 && errno == EINTR) {
            continue;
        }
        if (w <= 0) {
            return -1;
        }
        off += (unsigned long long)w;
    }
    return (long long)off;
#endif
}

/* 1 while child \p pid runs, 0 once it has exited (and is reaped). */
static inline int kals_child_alive(long long pid) {
#ifdef _WIN32
    int i = kals_win_find(pid);
    return i >= 0 && WaitForSingleObject(kals_win_procs[i].h, 0) == WAIT_TIMEOUT ? 1 : 0;
#else
    if (pid <= 0) {
        return 0;
    }
    int   st = 0;
    pid_t r  = waitpid((pid_t)pid, &st, WNOHANG);
    return r == 0 ? 1 : 0;
#endif
}

/* Kills process \p pid without reaping it: the caller's own wait collects it
   (an index worker, reaped by the loop). */
static inline void kals_kill(long long pid) {
    if (pid <= 0) {
        return;
    }
#ifdef _WIN32
    HANDLE h = OpenProcess(PROCESS_TERMINATE, FALSE, (DWORD)pid);
    if (h != NULL) {
        (void)TerminateProcess(h, 1);
        CloseHandle(h);
    }
#else
    (void)kill((pid_t)pid, SIGKILL);
#endif
}

/* Closes the child's pipes, kills it and reaps it. */
static inline void kals_child_stop(long long pid, int to_child, int from_child) {
#ifdef _WIN32
    if (to_child >= 0) {
        _close(to_child);
    }
    if (from_child >= 0) {
        _close(from_child);
    }
    int i = kals_win_find(pid);
    if (i >= 0) {
        (void)TerminateProcess(kals_win_procs[i].h, 1);
        (void)WaitForSingleObject(kals_win_procs[i].h, 5000);
        CloseHandle(kals_win_procs[i].h);
        kals_win_procs[i].h = NULL;
    }
#else
    if (to_child >= 0) {
        close(to_child);
    }
    if (from_child >= 0) {
        close(from_child);
    }
    if (pid > 0) {
        (void)kill((pid_t)pid, SIGKILL);
        int st = 0;
        (void)waitpid((pid_t)pid, &st, 0);
    }
#endif
}

/* The child's resident size in MB, or -1 where the platform does not say
 * (Linux's /proc and Windows' working set are read; elsewhere the pass count
 * alone recycles). */
static inline long long kals_child_rss_mb(long long pid) {
#if defined(_WIN32)
    int i = kals_win_find(pid);
    PROCESS_MEMORY_COUNTERS pmc;
    if (i < 0 || !K32GetProcessMemoryInfo(kals_win_procs[i].h, &pmc, sizeof pmc)) {
        return -1;
    }
    return (long long)(pmc.WorkingSetSize / (1024 * 1024));
#elif defined(__linux__)
    char path[64];
    snprintf(path, sizeof path, "/proc/%lld/statm", pid);
    FILE *f = fopen(path, "r");
    if (f == NULL) {
        return -1;
    }
    long long size = 0, res = 0;
    int       got  = fscanf(f, "%lld %lld", &size, &res);
    fclose(f);
    if (got != 2) {
        return -1;
    }
    return res * (long long)sysconf(_SC_PAGESIZE) / (1024 * 1024);
#else
    (void)pid;
    return -1;
#endif
}
