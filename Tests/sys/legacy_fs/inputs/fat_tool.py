#!/usr/bin/env python3
"""FAT images and disks for the legacy BIOS fs tests, and the host-side checks.

    fat_tool.py mkfs -F 12|16|32 -C IMAGE KIB        format a new volume (mkfs.fat's arguments)
    fat_tool.py fsck -n IMAGE                        check a volume; exit 1 on any defect (fsck.fat -n)
    fat_tool.py mtype -i IMAGE ::/PATH               print a file (mtools' mtype)
    fat_tool.py mdir -/ -b -i IMAGE ::/              every path, one a line, as ::/a/b (mtools' mdir)
    fat_tool.py disk OUT [--gpt [--bad-primary]] [--boot FILE] [--stage FILE@LBA] [--part IMAGE@LBA[:active]]...
    fat_tool.py seed IMAGE EFI [NAME]...             a UEFI boot volume with files of no creation date
    fat_tool.py extract DISK LBA COUNT OUT           copy COUNT sectors at LBA out of a disk
    fat_tool.py peek DISK LBA                        the first 8 bytes of a sector, in hex
    fat_tool.py kernel ELF DISK [--hdb DISK2] [--ahci] [--until TEXT]  boot a Multiboot kernel with DISK on the IDE bus
                                                     (--ahci: on an AHCI controller instead, the IDE bus empty)
    fat_tool.py bios DISK [--hdb DISK2] [--fda IMAGE] [--until TEXT]  boot DISK's boot sector, IMAGE as floppy A:
                                                     (--hdb: DISK2 as the second hard disk, the primary slave)

mkfs, fsck, mtype and mdir stand in for dosfstools and mtools where those are not installed
(lit.local.cfg picks the real tools first). They follow Microsoft's FAT specification (fatgen103):
mkfs writes two FATs, FAT32's FSInfo and backup boot sector; fsck reads every directory and checks
each chain (in range, ended, no loops, no cluster used twice, its length against the size), the
long-name runs (order and checksum), "." and "..", that nothing is allocated and unreferenced, that
the FAT copies are equal, and FAT32's FSInfo free count.

disk lays a boot sector (its partition table area must be zero), a second stage and partition
images on a disk with an MBR table (type 0x0C/0x0E/0x01 from the volume's FAT type) or a protective
MBR and a GPT (primary and backup, EFI basic data partitions; :active sets the legacy-BIOS-bootable
attribute; --bad-primary breaks the primary header's CRC, so only the backup is good). kernel runs qemu-system-i386 -kernel with the disk as the primary master (if=ide) and
prints the serial port, which only the kernel writes; bios boots the disk itself, with SeaBIOS copying
int 10h output to the serial port, and prints what follows "Booting from Hard Disk...".
"""

import os
import shutil
import struct
import subprocess
import sys
import uuid
import zlib

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", "lit-tools"))
import qemu_limit  # noqa: E402

SECTOR = 512


# --- the volume ---------------------------------------------------------------

