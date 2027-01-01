#!/usr/bin/env python3
"""lisafs.py - read and patch files on a Lisa OS 3.x volume (file system
version 0x11, the B-tree catalog) in a lisarun ProFile image.

    scripts/lisafs.py ls IMAGE                  list the catalog
    scripts/lisafs.py get IMAGE NAME OUT        copy a file's bytes out
    scripts/lisafs.py put IMAGE NAME IN         overwrite a file's bytes in place
    scripts/lisafs.py puttext IMAGE NAME IN     put a host text file into a
                                                Workshop .TEXT file in place

The structures follow the Lisa OS source (LISA_OS/OS: VMSTUFF MDDFdb,
sfileio s_entry/smallmap, fsprim hentry, fsdir B-tree records). A lisarun
raw image holds 532-byte blocks in drive order, each a 20-byte tag and 512
data bytes; the OS asks for block L as L with its low 4 bits remapped by
the 9:1 interleave table (OS/source-LDPROF.TEXT).

put and puttext only rewrite data pages of an existing file whose size
fits; they never allocate pages or touch the catalog, so a file to be
replaced must first be made (for example copied in the Workshop's
FILE-MGR) at least as large as the new contents. puttext pads with empty
1024-byte text pages, which the Workshop's text readers skip.

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
"""
import struct
import sys

# Where block L of 16 neighbours is on the drive.
INTER = [0, 5, 10, 15, 4, 9, 14, 3, 8, 13, 2, 7, 12, 1, 6, 11]
BLOCK = 532
TAG = 20


