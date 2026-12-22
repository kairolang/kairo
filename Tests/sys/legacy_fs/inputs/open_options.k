// OpenOptions.nofollow and OpenOptions.directory on a FAT volume, which has
// no links: nofollow holds by itself and directory is still checked. Booted by
// open_options_run.k on a legacy BIOS machine and by ../uefi/open_options_run.k.

import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::tty

fn say(text: [const u8;]) {
    try {
        tty::write_text(handle::stdout(), text)
    } catch { }
}

fn ok(step: [const u8;], good: bool) {
    say(step)
    say(if good => b" ok\n" else => b" FAILED\n")
}

// the kind of the IoError the open raises, null when it opens
fn refusal(dir: handle::RawHandle, name: [const u8;], opts: fs::OpenOptions) panic(FsError!) -> ErrorKind? {
    try {
        var h = fs::open_at(dir, OsStr::from_bytes(name), opts)
    } catch e: IoError {
        return e.kind
    }

    return null
}

fn opens(name: [const u8;], opts: fs::OpenOptions, want: ErrorKind?) panic(FsError!) -> bool {
    return refusal(fs::cwd(), name, opts) == want
}

fn steps() panic(FsError!) {
    {
        var h = fs::open(
            OsStr::of("/file.txt"),
            fs::OpenOptions { write: true, create: true, truncate: true },
        )

        handle::write(h.raw(), b"data")
    }

    fs::create_dir(OsStr::of("/dir"), 0o755)
    {
        var h = fs::open(
            OsStr::of("/dir/inner.txt"),
            fs::OpenOptions { write: true, create: true },
        )
    }

    ok(
        b"nofollow",
        opens(b"/file.txt", fs::OpenOptions { nofollow: true }, null)
            && opens(
                b"/dir",
                fs::OpenOptions { nofollow: true, directory: true },
                null,
            ),
    )

    const not_dir = ErrorKind::NotADirectory
    ok(
        b"directory",
        opens(b"/dir", fs::OpenOptions { directory: true }, null)
            && opens(
                b"/",
                fs::OpenOptions { directory: true, nofollow: true },
                null,
            )
            && opens(b"/file.txt", fs::OpenOptions { directory: true }, not_dir)
            && opens(
                b"/file.txt",
                fs::OpenOptions { directory: true, nofollow: true },
                not_dir,
            ),
    )

    const bad = ErrorKind::InvalidInput
    ok(
        b"refused",
        opens(
            b"/file.txt",
            fs::OpenOptions { directory: true, write: true, truncate: true },
            bad,
        )
            && opens(
                b"/new.txt",
                fs::OpenOptions { directory: true, write: true, create: true },
                bad,
            )
            && opens(b"/dir/", fs::OpenOptions { nofollow: true }, bad)
            && fs::size(OsStr::of("/file.txt")) == 4
            && !fs::exists(OsStr::of("/new.txt")),
    )

    var d = fs::open(OsStr::of("/dir"), fs::OpenOptions { directory: true })
    ok(
        b"handle",
        refusal(d.raw(), b"inner.txt", fs::OpenOptions { nofollow: true }) == null,
    )
}

fn main() -> i32 {
    try {
        steps()
    } catch {
        say(b"raised\n")
    }

    say(b"open options done\n")
    return 0
}