def mkfs(fat, path, kib):
    total = kib * 2
    rsvd = 32 if fat == 32 else 1
    nfats = 2
    root_ents = 0 if fat == 32 else (224 if total <= 2880 else 512)
    root_secs = (root_ents * 32 + SECTOR - 1) // SECTOR
    lo, hi = {12: (1, 4084), 16: (4085, 65524), 32: (65525, 0x0FFFFFF5)}[fat]
    for spc in (1, 2, 4, 8, 16, 32, 64, 128):
        fsize = 1
        while True:
            clusters = (total - rsvd - nfats * fsize - root_secs) // spc
            need = (clusters + 2) * 3 // 2 + 1 if fat == 12 else (clusters + 2) * fat // 8
            if need <= fsize * SECTOR:
                break
            fsize += 1
        if lo <= clusters <= hi:
            break
    else:
        sys.exit("fat_tool: no FAT%d layout for %d KiB" % (fat, kib))

    img = bytearray(total * SECTOR)
    bs = bytearray(SECTOR)
    bs[0:3] = b"\xEB\x58\x90" if fat == 32 else b"\xEB\x3C\x90"
    bs[3:11] = b"KAIROFAT"
    media = 0xF0 if total <= 2880 else 0xF8
    struct.pack_into("<HBHBHHBHHHII", bs, 11, SECTOR, spc, rsvd, nfats, root_ents,
                     total if total < 0x10000 else 0, media, 0 if fat == 32 else fsize, 63, 255, 0,
                     0 if total < 0x10000 else total)
    label = b"NO NAME    "
    serial = 0x1234ABCD
    if fat == 32:
        struct.pack_into("<IHHIHH", bs, 36, fsize, 0, 0, 2, 1, 6)
        struct.pack_into("<BBBI", bs, 64, 0x80, 0, 0x29, serial)
        bs[71:82] = label
        bs[82:90] = b"FAT32   "
    else:
        struct.pack_into("<BBBI", bs, 36, 0x80, 0, 0x29, serial)
        bs[43:54] = label
        bs[54:62] = b"FAT12   " if fat == 12 else b"FAT16   "
    bs[510:512] = b"\x55\xAA"
    img[0:SECTOR] = bs
    if fat == 32:
        fsi = bytearray(SECTOR)
        struct.pack_into("<I", fsi, 0, 0x41615252)
        struct.pack_into("<III", fsi, 484, 0x61417272, clusters - 1, 3)
        struct.pack_into("<I", fsi, 508, 0xAA550000)
        img[SECTOR:2 * SECTOR] = fsi
        img[6 * SECTOR:7 * SECTOR] = bs
        img[7 * SECTOR:8 * SECTOR] = fsi
    for f in range(nfats):
        base = (rsvd + f * fsize) * SECTOR
        if fat == 12:
            img[base:base + 3] = bytes([media, 0xFF, 0xFF])
        elif fat == 16:
            struct.pack_into("<HH", img, base, 0xFF00 | media, 0xFFFF)
        else:
            struct.pack_into("<III", img, base, 0x0FFFFF00 | media, 0x0FFFFFFF, 0x0FFFFFFF)
    with open(path, "wb") as f:
        f.write(img)


