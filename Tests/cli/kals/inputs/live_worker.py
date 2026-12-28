"""The live index worker (`kals --worker --index-server`) driven directly, and
the per-run worker for the same texts, for the tests that compare them."""
import json
import os
import subprocess
import threading


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(text)


def fresh(exe, scratch, where, overlays, args):
    """The snapshot of a `kals --worker` run. `overlays`: path -> the file its
    text is in."""
    out = os.path.join(scratch, "fresh.json")
    words = [w for p, b in overlays.items() for w in ("--overlay", p, b)]
    subprocess.run([exe, "--worker", out, *where, *words, "--", *args], check=True, cwd=scratch, timeout=600)
    with open(out, encoding="utf-8") as f:
        return json.load(f)


class LiveWorker:
    def __init__(self, exe, scratch, where, args):
        self.scratch, self.id = scratch, 0
        self.p = subprocess.Popen([exe, "--worker", "--index-server", *where, "--", *args],
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE, cwd=scratch)
        self.watchdog = threading.Timer(600, self.p.kill)
        self.watchdog.start()

    def _read(self):
        n = None
        while True:
            line = self.p.stdout.readline()
            if not line:
                raise SystemExit("the live worker ended")
            line = line.strip()
            if not line:
                break
            if line.lower().startswith(b"content-length:"):
                n = int(line.split(b":")[1])
        return json.loads(self.p.stdout.read(n))

    def step(self, opened):
        """One request and its background slices, with the buffers `opened`
        (path -> the file its text is in): the last snapshot written, the
        first answer's mode, how many files were re-checked in all."""
        self.id += 1
        b = json.dumps({"id": self.id, "out": os.path.join(self.scratch, f"snap{self.id}.json"), "changed": [],
                        "open": [{"path": p, "file": f} for p, f in opened.items()], "progress": ""}).encode()
        self.p.stdin.write(b"Content-Length: %d\r\n\r\n" % len(b) + b)
        self.p.stdin.flush()
        mode, snap, rechecked = None, None, 0
        while True:
            m = self._read()
            if m.get("id") != self.id:
                continue
            if not m.get("ok"):
                raise SystemExit(f"request {self.id}: {m}")
            mode = mode or m["mode"]
            rechecked += m["rechecked"]
            snap = m["out"] or snap
            if m["pending"] == 0:
                with open(snap, encoding="utf-8") as f:
                    return json.load(f), mode, rechecked

    def close(self):
        self.p.stdin.close()
        self.p.wait()
        self.watchdog.cancel()
