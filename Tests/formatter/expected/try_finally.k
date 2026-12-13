// RUN: %kfmt --stdout %s | diff -u %S/expected/try_finally.k -
// RUN: %kfmt --check %S/expected/try_finally.k
//
// A `finally` after a `try` / `catch` is part of the try statement (the
// parser builds `{ finally ..; try .. catch .. }`): kfmt prints the form the
// user wrote, `try .. catch .. finally ..`, chained onto the last `}`, with a
// `finally` on the next line, several arms, a nested try, and a scope-exit
// `finally` that is not after a try left alone.

fn f(k: i32) -> i32 {
    try {
        risky(k)
    } catch {
        other()
    } finally {
        cleanup()
    }

    try {
        risky(k)
    } catch e: IoError {
        handle(e)
    } catch {
        other()
    } finally {
        cleanup()
    }

    try {
        try {
            risky(k)
        } catch {
            other()
        } finally {
            inner()
        }
    } catch e: IoError {
        handle(e)
    } finally {
        cleanup()
    }

    try {
        risky(k)
    } catch {
        other()
    }

    note()
    finally {
        at_exit()
    }

    return 0
}