class Volume:
    def __init__(self, path):
        self.img = open(path, "rb").read()
        b = self.img
        (self.bps, self.spc, self.rsvd, self.nfats, self.root_ents, tot16, _media, fsz16) = struct.unpack_from(
            "<HBHBHHBH", b, 11)
        tot = tot16 or struct.unpack_from("<I", b, 32)[0]
        self.fsize = fsz16 or struct.unpack_from("<I", b, 36)[0]
        self.root_secs = (self.root_ents * 32 + self.bps - 1) // self.bps
        self.data = self.rsvd + self.nfats * self.fsize + self.root_secs
        self.clusters = (tot - self.data) // self.spc
        self.fat = 12 if self.clusters < 4085 else 16 if self.clusters < 65525 else 32
        self.root_clus = struct.unpack_from("<I", b, 44)[0] if self.fat == 32 else 0
        self.fsinfo = struct.unpack_from("<H", b, 48)[0] if self.fat == 32 else 0
        self.cbytes = self.bps * self.spc

    def fat_copy(self, n):
        at = (self.rsvd + n * self.fsize) * self.bps
        return self.img[at:at + self.fsize * self.bps]

    def entry(self, c, table=None):
        t = table if table is not None else self.fat_copy(0)
        if self.fat == 12:
            v = struct.unpack_from("<H", t, c + c // 2)[0]
            return v >> 4 if c & 1 else v & 0xFFF
        if self.fat == 16:
            return struct.unpack_from("<H", t, c * 2)[0]
        return struct.unpack_from("<I", t, c * 4)[0] & 0x0FFFFFFF

    def eoc(self, v):
        return v >= {12: 0xFF8, 16: 0xFFF8, 32: 0x0FFFFFF8}[self.fat]

    def cluster(self, c):
        at = (self.data + (c - 2) * self.spc) * self.bps
        return self.img[at:at + self.cbytes]

    def chain(self, c):
        out = []
        seen = set()
        while True:
            if c < 2 or c >= self.clusters + 2:
                raise ValueError("cluster %d out of range" % c)
            if c in seen:
                raise ValueError("chain loops at cluster %d" % c)
            seen.add(c)
            out.append(c)
            v = self.entry(c)
            if v == 0:
                raise ValueError("chain runs into free cluster %d" % c)
            if self.eoc(v):
                return out
            c = v

    def dir_bytes(self, c):
        if c == 0:
            at = (self.rsvd + self.nfats * self.fsize) * self.bps
            return self.img[at:at + self.root_secs * self.bps], []
        ch = self.chain(c)
        return b"".join(self.cluster(x) for x in ch), ch

    def entries(self, raw):
        """(name, attr, cluster, size, raw entry) for each item; raises on a broken long-name run."""
        out = []
        lfn = []
        for i in range(0, len(raw), 32):
            e = raw[i:i + 32]
            if e[0] == 0:
                break
            if e[0] == 0xE5:
                lfn = []
                continue
            attr = e[11]
            if attr & 0x3F == 0x0F:
                lfn.append(e)
                continue
            if attr & 0x08:
                lfn = []
                continue
            name = self.short_name(e)
            if lfn:
                name = self.long_name(lfn, e)
                lfn = []
            clus = struct.unpack_from("<H", e, 26)[0] | (struct.unpack_from("<H", e, 20)[0] << 16 if self.fat == 32 else 0)
            out.append((name, attr, clus, struct.unpack_from("<I", e, 28)[0], e))
        return out

    @staticmethod
    def checksum(sfn):
        s = 0
        for b in sfn:
            s = (((s >> 1) | (s << 7)) + b) & 0xFF
        return s

    def long_name(self, run, sfn):
        want = self.checksum(sfn[0:11])
        n = len(run)
        if run[0][0] & 0x40 == 0 or run[0][0] & 0x3F != n:
            raise ValueError("long-name run does not start with its last part")
        units = []
        for k, e in enumerate(reversed(run)):
            if e[0] & 0x3F != k + 1:
                raise ValueError("long-name run out of order")
            if e[13] != want:
                raise ValueError("long-name checksum does not match its short name")
            for off in (1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30):
                units.append(struct.unpack_from("<H", e, off)[0])
        if 0 in units:
            units = units[:units.index(0)]
        return struct.pack("<%dH" % len(units), *units).decode("utf-16-le")

    @staticmethod
    def short_name(e):
        base = bytes(e[0:8]).rstrip(b" ")
        ext = bytes(e[8:11]).rstrip(b" ")
        if base[:1] == b"\x05":
            base = b"\xE5" + base[1:]
        if e[12] & 0x08:
            base = base.lower()
        if e[12] & 0x10:
            ext = ext.lower()
        name = base + (b"." + ext if ext else b"")
        return name.decode("cp437")

    def walk(self, c=None, path=""):
        """(path, attr, cluster, size, entry) for every item under the directory at cluster c."""
        c = self.root_clus if c is None else c
        raw, _ = self.dir_bytes(c)
        for name, attr, clus, size, e in self.entries(raw):
            if name in (".", ".."):
                continue
            p = path + "/" + name
            yield p, attr, clus, size, e
            if attr & 0x10:
                yield from self.walk(clus, p)

    def find(self, path):
        for p, attr, clus, size, e in self.walk():
            if p.lower() == path.lower():
                return attr, clus, size
        return None


def fsck(path):
    v = Volume(path)
    errors = []
    for n in range(1, v.nfats):
        if v.fat_copy(n) != v.fat_copy(0):
            errors.append("FAT copy %d differs from the first" % n)
    owner = {}

    def claim(chain, what):
        for c in chain:
            if c in owner:
                errors.append("%s and %s share cluster %d" % (owner[c], what, c))
            owner[c] = what

    sfn_ok = set(b"ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 !#$%&'()-@^_`{}~") | set(range(0x80, 0x100)) | {0x05}

    def visit(c, path, parent):
        try:
            raw, ch = v.dir_bytes(c)
            items = v.entries(raw)
        except ValueError as e:
            errors.append("%s: %s" % (path or "/", e))
            return
        if c != (0 if v.fat == 12 or v.fat == 16 else v.root_clus):
            claim(ch, path)
            names = [i[0] for i in items[:2]]
            if names != [".", ".."]:
                errors.append("%s: does not start with . and .." % path)
            else:
                if items[0][2] != c:
                    errors.append("%s: . names cluster %d, not %d" % (path, items[0][2], c))
                if items[1][2] != parent:
                    errors.append("%s: .. names cluster %d, not %d" % (path, items[1][2], parent))
        elif v.fat == 32:
            claim(ch, "/")
        seen = set()
        for name, attr, clus, size, e in items:
            if name in (".", ".."):
                continue
            p = path + "/" + name
            if any(b not in sfn_ok for b in bytes(e[0:11])):
                errors.append("%s: bad character in the short name %r" % (p, bytes(e[0:11])))
            if name.lower() in seen:
                errors.append("%s: two entries with this name" % p)
            seen.add(name.lower())
            if attr & 0x10:
                if clus == 0:
                    errors.append("%s: directory with no cluster" % p)
                    continue
                visit(clus, p, 0 if c == v.root_clus or c == 0 else c)
                continue
            if clus == 0:
                if size != 0:
                    errors.append("%s: size %d with no cluster" % (p, size))
                continue
            try:
                ch2 = v.chain(clus)
            except ValueError as e:
                errors.append("%s: %s" % (p, e))
                continue
            claim(ch2, p)
            want = (size + v.cbytes - 1) // v.cbytes
            if len(ch2) != want:
                errors.append("%s: %d clusters for %d bytes (want %d)" % (p, len(ch2), size, want))

    visit(v.root_clus if v.fat == 32 else 0, "", 0)
    free = 0
    for c in range(2, v.clusters + 2):
        e = v.entry(c)
        if e == 0:
            free += 1
        elif c not in owner and e != {12: 0xFF7, 16: 0xFFF7, 32: 0x0FFFFFF7}[v.fat]:
            errors.append("cluster %d is allocated and nothing uses it" % c)
    if v.fat == 32 and v.fsinfo:
        at = v.fsinfo * v.bps
        n = struct.unpack_from("<I", v.img, at + 488)[0]
        if n != 0xFFFFFFFF and n != free:
            errors.append("FSInfo says %d free clusters, the FAT has %d" % (n, free))
    for e in errors:
        print(e)
    print("%s: FAT%d, %d clusters, %d free, %d errors" % (os.path.basename(path), v.fat, v.clusters, free, len(errors)))
    return 1 if errors else 0


def mtype(path, name):
    v = Volume(path)
    f = v.find(name)
    if f is None or f[0] & 0x10:
        sys.exit("mtype: %s: no such file" % name)
    attr, clus, size = f
    data = b"".join(v.cluster(c) for c in v.chain(clus)) if clus else b""
    sys.stdout.buffer.write(data[:size])


def mdir(path):
    v = Volume(path)
    for p, *_ in v.walk():
        print("::" + p)


# --- the disk -----------------------------------------------------------------

def fat_type(image):
    return Volume(image).fat


def disk(argv):
    out, gpt, boot, parts, bad = argv[0], False, None, [], False
    stages = []
    rest = argv[1:]
    while rest:
        a = rest.pop(0)
        if a == "--gpt":
            gpt = True
        elif a == "--bad-primary":
            bad = True
        elif a == "--boot":
            boot = open(rest.pop(0), "rb").read()
        elif a == "--stage":
            p, lba = rest.pop(0).rsplit("@", 1)
            stages.append((open(p, "rb").read(), int(lba)))
        elif a == "--part":
            spec = rest.pop(0)
            active = spec.endswith(":active")
            p, lba = spec.removesuffix(":active").rsplit("@", 1)
            parts.append((p, int(lba), active))
        else:
            sys.exit("fat_tool disk: unknown argument " + a)
    end = max([lba + (os.path.getsize(p) + SECTOR - 1) // SECTOR for p, lba, _ in parts] + [2048])
    sectors = end + 64  # room for the backup GPT
    img = bytearray(sectors * SECTOR)
    mbr = bytearray(boot or bytes(SECTOR))[:SECTOR].ljust(SECTOR, b"\0")
    if any(mbr[446:510]):
        sys.exit("fat_tool disk: the boot sector's code reaches the partition table")
    for data, lba in stages:
        img[lba * SECTOR:lba * SECTOR + len(data)] = data
    for p, lba, _ in parts:
        data = open(p, "rb").read()
        img[lba * SECTOR:lba * SECTOR + len(data)] = data
    if not gpt:
        for i, (p, lba, active) in enumerate(parts):
            n = os.path.getsize(p) // SECTOR
            kind = {12: 0x01, 16: 0x0E, 32: 0x0C}[fat_type(p)]
            struct.pack_into("<B3sB3sII", mbr, 446 + 16 * i, 0x80 if active else 0, b"\xFE\xFF\xFF", kind,
                             b"\xFE\xFF\xFF", lba, n)
    else:
        struct.pack_into("<B3sB3sII", mbr, 446, 0, b"\x00\x02\x00", 0xEE, b"\xFE\xFF\xFF", 1,
                         min(sectors - 1, 0xFFFFFFFF))
        basic = uuid.UUID("EBD0A0A2-B9E5-4433-87C0-68B6B72699C7").bytes_le
        entries = bytearray(128 * 128)
        for i, (p, lba, active) in enumerate(parts):
            n = os.path.getsize(p) // SECTOR
            struct.pack_into("<16s16sQQQ", entries, 128 * i, basic, uuid.uuid4().bytes_le, lba, lba + n - 1,
                             4 if active else 0)
            entries[128 * i + 56:128 * i + 56 + 10] = "part{}".format(i).encode("utf-16-le")
        ecrc = zlib.crc32(entries)
        disk_guid = uuid.uuid4().bytes_le

        def header(my, alt, entries_at):
            h = bytearray(SECTOR)
            struct.pack_into("<8sIIIIQQQQ16sQIII", h, 0, b"EFI PART", 0x10000, 92, 0, 0, my, alt, 34,
                             sectors - 34, disk_guid, entries_at, 128, 128, ecrc)
            struct.pack_into("<I", h, 16, zlib.crc32(h[:92]))
            return h

        img[SECTOR:2 * SECTOR] = header(1, sectors - 1, 2)
        if bad:
            img[SECTOR + 16] ^= 0xFF
        img[2 * SECTOR:34 * SECTOR] = entries
        img[(sectors - 33) * SECTOR:(sectors - 1) * SECTOR] = entries
        img[(sectors - 1) * SECTOR:] = header(sectors - 1, 1, sectors - 33)
    mbr[510:512] = b"\x55\xAA"
    img[0:SECTOR] = mbr
    with open(out, "wb") as f:
        f.write(img)


def seed(path, efi, names):
    """A UEFI boot volume on a new FAT16 image: `efi` as EFI/BOOT/BOOTX64.EFI and each NAME as a
    root file holding its name. No entry has a creation date, as some devices write them."""
    v = Volume(path)
    img = bytearray(v.img)
    free = [2]

    def at(c):
        return (v.data + (c - 2) * v.spc) * v.bps

    def store(data):
        first, n = free[0], max(1, (len(data) + v.cbytes - 1) // v.cbytes)
        free[0] += n
        for c in range(first, first + n):
            for f in range(v.nfats):
                struct.pack_into("<H", img, (v.rsvd + f * v.fsize) * v.bps + c * 2,
                                 c + 1 if c + 1 < first + n else 0xFFFF)
        img[at(first):at(first) + len(data)] = data
        return first

    def entry(off, name, attr, clus, size=0):
        struct.pack_into("<11sB2xHHHHHHHI", img, off, name.ljust(11).encode(), attr,
                         0, 0, 0x5A21, 0, 0x6000, 0x5A21, clus, size)

    top, boot = store(b""), store(b"")
    program = open(efi, "rb").read()
    root = (v.rsvd + v.nfats * v.fsize) * v.bps
    entry(root, "EFI", 0x10, top)
    for d, parent in ((top, 0), (boot, top)):
        entry(at(d), ".", 0x10, d)
        entry(at(d) + 32, "..", 0x10, parent)
    entry(at(top) + 64, "BOOT", 0x10, boot)
    entry(at(boot) + 64, "BOOTX64 EFI", 0x20, store(program), len(program))
    for i, name in enumerate(names, 1):
        entry(root + 32 * i, name, 0x20, store(name.encode()), len(name))
    with open(path, "wb") as f:
        f.write(img)


def extract(src, lba, count, out):
    with open(src, "rb") as f:
        f.seek(lba * SECTOR)
        data = f.read(count * SECTOR)
    with open(out, "wb") as f:
        f.write(data)


def peek(src, lba):
    with open(src, "rb") as f:
        f.seek(lba * SECTOR)
        print(f.read(8).hex(" "))


# --hdb IMAGE: a second hard disk, the primary slave (BIOS drive 0x81)
def hdb(rest, extra):
    if "--hdb" in rest:
        i = rest.index("--hdb")
        extra += ["-drive", "file=%s,format=raw,if=ide,index=1" % rest[i + 1]]
        del rest[i:i + 2]


def kernel(argv):
    elf, image, rest = argv[0], argv[1], argv[2:]
    extra = ["-kernel", elf, "-drive", "file=%s,format=raw,if=ide,index=0" % image]
    if "--ahci" in rest:
        rest.remove("--ahci")
        extra[2:] = ["-device", "ahci,id=ahci", "-drive", "file=%s,format=raw,if=none,id=disk" % image,
                     "-device", "ide-hd,drive=disk,bus=ahci.0"]
    hdb(rest, extra)
    # Not -nographic: SeaBIOS then writes the serial port too, and holds the end
    # of its last line until a timer tick finds the BIOS running. That is inside
    # one of the kernel's disk reads, so in the middle of whatever line it prints.
    run(rest, ["-display", "none", "-serial", "stdio", "-monitor", "none"] + extra)


def bios(argv):
    image, rest = argv[0], argv[1:]
    extra = ["-drive", "file=%s,format=raw,if=ide,index=0" % image]
    hdb(rest, extra)
    if "--fda" in rest:
        i = rest.index("--fda")
        extra += ["-drive", "file=%s,format=raw,if=floppy,index=0" % rest[i + 1], "-boot", "c"]
        del rest[i:i + 2]
    run(rest, ["-nographic"] + extra, b"Booting from Hard Disk...")


# Runs QEMU's PC with `extra`; prints the serial port, after `mark` when one is
# given. Ends at a power-off, at --until's text, or at the timeout (qemu_limit.py;
# exit 1).
def run(rest, extra, mark=None):
    until, timeout, x86_64 = None, 60.0, False
    while rest:
        a = rest.pop(0)
        if a == "--until":
            until = rest.pop(0).encode()
        elif a == "--timeout":
            timeout = float(rest.pop(0))
        elif a in ("--smp", "--rtc"):
            extra += ["-" + a[2:], rest.pop(0)]
        elif a == "--initrd":
            extra += ["-initrd", rest.pop(0)]
        elif a == "--x86_64":
            x86_64 = True
        else:
            sys.exit("fat_tool: unknown argument " + a)
    qemu = shutil.which("qemu-system-x86_64") if x86_64 else shutil.which("qemu-system-i386") or shutil.which("qemu-system-x86_64")
    limit = qemu_limit.Run(
        [qemu, "-no-reboot", "-net", "none", "-m", "128"] + extra, timeout,
        stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    p = limit.p
    out = bytearray()
    found = False
    while True:
        b = p.stdout.read(1)
        if not b:
            break
        out.extend(b)
        if until is not None and until in out:
            found = True
            p.kill()
            break
    stopped = limit.finish()
    text = bytes(out).replace(b"\r", b"")
    if mark and mark in text:
        text = text.split(mark, 1)[1]
    sys.stdout.write(text.decode("latin-1"))
    sys.stdout.write("\n")
    if not found and (stopped or until is not None):
        sys.exit("fat_tool: " + (stopped or "the run ended without %r" % until.decode()))


def main(argv):
    cmd, rest = argv[1], argv[2:]
    if cmd == "mkfs":
        fat = int(rest[rest.index("-F") + 1])
        i = rest.index("-C")
        mkfs(fat, rest[i + 1], int(rest[i + 2]))
    elif cmd == "fsck":
        sys.exit(fsck([a for a in rest if not a.startswith("-")][0]))
    elif cmd == "mtype":
        mtype(rest[rest.index("-i") + 1], rest[-1].removeprefix("::"))
    elif cmd == "mdir":
        mdir(rest[rest.index("-i") + 1])
    elif cmd == "disk":
        disk(rest)
    elif cmd == "seed":
        seed(rest[0], rest[1], rest[2:])
    elif cmd == "extract":
        extract(rest[0], int(rest[1]), int(rest[2]), rest[3])
    elif cmd == "peek":
        peek(rest[0], int(rest[1]))
    elif cmd == "kernel":
        kernel(rest)
    elif cmd == "bios":
        bios(rest)
    else:
        sys.exit("fat_tool: unknown command " + cmd)


main(sys.argv)