# One volume in an image. The first block with the MDDF, the volume's
# descriptor, is page 0 of the file system.
class Volume:
    def __init__(self, path):
        """Reads the image and finds the file system in it."""
        self.path = path
        self.d = bytearray(open(path, 'rb').read())
        self.nblocks = len(self.d) // BLOCK
        self.base = None
        for L in range(0, 200):           # the MDDF: tag file id 1, abspage 0
            t, x = self.block(L)
            if t[4:6] == b'\x00\x01' and struct.unpack('>H', x[0:2])[0] in (0x0e, 0x0f, 0x11):
                self.base = L
                break
        if self.base is None:
            raise SystemExit('%s: no MDDF found' % path)
        self.parse_mddf()

    # raw access ------------------------------------------------------
    def phys(self, L):
        """The block of the drive that holds logical block L."""
        return (L & ~15) | INTER[L & 15]

    def block(self, L):
        """The tag and the data of a logical block."""
        p = self.phys(L) * BLOCK
        return self.d[p:p + TAG], self.d[p + TAG:p + BLOCK]

    def page(self, P):
        """The same for a page of the file system."""
        return self.block(self.base + P)

    def write_page_data(self, P, data):
        """Puts 512 bytes into a page, and keeps the tag's checksum right."""
        assert len(data) == 512
        p = self.phys(self.base + P) * BLOCK
        self.d[p + TAG:p + BLOCK] = data
        # When bit 7 of tag byte 6 is set, tag byte 11 is a checksum: the
        # XOR of all 532 bytes (tag and data) must be zero, or the ProFile
        # driver reports a checksum error (LISA_OS PROFILEASM, S7/CS_OK).
        if self.d[p + 6] & 0x80:
            x = 0
            for i, b in enumerate(self.d[p:p + BLOCK]):
                if i != 11:
                    x ^= b
            self.d[p + 11] = x

    def save(self):
        """Writes the whole image back."""
        open(self.path, 'wb').write(self.d)

    # MDDF ------------------------------------------------------------
    def parse_mddf(self):
        """Takes the volume descriptor apart. The three little functions read
        the next value of their type, in the order of the Pascal record."""
        m = self.page(0)[1]
        o = [0]

        def I():
            """The next integer, 16 bits."""
            v = struct.unpack('>h', m[o[0]:o[0] + 2])[0]; o[0] += 2; return v

        def L():
            """The next longint, 32 bits."""
            v = struct.unpack('>i', m[o[0]:o[0] + 4])[0]; o[0] += 4; return v

        def S():
            """The next string: a length and room for 32 characters, 34 bytes
            together."""
            n = m[o[0]]; s = bytes(m[o[0] + 1:o[0] + 1 + min(n, 32)]); o[0] += 34; return s
        f = {}
        f['fsversion'] = I(); f['volid'] = (L(), L()); f['volnum'] = I()
        f['volname'] = S(); f['password'] = S()
        for k in ('init_machine_id master_machine_id DT_created DT_copy_created '
                  'DT_copied DT_scavenged copy_thread firstblock lastblock '
                  'lastfspage blockcount').split():
            f[k] = L()
        for k in 'blocksize datasize cluster_size'.split():
            f[k] = I()
        f['MDDFaddr'] = L(); f['MDDFsize'] = I(); f['bitmap_addr'] = L()
        f['bitmap_size'] = L(); f['bitmap_bytes'] = I(); f['bitmap_pages'] = I()
        f['slist_addr'] = L()
        for k in ('slist_packing slist_block_count first_file empty_file maxfiles '
                  'hintsize leader_offset leader_pages flabel_offset unusedi1 '
                  'map_offset map_size filecount').split():
            f[k] = I()
        for k in 'freestart unusedl1 freecount'.split():
            f[k] = L()
        f['rootsnum'] = I(); f['rootmaxentries'] = I()
        self.mddf = f

    # s-files ---------------------------------------------------------
    def sentry(self, sf):
        """The entry of an s-file in the list of all files: where its hint and
        its data are, its size and its version."""
        f = self.mddf
        per = f['slist_packing']
        P = f['slist_addr'] + sf // per
        off = (sf % per) * 14
        x = self.page(P)[1]
        return struct.unpack('>iiih', x[off:off + 14])   # hintaddr fileaddr filesize version

    def set_filesize(self, sf, size):
        """Changes the size in that entry."""
        per = self.mddf['slist_packing']
        P = self.mddf['slist_addr'] + sf // per
        off = (sf % per) * 14
        x = bytearray(self.page(P)[1])
        x[off + 8:off + 12] = struct.pack('>i', size)
        self.write_page_data(P, bytes(x))

    def filemap(self, sf):
        """The data pages of s-file sf, in order (from its small file map)."""
        hint, faddr, fsize, ver = self.sentry(sf)
        x = self.page(hint)[1]
        # The map: the number of pages, and pieces that each have a first page
        # and a length.
        size, maxe, ecount = struct.unpack('>ihh', x[128:136])
        pages = []
        for i in range(ecount):
            a, n = struct.unpack('>ih', x[136 + 6 * i:142 + 6 * i])
            pages.extend(range(a, a + n))
        if len(pages) < size:
            raise SystemExit('s-file %d: the map has %d of %d pages (large map not supported)'
                             % (sf, len(pages), size))
        return pages[:size]

    def read_sfile(self, sf):
        """All the bytes of a file, rounded up to whole pages."""
        return b''.join(bytes(self.page(P)[1]) for P in self.filemap(sf))

    # catalog ---------------------------------------------------------
    def mddf_tail(self):
        """The root and the depth of the catalog, at the end of the
        descriptor."""
        m = self.page(0)[1]
        size = self.mddf['MDDFsize']           # root_page etc. end the record
        root, depth = struct.unpack('>ih', m[size - 12:size - 6])
        return root, depth

    def node(self, P):
        """A catalog B-tree node: four pages chained by their tags' forward links."""
        n = bytearray(self.page(P)[1]); q = P
        for _ in range(3):
            q = int.from_bytes(self.page(q)[0][14:17], 'big')
            n += self.page(q)[1]
        nd = bytes(n)
        # The end of the node has the number of records, the neighbours and
        # the kind, and before it the offsets of the records, from back to
        # front.
        nkeys, prior, nxt, kind, ck = struct.unpack('>hiiBB', nd[-12:])
        offs = struct.unpack('>%dh' % (nkeys + 1), nd[-12 - 2 * (nkeys + 1):-12])[::-1]
        return kind, [nd[offs[k]:offs[k + 1]] for k in range(nkeys)]

    def catalog(self):
        """All entries of the catalog in the order of the tree."""
        root, depth = self.mddf_tail()
        out = []

        def walk(P, level):
            """Goes through a node and everything below it."""
            if level > 16:
                raise SystemExit('catalog deeper than 16 levels')
            kind, recs = self.node(P)
            for r in recs:
                if kind == 1:                       # nonleaf: child page, then key
                    walk(struct.unpack('>i', r[0:4])[0], level + 1)
                    continue
                if len(r) < 40:
                    continue
                # A leaf: the name, the directory it belongs to, and for files
                # the number, the dates and the sizes.
                rec = {'name': r[3:35].split(b'\0')[0].decode('latin1'),
                       'parent': struct.unpack('>h', r[1:3])[0], 'type': r[36]}
                if rec['type'] == 3:
                    rec['sfile'] = struct.unpack('>h', r[38:40])[0]
                    rec['dtc'], rec['dtm'], rec['size'], rec['phys'] = struct.unpack('>IIii', r[40:56])
                out.append(rec)
        walk(root, 0)
        return out

    def find(self, name):
        """The entry of a file by name; capitals do not matter."""
        for r in self.catalog():
            if r['type'] == 3 and r['name'].lower() == name.lower():
                return r
        raise SystemExit('%s: no file %s' % (self.path, name))


