#!/usr/bin/env python3
"""unpack-tosec.py - unpack every disk of the TOSEC Apple Lisa set
(images/disks/Apple_Lisa_TOSEC_2012_04_23.zip) to build/disks/tosec/, one
DC42 .image per diskette, named from the TOSEC title with the spaces and
brackets taken out, for example
  "Lisa WorkShop (1984)(Apple)(Disk 3 of 9)" -> LisaWorkShop-Disk3of9.image
  "LisaOffice (1984)(Apple)(Disk 1 of 5)"     -> LisaOffice-Disk1of5.image
Prints the names written. Run with python3 -I.

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
"""
import io
import os
import re
import sys
import zipfile

ZIP = sys.argv[1] if len(sys.argv) > 1 else 'images/disks/Apple_Lisa_TOSEC_2012_04_23.zip'
OUT = sys.argv[2] if len(sys.argv) > 2 else 'build/disks/tosec'


def short(title):
    """A short file name from the long title."""
    base = title.split(' (')[0].replace(' ', '')
    m = re.search(r'\(Disk (\d+) of (\d+)\)', title)
    return base + ('-Disk%sof%s' % m.groups() if m else '')


# The set is a zip file with a zip file for every disk.
os.makedirs(OUT, exist_ok=True)
z = zipfile.ZipFile(ZIP)
for n in sorted(z.namelist()):
    if not n.endswith('.zip'):
        continue
    title = os.path.basename(n)[:-4]
    inner = zipfile.ZipFile(io.BytesIO(z.read(n)))
    images = [x for x in inner.namelist() if x.endswith('.image')]
    if not images:
        continue
    name = short(title) + '.image'
    with open(os.path.join(OUT, name), 'wb') as f:
        f.write(inner.read(images[0]))
    print(name)
