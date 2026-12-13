"""The game's own files, read from its local storage (CASC), never written.

    python -I tools/guard.py tools/nav/casc.py <FileDataID> [out file]     one file's bytes (its size, or saved)

Our own reader, from the format as wowdev.wiki documents it (CASC, BLTE, the encoding and
root files); no other project's code. What it reads: `.build.info` beside the game's
folders (the build of product `wowf`, Forever), that build's configuration (which names the
encoding and root files), the sixteen local index files (`Data/data/*.idx`: an encoded
file's key to its archive and offset), the encoding file (a content key to its encoded key)
and the root file (a FileDataID to all its enUS content keys). A file not in the local storage (the
launcher streams some) is None: nothing is fetched from Blizzard's servers. Encrypted blocks
(none in terrain) are zeros.

The root's and encoding's tables are kept as numpy arrays in
%LOCALAPPDATA%\\wow-companion\\nav\\casc-all-roots-<build key>.npz, so a later start is a fraction of a second.
"""
import hashlib
import os
import struct
import sys
import zlib

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import game  # noqa: E402

HOME = os.path.join(os.environ.get("LOCALAPPDATA", "."), "wow-companion", "nav")
PRODUCT = "wowf"
ENUS = 0x2


def blte(data):
    """A BLTE container's content."""
    if data[:4] != b"BLTE":
        raise ValueError("not BLTE")
    header = struct.unpack(">I", data[4:8])[0]
    if header == 0:
        return _block(data[8:], None)
    count = struct.unpack(">I", b"\0" + data[9:12])[0]
    out, at, table = [], header, 12
    for _ in range(count):
        comp, size = struct.unpack(">II", data[table:table + 8])
        table += 24
        out.append(_block(data[at:at + comp], size))
        at += comp
    return b"".join(out)


def _block(b, size):
    mode = b[:1]
    if mode == b"N":
        return b[1:]
    if mode == b"Z":
        return zlib.decompress(b[1:])
    if mode == b"F":
        return blte(b[1:])
    if mode == b"E":
        return bytes(size or 0)
    raise ValueError("BLTE block mode %r" % mode)