def text_pages(src):
    """Encode host text (LF lines) as Workshop .TEXT: a 1024-byte header
    page of zeros, then 1024-byte pages of whole CR-ended lines padded with
    NULs; leading spaces become DLE (16) and 32+count."""
    body = []
    cur = bytearray()
    for line in src.replace(b'\r\n', b'\n').split(b'\n'):
        n = len(line) - len(line.lstrip(b' '))
        enc = bytearray()
        if n > 1:
            enc += bytes([16, 32 + min(n, 223)]); line = line[min(n, 223):]
        enc += line + b'\r'
        if len(enc) > 1023:
            raise SystemExit('line too long: %r' % line[:40])
        if len(cur) + len(enc) > 1023:      # keep a NUL at the end of each page
            body.append(bytes(cur) + bytes(1024 - len(cur))); cur = bytearray()
        cur += enc
    if cur:
        body.append(bytes(cur) + bytes(1024 - len(cur)))
    return bytes(1024) + b''.join(body)


def main(argv):
    """The command line."""
    if len(argv) < 3:
        print(__doc__); return 2
    cmd, img = argv[1], argv[2]
    v = Volume(img)
    if cmd == 'ls':
        for r in sorted(v.catalog(), key=lambda r: r['name'].lower()):
            if r['type'] == 3:
                print('%-32s %6d %8d %8d' % (r['name'], r['sfile'], r['size'], r['phys']))
            else:
                print('%-32s  (entry type %d)' % (r['name'], r['type']))
    elif cmd == 'get':
        r = v.find(argv[3])
        open(argv[4], 'wb').write(v.read_sfile(r['sfile'])[:r['size']])
    elif cmd in ('put', 'puttext'):
        r = v.find(argv[3])
        data = open(argv[4], 'rb').read()
        if cmd == 'puttext':
            old = v.read_sfile(r['sfile'])
            hdr = old[:1024]          # keep the editor's header page
            data = hdr + text_pages(data)[1024:]
        # The file cannot grow, so that the new contents have to fit.
        pages = v.filemap(r['sfile'])
        room = min(len(pages) * 512, r['size'])
        if len(data) > room:
            raise SystemExit('%s: %d bytes do not fit in %s (%d bytes)'
                             % (argv[4], len(data), r['name'], room))
        data = data + bytes(room - len(data))
        for i, P in enumerate(pages[:room // 512]):
            v.write_page_data(P, data[i * 512:(i + 1) * 512])
        if cmd == 'puttext':
            # The Workshop's text readers (the Pascal compiler among them)
            # read every page up to the logical end of file, and an all-NUL
            # page is an error to them, so set the s-file's LEOF (the
            # s-list entry's filesize) to the end of the last text page.
            # The catalog entry keeps the old size.
            v.set_filesize(r['sfile'], len(hdr + text_pages(open(argv[4], 'rb').read())[1024:]))
        v.save()
        print('%s: %d of %d bytes used' % (r['name'], len(data.rstrip(b'\0')), room))
    else:
        print(__doc__); return 2
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