class Storage:
    def __init__(self, root=None):
        """root: the folder holding .build.info and Data (the parent of the game's _forever_)."""
        root = root or os.path.dirname(game.need())
        self.data = os.path.join(root, "Data")
        lines = open(os.path.join(root, ".build.info"), encoding="utf-8").read().splitlines()
        cols = [c.split("!")[0] for c in lines[0].split("|")]
        rows = [dict(zip(cols, line.split("|"))) for line in lines[1:]]
        row = next(r for r in rows if r["Product"] == PRODUCT)
        self.version, self.build_key = row["Version"], row["Build Key"]
        config = {}
        k = self.build_key
        for line in open(os.path.join(self.data, "config", k[:2], k[2:4], k), encoding="utf-8"):
            if " = " in line:
                name, value = line.rstrip("\n").split(" = ", 1)
                config[name] = value.split(" ")
        self.config = config
        self.files = {}
        self._index()
        # The same build can have a different set of installed variants.
        identity = hashlib.sha256(k.encode())
        identity.update(self.ikeys)
        self.input_key = identity.digest()
        cache = os.path.join(HOME, "casc-all-roots-%s.npz" % k)
        if os.path.exists(cache):
            z = np.load(cache)
            self.ckeys, self.ekeys, self.fdids, self.fckeys = z["ckeys"], z["ekeys"], z["fdids"], z["fckeys"]
        else:
            self._encoding(bytes.fromhex(config["encoding"][1]))
            self._root(bytes.fromhex(config["root"][0]))
            os.makedirs(HOME, exist_ok=True)
            np.savez(cache + ".part.npz", ckeys=self.ckeys, ekeys=self.ekeys, fdids=self.fdids, fckeys=self.fckeys)
            os.replace(cache + ".part.npz", cache)

    def _index(self):
        newest = {}
        folder = os.path.join(self.data, "data")
        for name in os.listdir(folder):
            if name.endswith(".idx"):
                bucket, version = name[:2], int(name[2:10], 16)
                if version >= newest.get(bucket, (-1,))[0]:
                    newest[bucket] = (version, name)
        keys, places = [], []
        for _, name in newest.values():
            b = open(os.path.join(folder, name), "rb").read()
            head = struct.unpack("<I", b[:4])[0]
            size_len, offset_len, key_len, offset_bits = struct.unpack("<4B", b[12:16])
            if (size_len, offset_len, key_len) != (4, 5, 9):
                raise ValueError("index layout %r" % ((size_len, offset_len, key_len),))
            start = (8 + head + 15) // 16 * 16
            n = struct.unpack("<I", b[start:start + 4])[0] // 18
            e = np.frombuffer(b, dtype=np.uint8, count=n * 18, offset=start + 8).reshape(n, 18)
            keys.append(e[:, :9])
            high = e[:, 9].astype(np.int64)
            low = (e[:, 10].astype(np.int64) << 24) | (e[:, 11].astype(np.int64) << 16) | (e[:, 12].astype(np.int64) << 8) | e[:, 13]
            where = (high << 32) | low
            size = e[:, 14].astype(np.int64) | (e[:, 15].astype(np.int64) << 8) | (e[:, 16].astype(np.int64) << 16) | (e[:, 17].astype(np.int64) << 24)
            places.append(np.stack([where >> offset_bits, where & ((1 << offset_bits) - 1), size], axis=1))
        keys = np.ascontiguousarray(np.concatenate(keys)).view("V9").ravel()
        places = np.concatenate(places)
        order = np.argsort(keys, kind="stable")
        self.ikeys, self.iplaces = keys[order], places[order]

    def by_ekey(self, ekey):
        """An encoded file's content by its encoded key (16 bytes), None when not stored here."""
        k = np.frombuffer(ekey[:9], dtype="V9")[0]
        i = np.searchsorted(self.ikeys, k)
        if i >= len(self.ikeys) or self.ikeys[i] != k:
            return None
        archive, offset, size = (int(v) for v in self.iplaces[i])
        f = self.files.get(archive)
        if f is None:
            f = self.files[archive] = open(os.path.join(self.data, "data", "data.%03d" % archive), "rb")
        f.seek(offset + 30)
        return blte(f.read(size - 30))

    def _encoding(self, ekey):
        b = self.by_ekey(ekey)
        if b[:2] != b"EN":
            raise ValueError("encoding file")
        _, ck, ek, cpage, epage, cpages, epages, _, espec = struct.unpack(">BBBHHIIBI", b[2:22])
        at = 22 + espec + cpages * 32
        size = cpage * 1024
        ckeys, ekeys = [], []
        for p in range(cpages):
            page = b[at + p * size:at + (p + 1) * size]
            i = 0
            while i + 6 + ck <= size:
                n = page[i]
                if n == 0:
                    break
                ckeys.append(page[i + 6:i + 6 + ck])
                ekeys.append(page[i + 6 + ck:i + 6 + ck + ek])
                i += 6 + ck + ek * n
        ckeys = np.frombuffer(b"".join(ckeys), dtype="V16")
        ekeys = np.frombuffer(b"".join(ekeys), dtype="V16")
        order = np.argsort(ckeys, kind="stable")
        self.ckeys, self.ekeys = ckeys[order], ekeys[order]

    def by_ckey(self, ckey):
        k = np.frombuffer(ckey, dtype="V16")[0]
        i = np.searchsorted(self.ckeys, k)
        if i >= len(self.ckeys) or self.ckeys[i] != k:
            return None
        return self.by_ekey(self.ekeys[i].tobytes())

    def _root(self, ckey):
        b = self.by_ckey(ckey)
        if b[:4] != b"TSFM":
            raise ValueError("root file")
        first, second = struct.unpack("<II", b[4:12])
        if first < 100:  # a header size, then a version
            at, version = first, second
        else:
            at, version = 12, 0
        ids, keys = [], []
        while at < len(b):
            if version >= 2:
                n, locale, f1, f2, f3 = struct.unpack("<IIIIB", b[at:at + 17])
                at += 17
                content = f1 | f2 | (f3 << 17)
            else:
                n, content, locale = struct.unpack("<III", b[at:at + 12])
                at += 12
            deltas = np.frombuffer(b, dtype="<i4", count=n, offset=at).astype(np.int64)
            at += 4 * n
            block = np.cumsum(deltas + 1) - 1
            k = np.frombuffer(b, dtype="V16", count=n, offset=at)
            at += 16 * n
            if not content & 0x10000000:
                at += 8 * n
            if locale & ENUS:
                ids.append(block)
                keys.append(k)
        ids, keys = np.concatenate(ids), np.concatenate(keys)
        order = np.argsort(ids, kind="stable")
        ids, keys = ids[order], keys[order]
        self.fdids, self.fckeys = ids, keys

    def require(self, fdid):
        """A missing geometry file is not an empty obstacle."""
        b = self.read(fdid)
        if not b:
            raise FileNotFoundError("missing local client geometry: FileDataID %d" % fdid)
        return b

    def read(self, fdid):
        """Only one installed content identity can prove the geometry of this FileDataID."""
        i = np.searchsorted(self.fdids, fdid)
        if i >= len(self.fdids) or self.fdids[i] != fdid:
            return None
        if i+1 == len(self.fdids) or self.fdids[i+1] != fdid:
            keys = (self.fckeys[i].tobytes(),)
        else:
            j = np.searchsorted(self.fdids, fdid, side="right")
            keys = {key.tobytes() for key in self.fckeys[i:j]}
        value = None
        for k in keys:
            data = self.by_ckey(k)
            if data is not None:
                if value is not None or hashlib.md5(data).digest() != k:
                    raise ValueError("ambiguous or corrupt local content for %d" % fdid)
                value = data
        return value


def chunks(b):
    """A chunked file's (tag, bytes) in order: the tag as the wiki writes it (MVER, MCNK...)."""
    at, n = 0, len(b)
    while at + 8 <= n:
        size = struct.unpack_from("<I", b, at + 4)[0]
        yield b[at:at + 4][::-1].decode("latin-1"), b[at + 8:at + 8 + size]
        at += 8 + size


if __name__ == "__main__":
    s = Storage()
    data = s.read(int(sys.argv[1]))
    if data is None:
        sys.exit("not in the local storage")
    if len(sys.argv) > 2:
        open(sys.argv[2], "wb").write(data)
    print("%d bytes, %s" % (len(data), data[:4]))
