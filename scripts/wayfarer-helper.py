#!/usr/bin/env python3
"""wayfarer-helper.py - the host side of Wayfarer, the Lisa's web browser.

    python3 scripts/wayfarer-helper.py [--port 8023] [--bind 127.0.0.1]
                                       [--cps 1200] [--log FILE]

A 68000 at 5 MHz cannot do TLS or run a modern web page's scripts, so, as
vintage-computer web proxies do today, this helper does the fetching. It
listens on a TCP port; on the Lisa, Wayfarer dials it through lisarun's
modem (`lisarun --port-b modem`, then ATDT 127.0.0.1:8023) or reaches it on a
cable (`--port-b tcp:127.0.0.1:8023`). For each page it:

  - fetches it over HTTP or HTTPS (Python's own TLS), following redirects;
  - keeps the readable part (the <main> or <article> when there is one) and
    turns it into styled text, line and paragraph breaks, indents, rules and
    numbered links, in plain ASCII;
  - fetches the pictures, scales them for the Lisa's tall pixels (a Lisa
    pixel is half as tall again as it is wide), dithers them to one bit
    (Floyd-Steinberg) and sends them row by row, as long as they fit in the
    28K the Lisa keeps for pictures. Pictures need Pillow
    (`pip3 install pillow`); without it their alt text is shown instead.

Words typed that are not an address are a search (DuckDuckGo's HTML page,
whose results link straight to the sites found). The helper keeps the
history, so the Lisa only says LINK 12 or BACK.

The protocol (lines; the Lisa ends its lines with CR, the helper with LF;
ASCII 32-126 only):

  Lisa to helper
    HELLO            (or a dial string such as ATDT...) answered by the greeting
    OPT w=544 img=1 bits=28000   picture width, pictures on or off, room
    GET text         an address or words to search for
    LINK n           follow link n of the page shown
    BACK, RELOAD, HOME, STOP, BYE

  helper to Lisa (the first character says what the line is)
    *WAYFARER 1      the greeting, when the call starts
    b<url>           a new page begins        t<title>  its title
    s<n>             the style: 1 bold, 2 italic, 4 big heading, 8 heading,
                     16 typewriter
    a<n>             the link the next text belongs to (0: none)
    x<text>          words, laid out and wrapped by the Lisa
    n  p             a line break, a paragraph break
    q<n>             the indent level (lists, quotations)
    r                a rule across the page
    i<w>,<h>         a picture, w x h pixels, then h lines, one a row:
                     '-' a white row, '!' the row above again, else the row's
                     bytes six bits a character, character 48 + value, from
                     the high bits; trailing zero bits may be left out
    m<text>          a message for the Lisa's status line
    e<text>          the end of the page, and a summary

Bytes go out at about --cps characters a second (9600 baud is 960), so that
STOP takes effect at once rather than after a buffer's worth.

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
"""
import argparse
import base64
import html
import html.parser
import io
import re
import json
import os
import select
import shutil
import socket
import subprocess
import tempfile
import sys
import threading
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request

try:
    from PIL import Image, ImageOps
except ImportError:          # pictures become their alt text
    Image = None

VERSION = 1
PAGE_W = 544                 # the widest picture, in Lisa pixels
TEXT_BUDGET = 10500          # characters of text (the Lisa keeps 12,000)
ITEM_BUDGET = 700            # style and link changes plus lines, roughly (the Lisa keeps 1,000)
PIC_BUDGET = 28000           # bytes of picture (the Lisa's own room)
SMALL_W = 320                # pictures at a real Lisa's speed: smaller, and fewer bytes
SMALL_BUDGET = 12000
VIDEO_W = (224, 448)         # the video screen's width: small, large (turbo)
VIDEO_FPS = 12               # frames taken from the video a second (most are skipped)
MAX_FETCH = 3 * 1024 * 1024  # bytes of a page or picture that are read at most
MAX_PICS = 12                           # pictures on a page
USER_AGENT = 'Mozilla/5.0 (compatible; Wayfarer/1.0; Apple Lisa via wayfarer-helper)'
SEARCH = 'https://html.duckduckgo.com/html/?q='

# The styles are bits, so that text can be bold and italic at once.
BOLD, ITALIC, HEAD1, HEAD2, MONO = 1, 2, 4, 8, 16

# The page that the Lisa shows first. It is made here and not fetched.
HOME_PAGE = """<html><head><title>Wayfarer home</title></head><body>
<h1>Wayfarer</h1>
<p>Type an address in the Go To box, or words to search for, and press Return.
Pages come through the helper on the Mac, a little at a time at 9600 baud.</p>
<h2>Pages that suit a Lisa</h2>
<ul>
<li><a href="https://en.wikipedia.org/wiki/Apple_Lisa">Apple Lisa</a> on Wikipedia</li>
<li><a href="https://text.npr.org/">NPR</a>, text only</li>
<li><a href="https://lite.cnn.com/">CNN Lite</a></li>
<li><a href="https://news.ycombinator.com/">Hacker News</a></li>
<li><a href="https://68k.news/">68k.news</a>, headlines for old computers</li>
<li><a href="https://html.duckduckgo.com/html/">DuckDuckGo</a>, the search the Go To box uses</li>
</ul>
<p>Browse &gt; Show Pictures turns pictures off for faster pages.</p>
</body></html>"""

# Characters outside ASCII that have a good replacement. All others lose their
# accents or become a question mark.
ASCII_MAP = {
    '‘': "'", '’': "'", '‚': "'", '‛': "'", '′': "'",
    '“': '"', '”': '"', '„': '"', '″': '"', '«': '"', '»': '"',
    '–': '-', '—': '--', '―': '--', '−': '-', '‐': '-', '‑': '-',
    '…': '...', '•': '*', '·': '*', '●': '*', '‣': '*',
    ' ': ' ', ' ': ' ', ' ': ' ', ' ': ' ', ' ': ' ', ' ': ' ',
    '​': '', '‌': '', '‍': '', '﻿': '', '­': '',
    '©': '(c)', '®': '(R)', '™': '(TM)', '°': ' deg', '×': 'x',
    '½': '1/2', '¼': '1/4', '¾': '3/4', '←': '<-', '→': '->',
    'æ': 'ae', 'Æ': 'AE', 'ß': 'ss', 'ø': 'o', 'Ø': 'O',
    'œ': 'oe', 'Œ': 'OE', '£': 'L', '€': 'EUR', '¥': 'Y',
    '¿': '?', '¡': '!',
}


def to_ascii(s):
    """The text in printable ASCII: accents dropped, quotes and dashes made plain"""
    out = []
    for ch in s:
        o = ord(ch)
        if 32 <= o < 127:
            out.append(ch)
        elif ch in ASCII_MAP:
            out.append(ASCII_MAP[ch])
        elif ch in '\t\n\r':
            out.append(' ')
        else:
            # Take the character apart into a letter and its accents, and keep
            # what is ASCII.
            d = unicodedata.normalize('NFKD', ch)
            d = ''.join(c for c in d if 32 <= ord(c) < 127)
            out.append(d if d else ('?' if unicodedata.category(ch)[0] in 'LNS' else ''))
    return ''.join(out)


def encode_row(row):
    """One picture row (bytes) as the protocol's six-bit characters"""
    if not any(row):
        return '-'
    # Three bytes become four characters. Fill the row up to a multiple of
    # three, and leave zeros at the end away.
    b = bytes(row) + b'\0' * (-len(row) % 3)
    chars = []
    for i in range(0, len(b), 3):
        n = (b[i] << 16) | (b[i + 1] << 8) | b[i + 2]
        chars.extend(chr(48 + ((n >> s) & 63)) for s in (18, 12, 6, 0))
    return ''.join(chars).rstrip('0') or '-'


def decode_row(s, rb):
    """The Lisa's decoding, for the tests"""
    if s == '-':
        return bytes(rb)
    vals = [ord(c) - 48 for c in s]
    vals += [0] * (-len(vals) % 4)
    out = bytearray()
    for i in range(0, len(vals), 4):
        n = (vals[i] << 18) | (vals[i + 1] << 12) | (vals[i + 2] << 6) | vals[i + 3]
        out += bytes([(n >> 16) & 255, (n >> 8) & 255, n & 255])
    return bytes(out[:rb]) + bytes(max(0, rb - len(out)))


def picture_lines(data, max_w, room):
    """A picture as protocol lines (i<w>,<h> then its rows), or None if it
    cannot be read or does not fit in room bytes. Returns (lines, bytes used)."""
    if Image is None:
        return None, 0
    try:
        im = Image.open(io.BytesIO(data))
        im.seek(0)
        im.load()
    except Exception:
        return None, 0    # not a picture, or a kind that Pillow does not know
    # Put transparent pictures on white paper.
    if im.mode in ('RGBA', 'LA', 'PA') or (im.mode == 'P' and 'transparency' in im.info):
        im = im.convert('RGBA')
        bg = Image.new('RGBA', im.size, (255, 255, 255, 255))
        im = Image.alpha_composite(bg, im)
    im = im.convert('L')
    w0, h0 = im.size
    if w0 < 24 or h0 < 16:
        return None, 0                      # icons and tracking pixels
    # No wider than the page and no taller than 300 rows.
    w = min(w0, max_w)
    h = max(1, round(h0 * w / w0 * 2 / 3))  # Lisa pixels are 1.5 times as tall as wide
    if h > 300:
        w = max(1, round(w * 300 / h))
        h = 300

    def size(w, h):
        """The bytes a picture takes on the Lisa: whole words in each row."""
        return ((w + 15) // 16) * 2 * h
    # Make it smaller until it fits.
    while size(w, h) > room and w > 48:
        w = int(w * 0.85)
        h = max(1, round(h0 * w / w0 * 2 / 3))
    if size(w, h) > room or w < 48:
        return None, 0
    # Scale it, use the full range from black to white, and turn it into dots.
    im = im.resize((w, h), Image.LANCZOS)
    im = ImageOps.autocontrast(im, cutoff=1)
    bw = im.convert('1')                    # Floyd-Steinberg; 0 is black
    rb = ((w + 15) // 16) * 2
    px = bw.load()
    lines = ['i%d,%d' % (w, h)]
    prev = None
    for y in range(h):
        row = bytearray(rb)
        for x in range(w):
            if px[x, y] == 0:               # black: a 1 bit in QuickDraw
                row[x >> 3] |= 0x80 >> (x & 7)
        # A row like the one above costs a single character.
        if row == prev:
            lines.append('!')
        else:
            lines.append(encode_row(row))
        prev = row
    return lines, size(w, h)


class PageWriter:
    """Builds the protocol lines of one page from parsed HTML"""

    def __init__(self, base_url):
        self.base = base_url
        self.lines = []
        self.links = []             # link n is self.links[n - 1]
        self.pictures = []          # (index into lines, absolute src, alt)
        self.style = 0
        self.link = 0
        self.sent_style = 0
        self.sent_link = 0
        self.indent = 0
        self.sent_indent = 0
        self.pending = ''           # 'n' or 'p' waiting for the next text
        self.at_start = True        # nothing on the current line yet
        self.chars = 0
        self.items = 0
        self.full = False
        self.title = ''
        self.space = False          # a space waits for the next words

    def add_link(self, href):
        """Notes the address of a link, made complete with the page's own, and
        gives its number."""
        url = urllib.parse.urljoin(self.base, href.strip())
        url = unwrap_redirect(url)
        self.links.append(url)
        return len(self.links)

    def brk(self, kind):
        """A line break 'n' or paragraph break 'p', sent before the next text"""
        self.space = False
        if kind == 'p' or (kind == 'n' and not self.at_start):
            if self.pending != 'p':
                self.pending = kind
        elif kind == 'n' and self.pending == '':
            self.pending = ''
        self.at_start = True

    def hard_break(self):
        """A line break that was asked for, which is sent even on an empty
        line."""
        self.space = False
        self.flush_break()
        self.emit('n')
        self.at_start = True

    def flush_break(self):
        """Sends the break that is waiting, and a change of the indent."""
        if self.pending and self.lines:
            self.emit(self.pending)
            self.items += 1
        self.pending = ''
        if self.indent != self.sent_indent:
            self.emit('q%d' % self.indent)
            self.sent_indent = self.indent

    def emit(self, line):
        """Adds a line of the protocol."""
        self.lines.append(line)

    def text(self, s, pre=False):
        """Adds words. Outside of preformatted text all spaces together count
        as one, and none begins a line."""
        if self.full:
            return
        s = to_ascii(s)
        if not pre:
            s = re.sub(r' +', ' ', s)
            if self.at_start:
                s = s.lstrip(' ')
            elif self.space and not s.startswith(' '):
                s = ' ' + s
            self.space = False
            if s.endswith(' ') and len(s) > 1 or s == ' ':
                # a trailing space waits: it is dropped at a line break
                s = s[:-1]
                self.space = not self.at_start or bool(s)
        if not s:
            return
        # Send what has to come before the words: breaks, and changes of style
        # and link.
        self.flush_break()
        if s.startswith(' ') and not pre and (self.style != self.sent_style or self.link != self.sent_link):
            # the space between words goes with the words before, not into a link
            self.emit('x ')
            s = s[1:]
        if self.style != self.sent_style:
            self.emit('s%d' % self.style)
            self.sent_style = self.style
            self.items += 1
        if self.link != self.sent_link:
            self.emit('a%d' % self.link)
            self.sent_link = self.link
            self.items += 1
        # Stop when the page has as much as the Lisa can keep.
        if self.chars + len(s) > TEXT_BUDGET or self.items > ITEM_BUDGET:
            s = s[:max(0, TEXT_BUDGET - self.chars)]
            self.full = True
        self.chars += len(s)
        self.items += 1 + len(s) // 70
        # Long texts go in pieces of 200 characters, cut at a space if
        # possible.
        while s:
            cut = s if len(s) <= 200 else s[:200]
            if len(s) > 200:
                sp = cut.rfind(' ')
                if sp > 100:
                    cut = s[:sp + 1]
            self.emit('x' + cut)
            s = s[len(cut):]
        self.at_start = False
        # Say at the end of the page that something is missing.
        if self.full:
            self.style = self.link = 0
            self.pending = 'p'
            self.flush_break()
            self.emit('s0')
            self.emit('a0')
            self.emit('x[The rest of this page is too long for the Lisa.]')

    def rule(self):
        """A line across the page."""
        if self.full:
            return
        self.pending = ''
        self.emit('r')
        self.items += 1
        self.at_start = True

    def picture(self, src, alt):
        """Keeps a place for a picture, which is fetched later."""
        if self.full:
            return
        self.flush_break()
        self.pictures.append((len(self.lines), src, alt, self.link))
        self.emit(None)             # filled in later
        self.at_start = True


def unwrap_redirect(url):
    """DuckDuckGo's result links go through /l/?uddg=: go straight there"""
    p = urllib.parse.urlparse(url)
    if p.netloc.endswith('duckduckgo.com') and p.path.startswith('/l/'):
        q = urllib.parse.parse_qs(p.query)
        if 'uddg' in q:
            return q['uddg'][0]
    return url


class Simplifier(html.parser.HTMLParser):
    """HTML to a PageWriter. Pass 1 (find_main) decides whether to keep only
    the <main> or <article>; pass 2 writes."""
    # Elements whose contents are never shown.
    SKIP = {'script', 'style', 'noscript', 'template', 'svg', 'iframe', 'object',
            'canvas', 'select', 'textarea', 'head', 'math', 'video', 'audio'}
    # Elements that begin on a line of their own.
    BLOCK = {'p', 'div', 'section', 'article', 'main', 'header', 'footer', 'nav', 'aside',
             'figure', 'figcaption', 'form', 'fieldset', 'address', 'center', 'details',
             'summary', 'dl', 'table', 'caption', 'tbody', 'thead', 'tfoot'}
    # Elements without an end tag.
    VOID = {'br', 'hr', 'img', 'input', 'meta', 'link', 'area', 'base', 'col', 'embed',
            'source', 'track', 'wbr', 'param'}

    def __init__(self, writer, only=None):
        super().__init__(convert_charrefs=True)
        self.w = writer
        self.only = only            # 'main' or 'article': keep only inside it
        self.only_depth = 0
        self.skip = 0
        self.pre = 0
        self.styles = []            # (tag, style before)
        self.links = []             # (link before)
        self.lists = []             # ['ul'/'ol', counter]
        self.in_title = False
        self.title = ''
        self.stack = []

    def keeping(self):
        """Whether this place belongs to the part of the page that is kept."""
        return self.only is None or self.only_depth > 0

    def handle_starttag(self, tag, attrs):
        """An opening tag: change the style, the link or the indent, or break
        the line."""
        a = dict(attrs)
        if tag == 'title':
            # the page's title, not an SVG's
            self.in_title = not self.title and 'svg' not in self.stack and 'body' not in self.stack
            return
        # Remember what is open, to find the end again.
        if tag not in self.VOID:
            self.stack.append(tag)
        if self.skip:
            if tag in self.SKIP and tag not in self.VOID:
                self.skip += 1
            return
        if tag in self.SKIP:
            self.skip = 1
            return
        # Leave out what a browser would not show either.
        if a.get('hidden') is not None or a.get('aria-hidden') == 'true' or \
                'display:none' in a.get('style', '').replace(' ', ''):
            if tag not in self.VOID:
                self.skip = 1
                self.skip_tag = tag
            return
        if self.only and tag == self.only:
            self.only_depth += 1
        if not self.keeping():
            return
        w = self.w
        # A style is kept with the one before it, which comes back at the end
        # tag.
        if tag in ('h1', 'h2', 'h3', 'h4', 'h5', 'h6'):
            w.brk('p')
            self.styles.append((tag, w.style))
            w.style = HEAD1 if tag == 'h1' else HEAD2 if tag == 'h2' else BOLD
        elif tag in ('b', 'strong'):
            self.styles.append((tag, w.style)); w.style |= BOLD
        elif tag in ('i', 'em', 'cite', 'var', 'dfn'):
            self.styles.append((tag, w.style)); w.style |= ITALIC
        elif tag in ('code', 'tt', 'kbd', 'samp'):
            self.styles.append((tag, w.style)); w.style |= MONO
        elif tag == 'pre':
            w.brk('p')
            self.styles.append((tag, w.style)); w.style |= MONO
            self.pre += 1
        # A link, but not one to a script, to mail or to a place on the same
        # page.
        elif tag == 'a' and a.get('href') and not a['href'].startswith(('javascript:', 'mailto:', '#')):
            self.links.append(w.link)
            w.link = w.add_link(a['href'])
        elif tag == 'a':
            self.links.append(w.link)
        elif tag == 'br':
            w.hard_break()
        elif tag == 'hr':
            w.rule()
        elif tag == 'img':
            # Some pages keep the picture's address in other attributes until
            # it is wanted.
            src = a.get('src') or a.get('data-src') or ''
            if not src and a.get('srcset'):
                src = a['srcset'].split(',')[0].split()[0]
            alt = a.get('alt', '')
            if src:
                w.picture(urllib.parse.urljoin(w.base, src), alt)
            elif alt:
                w.text('[%s] ' % alt)
        # Lists: the depth is the indent.
        elif tag in ('ul', 'ol', 'menu'):
            w.brk('n' if self.lists else 'p')
            self.lists.append([tag, 0])
            w.indent = min(len(self.lists), 6)
        elif tag == 'li':
            w.brk('n')
            if self.lists:
                self.lists[-1][1] += 1
                bullet = '%d. ' % self.lists[-1][1] if self.lists[-1][0] == 'ol' else '* '
            else:
                bullet = '* '
            w.text(bullet)
        elif tag == 'blockquote':
            w.brk('p')
            self.lists.append(['bq', 0])
            w.indent = min(len(self.lists), 6)
        elif tag in ('dd',):
            w.brk('n')
            w.indent = min(len(self.lists) + 1, 6)
        elif tag in ('dt',):
            w.brk('n')
            w.indent = min(len(self.lists), 6)
        elif tag == 'tr':
            w.brk('n')
        elif tag in ('td', 'th'):
            if not w.at_start:
                w.text('  ')
            if tag == 'th':
                self.styles.append((tag, w.style)); w.style |= BOLD
        # A field to fill in can only be shown.
        elif tag == 'input' and a.get('type', 'text') in ('text', 'search'):
            w.text('[%s] ' % (a.get('placeholder') or a.get('name') or 'text'))
        elif tag in self.BLOCK:
            w.brk('p' if tag in ('p', 'figure', 'table', 'section', 'article') else 'n')

    def handle_endtag(self, tag):
        """A closing tag: take back what the opening tag did."""
        if tag == 'title':
            self.in_title = False
            return
        if tag in self.VOID:
            return
        # pop to the matching tag, for pages that leave tags open
        if tag in self.stack:
            while self.stack and self.stack[-1] != tag:
                self.handle_endtag(self.stack[-1])
            self.stack.pop()
        else:
            return
        if self.skip:
            if tag in self.SKIP or tag == getattr(self, 'skip_tag', None):
                self.skip -= 1
            return
        if self.only and tag == self.only:
            self.only_depth -= 1
            if self.only_depth == 0:
                self.w.brk('p')
                return
        if not self.keeping():
            return
        w = self.w
        if self.styles and self.styles[-1][0] == tag:
            t, before = self.styles.pop()
            w.style = before
            if tag == 'pre':
                self.pre -= 1
        if tag in ('h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'pre'):
            w.brk('p')
        elif tag == 'a' and self.links:
            w.link = self.links.pop()
        elif tag in ('ul', 'ol', 'menu', 'blockquote'):
            if self.lists:
                self.lists.pop()
            w.indent = min(len(self.lists), 6)
            w.brk('p' if not self.lists else 'n')
        elif tag in ('dd', 'dt'):
            w.indent = min(len(self.lists), 6)
        elif tag in self.BLOCK:
            w.brk('p' if tag in ('p', 'figure', 'table', 'section', 'article') else 'n')

    def handle_data(self, data):
        """The text between the tags."""
        if self.in_title:
            self.title += data
            return
        if self.skip or not self.keeping():
            return
        if self.pre:
            # Preformatted text keeps its lines and spaces.
            parts = data.replace('\t', '        ').replace('\r', '').split('\n')
            for i, part in enumerate(parts):
                if i:
                    self.w.hard_break()
                if part:
                    self.w.text(part, pre=True)
        else:
            self.w.text(data.replace('\n', ' '))


class MainFinder(html.parser.HTMLParser):
    """Is there a <main> or <article> with most of the text?"""

    def __init__(self):
        """Counts how much text there is, on the whole and inside the two
        elements."""
        super().__init__(convert_charrefs=True)
        self.depth = {'main': 0, 'article': 0}
        self.count = {'main': 0, 'article': 0, 'all': 0}
        self.skip = 0

    def handle_starttag(self, tag, attrs):
        """Enters an element."""
        if tag in ('script', 'style', 'noscript', 'template'):
            self.skip += 1
        if tag in self.depth:
            self.depth[tag] += 1

    def handle_endtag(self, tag):
        """Leaves an element."""
        if tag in ('script', 'style', 'noscript', 'template') and self.skip:
            self.skip -= 1
        if tag in self.depth and self.depth[tag]:
            self.depth[tag] -= 1

    def handle_data(self, data):
        """Counts the text for every element it is in."""
        if self.skip:
            return
        n = len(data.strip())
        self.count['all'] += n
        for t in self.depth:
            if self.depth[t]:
                self.count[t] += n


def simplify(html_text, base_url):
    """The page as a PageWriter, pictures not yet fetched"""
    f = MainFinder()
    try:
        f.feed(html_text)
        f.close()
    except Exception:
        pass
    # Keep only such a part when it holds a fair share of the page.
    only = None
    for t in ('main', 'article'):
        if f.count[t] > 200 and f.count[t] > 0.3 * f.count['all']:
            only = t
            break
    w = PageWriter(base_url)
    p = Simplifier(w, only)
    try:
        p.feed(html_text)
        p.close()
    except Exception:
        pass
    w.title = to_ascii(re.sub(r'\s+', ' ', p.title)).strip()[:80]
    return w


def fetch(url, limit=MAX_FETCH):
    """(final url, content type, bytes)"""
    # The data can also be in the address itself.
    if url.startswith('data:'):
        head, _, body = url.partition(',')
        data = base64.b64decode(body) if ';base64' in head else urllib.parse.unquote_to_bytes(body)
        return url, head[5:].split(';')[0], data, None
    req = urllib.request.Request(url, headers={
        'User-Agent': USER_AGENT,
        'Accept': 'text/html,application/xhtml+xml,text/plain;q=0.9,image/*;q=0.8,*/*;q=0.5',
        'Accept-Language': 'en',
    })
    # Read one byte more than allowed, so that a page that is too long can be
    # told.
    with urllib.request.urlopen(req, timeout=25) as r:
        data = r.read(limit + 1)
        return r.geturl(), r.headers.get_content_type(), data, r.headers.get_content_charset()


def decode_text(data, charset):
    """The bytes as text. When the server does not name the character set, the
    page itself may."""
    if not charset:
        m = re.search(rb'<meta[^>]+charset=["\']?([A-Za-z0-9_-]+)', data[:4096], re.I)
        charset = m.group(1).decode() if m else 'utf-8'
    try:
        return data.decode(charset, errors='replace')
    except LookupError:
        return data.decode('utf-8', errors='replace')


def address_to_url(text):
    """Turns what was typed into an address: a video search, a full address, a
    name with a dot, a numeric address, or else words to search for."""
    t = text.strip()
    m = re.match(r'^(yt|youtube)(:\s*|\s+)(\S.*)$', t, re.I)
    if m and not re.match(r'^youtube\.', t, re.I):
        return 'yt:' + m.group(3)
    if re.match(r'^[a-zA-Z][a-zA-Z0-9+.-]*://', t):
        return t
    if ' ' not in t and re.match(r'^[^\s/]+\.[a-zA-Z]{2,}(:\d+)?(/.*)?$', t):
        return 'https://' + t
    if re.match(r'^(localhost|\d+\.\d+\.\d+\.\d+)(:\d+)?(/.*)?$', t):
        return 'http://' + t
    return SEARCH + urllib.parse.quote_plus(t)


class Session:
    """One call from a Lisa"""

    def __init__(self, conn, args, log):
        """Starts with an empty history and the options that the Lisa has
        until it sends its own."""
        self.conn = conn
        self.args = args
        self.log = log
        self.history = []           # urls, the last the page shown
        self.links = []
        self.width = PAGE_W
        self.images = True
        self.bits = PIC_BUDGET
        self.big = bool(getattr(args, 'turbo', False))
        self.video = None           # (url, w, h, info) of the video page shown
        self.inbuf = b''
        self.sent = 0
        self.t0 = time.time()
        self.stopped = False
        self.closed = False

    # -------------------------------------------------- sending, paced
    def send_line(self, line):
        """Sends a line, not faster than the serial port can carry it."""
        data = (line + '\n').encode('ascii', 'replace')
        self.conn.sendall(data)
        self.sent += len(data)
        # How far ahead of the serial line this is, in seconds. Half a second
        # is allowed.
        cps = self.args.cps
        if cps > 0:
            ahead = self.sent / cps - (time.time() - self.t0)
            if ahead > 0.5:
                time.sleep(ahead - 0.5)
            elif ahead < -1:                    # idle a while: start the clock again
                self.t0 = time.time()
                self.sent = len(data)
        # STOP can have come in the meantime.
        self.poll_stop()
        if self.stopped:
            raise StopPage()

    def poll_stop(self):
        """Read what the Lisa sent meanwhile; a STOP ends the page"""
        while True:
            r, _, _ = select.select([self.conn], [], [], 0)
            if not r:
                return
            d = self.conn.recv(1024)
            if not d:
                self.closed = True
                self.stopped = True
                return
            self.inbuf += d
            if re.search(rb'(^|[\r\n])STOP[\r\n]', self.inbuf):
                self.stopped = True
                self.inbuf = re.sub(rb'^.*STOP[\r\n]', b'', self.inbuf, flags=re.S)
                return

    def message(self, text):
        """Shows a text in the Lisa's status line."""
        self.send_line('m' + to_ascii(text)[:100])

    # -------------------------------------------------- the commands
    def run(self):
        """Greets the Lisa and carries out its commands until the call
        ends."""
        self.send_line('*WAYFARER %d' % VERSION)
        while not self.closed:
            line = self.read_line()
            if line is None:
                break
            self.log('< ' + line)
            try:
                self.command(line)
            except StopPage:
                self.stopped = False
                if not self.closed:
                    self.send_line('eStopped.')
            except (BrokenPipeError, ConnectionResetError):
                break

    def read_line(self):
        """The next line from the Lisa that is not empty, or None when it has
        hung up."""
        while True:
            m = re.search(rb'[\r\n]', self.inbuf)
            if m:
                line = self.inbuf[:m.start()]
                self.inbuf = self.inbuf[m.end():]
                s = line.decode('latin-1').strip()
                if s:
                    return s
                continue
            try:
                d = self.conn.recv(1024)
            except OSError:
                return None
            if not d:
                return None
            self.inbuf += d

    def command(self, line):
        """Carries out one command."""
        word, _, rest = line.partition(' ')
        word = word.upper()
        if word == 'HELLO' or word.startswith('AT'):
            self.send_line('*WAYFARER %d' % VERSION)
        # The Lisa's options: the width, whether it wants pictures, its memory
        # for them, and large ones.
        elif word == 'OPT':
            for kv in rest.split():
                k, _, v = kv.partition('=')
                if k == 'w' and v.isdigit():
                    self.width = max(48, min(PAGE_W, int(v)))
                elif k == 'img':
                    self.images = v != '0'
                elif k == 'bits' and v.isdigit():
                    self.bits = min(PIC_BUDGET, int(v))
                elif k == 'big':
                    self.big = v != '0'
        elif word == 'GET':
            if rest.strip():
                self.show(address_to_url(rest))
        # A link can also be the Play link of a video.
        elif word == 'LINK':
            n = int(rest) if rest.strip().isdigit() else 0
            if 1 <= n <= len(self.links):
                target = self.links[n - 1]
                if target.startswith('play:'):
                    self.play(target[5:])
                else:
                    self.show(target)
            else:
                self.message('There is no link %s on this page.' % rest.strip())
        # The history ends with the page shown. Showing a page puts it there
        # again.
        elif word == 'BACK':
            if len(self.history) >= 2:
                self.history.pop()
                self.show(self.history.pop())
            else:
                self.message('There is no page to go back to.')
        elif word == 'RELOAD':
            if self.history:
                self.show(self.history.pop())
        elif word == 'HOME':
            self.show('about:home')
        elif word in ('STOP', 'K'):
            pass                    # a stop or a frame's acknowledgement after the fact
        elif word == 'BYE':
            self.closed = True
        else:
            self.message('The helper does not know %s.' % word[:20])

    # -------------------------------------------------- a page
    def show(self, url):
        """Gets the page behind an address and sends it."""
        if url.startswith(('yt:', 'youtube:')) or is_youtube(url) or is_video_file(url):
            return self.video_page(url)
        self.message('Fetching %s' % url)
        try:
            if url == 'about:home':
                final, ctype, data, charset = url, 'text/html', HOME_PAGE.encode(), 'utf-8'
            else:
                final, ctype, data, charset = fetch(url)
        except urllib.error.HTTPError as e:
            # an error page still has something to show
            try:
                data = e.read(MAX_FETCH)
            except Exception:
                data = b''
            if not data:
                return self.error_page(url, 'The server answered %d %s.' % (e.code, e.reason))
            final, ctype, charset = url, e.headers.get_content_type(), e.headers.get_content_charset()
        except Exception as e:
            return self.error_page(url, 'Cannot fetch the page: %s' % (getattr(e, 'reason', None) or e))
        # What the server led to is kept, so that Back does not go through the
        # redirection again.
        self.history.append(final if final != url and not url.startswith('about:') else url)
        # Decide by the kind of the data what to do with it.
        looks_html = data[:300].lstrip().lower().startswith((b'<!doctype html', b'<html'))
        if ctype in ('text/html', 'application/xhtml+xml') or looks_html:
            w = simplify(decode_text(data[:MAX_FETCH], charset), final)
        elif ctype.startswith('video/'):
            self.history.pop()
            return self.video_page(final)
        elif ctype.startswith('image/'):
            w = PageWriter(final)
            w.picture(final, 'picture')
            w.title = final.rsplit('/', 1)[-1][:80]
            self.prefetched = {final: data}  # not fetched again when the page is sent
        elif ctype.startswith('text/'):
            w = PageWriter(final)
            for i, ln in enumerate(decode_text(data[:TEXT_BUDGET * 2], charset).split('\n')):
                if i:
                    w.hard_break()
                w.style = MONO
                w.text(ln.replace('\t', '        '), pre=True)
            w.title = final.rsplit('/', 1)[-1][:80]
        else:
            return self.error_page(final, 'The Lisa cannot show %s (%d bytes).' % (ctype, len(data)))
        self.links = w.links
        self.send_page(final if not url.startswith('about:') else url, w)

    def send_page(self, url, w):
        """Sends a page: the address, the title, the lines with the pictures
        in their places, and a summary."""
        self.send_line('b' + to_ascii(url)[:200])
        if w.title:
            self.send_line('t' + w.title)
        # How much room and width there is for pictures.
        room = self.bits if self.big else min(self.bits, SMALL_BUDGET)
        width = self.width if self.big else min(self.width, SMALL_W)
        npics = 0
        pre = getattr(self, 'prefetched', {})
        self.prefetched = {}
        pic_at = {i: (src, alt, link) for i, src, alt, link in w.pictures}
        for i, line in enumerate(w.lines):
            if line is not None:
                self.send_line(line)
                continue
            # This place is for a picture. Without it, its alternative text is
            # shown.
            src, alt, link = pic_at[i]
            lines = None
            if self.images and Image is not None and npics < MAX_PICS and room >= 400:
                try:
                    if src in pre:
                        data = pre[src]
                    else:
                        self.message('Fetching a picture')
                        data = fetch(src, 2 * 1024 * 1024)[2]
                    lines, used = picture_lines(data, width, room)
                except StopPage:
                    raise
                except Exception:
                    lines = None
                if lines:
                    room -= used
                    npics += 1
                    for pl in lines:
                        self.send_line(pl)
                    continue
            if alt.strip():
                self.send_line('x[%s] ' % to_ascii(alt.strip())[:150])
        self.send_line('s0')
        self.send_line('a0')
        summary = '%d links' % len(w.links) if len(w.links) != 1 else '1 link'
        if npics:
            summary += ', %d picture%s' % (npics, '' if npics == 1 else 's')
        self.send_line('e' + summary)

    # -------------------------------------------------- video
    def send_raw(self, lines):
        """Sends lines at once, without waiting for the serial line. Used for
        video, where the Lisa answers after every picture."""
        data = ''.join(l + '\n' for l in lines).encode('ascii', 'replace')
        self.conn.sendall(data)

    def next_command(self, timeout):
        """A line the Lisa sent, waiting up to timeout seconds, or None"""
        end = time.time() + timeout
        while True:
            m = re.search(rb'[\r\n]', self.inbuf)
            if m:
                line = self.inbuf[:m.start()].decode('latin-1').strip()
                self.inbuf = self.inbuf[m.end():]
                if line:
                    return line
                continue
            left = end - time.time()
            if left <= 0:
                return None
            r, _, _ = select.select([self.conn], [], [], left)
            if not r:
                return None
            d = self.conn.recv(1024)
            if not d:
                self.closed = True
                return 'BYE'
            self.inbuf += d

    def video_page(self, url):
        """A video's page: its title, a screen showing its thumbnail, a Play
        link and its description"""
        search = None
        if url.startswith(('yt:', 'youtube:')):
            search = url.split(':', 1)[1]
        elif is_youtube(url) and urllib.parse.urlparse(url).path.startswith('/results'):
            search = urllib.parse.parse_qs(urllib.parse.urlparse(url).query).get('search_query', [''])[0]
        # Words to search for, and not one video.
        if search is not None:
            return self.video_search(search)
        self.message('Looking the video up')
        info = video_info(url)
        self.history.append(url)
        # The page: title, facts, the Play link, the screen, and the
        # description.
        w, h = screen_size(info, self.big)
        title = to_ascii(info.get('title') or 'Video')[:80]
        self.video = (url, w, h, info)
        self.links = ['play:' + url]
        lines = ['b' + to_ascii(url)[:200], 't' + title, 's4', 'x' + title, 'p', 's0']
        facts = [to_ascii(info.get('uploader') or info.get('channel') or '')]
        facts.append(fmt_duration(info.get('duration')))
        if info.get('view_count'):
            facts.append('{:,} views'.format(info['view_count']))
        facts = [f for f in facts if f]
        if facts:
            lines += ['x' + ' - '.join(facts)[:200], 'p']
        lines += ['s1', 'a1', 'xPlay', 'a0', 's0']
        if not tool('ffmpeg'):
            lines.append('x  (the helper needs ffmpeg to play videos: brew install ffmpeg)')
        elif is_youtube(url) and not yt_dlp_cmd():
            lines.append('x  (the helper needs yt-dlp for YouTube: pip3 install yt-dlp)')
        elif self.args_audio():
            lines.append('x  - the sound plays on the computer the helper runs on.')
        else:
            lines.append('x  - without sound.')
        lines += ['p', 'v%d,%d' % (w, h)]
        desc = to_ascii(info.get('description') or '')[:1500]
        if desc:
            lines += ['r']
            for i, para in enumerate(desc.split('\n')):
                if i:
                    lines.append('n')
                while para:
                    lines.append('x' + para[:200])
                    para = para[200:]
        self.send_lines_paced(lines)
        # the thumbnail on the screen
        # What is on the Lisa's screen now. Only rows that differ from it are
        # sent.
        shown = [bytes(((w + 15) // 16) * 2)] * h
        self.shown = shown
        thumb = info.get('thumbnail')
        if not thumb and info.get('thumbnails'):
            thumb = info['thumbnails'][-1].get('url')
        if not thumb and self.images and tool('ffmpeg') and not is_youtube(url):
            # a video file: its frame at one second is its thumbnail
            try:
                src = self.media_source(url)
                r = subprocess.run(['ffmpeg', '-loglevel', 'error', '-nostdin', '-ss', '1', '-i', src,
                                    '-frames:v', '1', '-f', 'image2', '-c:v', 'png', 'pipe:1'],
                                   capture_output=True, timeout=60)
                if r.returncode == 0 and r.stdout:
                    thumb = 'data:image/png;base64,' + base64.b64encode(r.stdout).decode()
            except Exception:
                pass
        if thumb and self.images:
            try:
                g = picture_gray(fetch(thumb, 2 * 1024 * 1024)[2], w, h)
                if g:
                    self.send_lines_paced(frame_lines(dither_rows(g, w, h), shown))
            except StopPage:
                raise
            except Exception:
                pass
        self.send_line('e%s - click Play' % ('video' if not info.get('duration') else fmt_duration(info['duration'])))

    def send_lines_paced(self, lines):
        """Sends lines at the speed of the serial line."""
        for l in lines:
            self.send_line(l)

    def args_audio(self):
        """Whether sound is wanted and can be played."""
        return not getattr(self.args, 'no_audio', False) and bool(tool('ffplay'))

    def video_search(self, words):
        """YouTube search results, through yt-dlp"""
        ytd = yt_dlp_cmd()
        self.history.append('yt:' + words)
        if not ytd:
            return self.error_page('yt:' + words, 'Searching YouTube needs yt-dlp on the helper\'s computer: pip3 install yt-dlp')
        self.message('Searching YouTube')
        try:
            r = subprocess.run(ytd + ['-J', '--flat-playlist', '--no-warnings', 'ytsearch12:' + words],
                               capture_output=True, timeout=90)
            entries = json.loads(r.stdout).get('entries') or []
        except Exception as e:
            return self.error_page('yt:' + words, 'The YouTube search failed: %s' % e)
        w = PageWriter('https://www.youtube.com/')
        w.title = to_ascii('YouTube: ' + words)[:80]
        w.style = HEAD2
        w.text('YouTube: ' + words)
        w.style = 0
        w.brk('p')
        # Every result is a link with a line about it.
        for e in entries:
            url = e.get('url') or ('https://www.youtube.com/watch?v=' + str(e.get('id')))
            if not url.startswith('http'):
                url = 'https://www.youtube.com/watch?v=' + url
            w.link = w.add_link(url)
            w.style = BOLD
            w.text(e.get('title') or url)
            w.style = 0
            w.link = 0
            facts = [e.get('channel') or e.get('uploader') or '', fmt_duration(e.get('duration'))]
            facts = [f for f in facts if f]
            if facts:
                w.brk('n')
                w.text(' - '.join(facts))
            w.brk('p')
        if not entries:
            w.text('Nothing found.')
        self.links = w.links
        self.send_page('yt:' + words, w)

    def media_source(self, url):
        """The video as a file on this computer, for ffmpeg and ffplay:
        downloaded with yt-dlp for YouTube, else fetched as it is"""
        cache = getattr(self, 'cache', {})
        self.cache = cache
        # Every video is fetched only once in a call.
        if url in cache and os.path.exists(cache[url]):
            return cache[url]
        if not is_youtube(url):
            self.send_raw(['mDownloading the video...'])
            d = tempfile.mkdtemp(prefix='wayfarer-')
            path = os.path.join(d, 'v' + os.path.splitext(urllib.parse.urlparse(url).path)[1][:6])
            with open(path, 'wb') as out:
                out.write(fetch(url, 500 * 1024 * 1024)[2])
            cache[url] = path
            return path
        ytd = yt_dlp_cmd()
        if not ytd:
            raise RuntimeError('the helper needs yt-dlp for YouTube: pip3 install yt-dlp')
        d = tempfile.mkdtemp(prefix='wayfarer-')
        self.send_raw(['mDownloading the video (smallest size)...'])
        # The smallest version is good enough for this screen.
        r = subprocess.run(ytd + ['--no-playlist', '--no-warnings', '-q', '-f',
                                  'worst[vcodec!=none][acodec!=none]/worst*[height>=144]/worst',
                                  '-o', os.path.join(d, 'v.%(ext)s'), url],
                           capture_output=True, timeout=900)
        files = [f for f in os.listdir(d) if f.startswith('v.')]
        if r.returncode != 0 or not files:
            raise RuntimeError(to_ascii(r.stderr.decode(errors='replace').strip().split('\n')[-1])[:120]
                               or 'yt-dlp could not download it')
        cache[url] = os.path.join(d, files[0])
        return cache[url]

    def play(self, url):
        """Frames to the Lisa's screen as fast as it takes them, each the one
        due at that moment, the sound on this computer"""
        if not self.video or self.video[0] != url:
            self.video_page(url)
        _, w, h, info = self.video
        if not tool('ffmpeg'):
            return self.send_raw(['mThe helper needs ffmpeg to play videos (brew install ffmpeg).'])
        try:
            src = self.media_source(url)
        except Exception as e:
            return self.send_raw(['m' + to_ascii('Cannot get the video: %s' % e)[:100]])
        # One thread reads the pictures of the video in the background, and
        # the sound plays by itself.
        reader = FrameReader(src, w, h)
        reader.start()
        audio = None
        if self.args_audio():
            audio = subprocess.Popen(['ffplay', '-nodisp', '-autoexit', '-loglevel', 'quiet', src],
                                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                     stderr=subprocess.DEVNULL)
        shown = getattr(self, 'shown', None) or [bytes(((w + 15) // 16) * 2)] * h
        self.shown = shown
        self.send_raw(['mPlaying'])
        t0 = time.time()
        sent = 0
        pending = None              # a command that ended the video
        try:
            last = -1
            while True:
                # The picture that is due now. Those in between are left out.
                i = int((time.time() - t0) * VIDEO_FPS)
                if i == last:
                    # the Lisa is ahead of the video: wait for the next frame
                    time.sleep((i + 1) / VIDEO_FPS - (time.time() - t0) + 0.001)
                    continue
                last = i
                g = reader.get(i)
                if g is None:
                    break
                lines = frame_lines(dither_rows(g, w, h), shown)
                self.send_raw(lines)
                sent += 1
                # wait for the Lisa to draw it
                while True:
                    c = self.next_command(20)
                    if c is None:
                        raise StopVideo('the Lisa stopped answering')
                    if c.upper() == 'K':
                        break           # the Lisa has drawn it
                    pending = c
                    raise StopVideo('stopped')
            secs = time.time() - t0
            self.send_raw(['FThe end: %d frames in %d seconds.' % (sent, secs)])
        except StopVideo as e:
            self.send_raw(['FVideo %s after %d frames.' % (e, sent)])
        finally:
            # Whatever happened, stop the reader and the sound.
            reader.stop()
            if audio:
                audio.kill()
            self.log('video: %d frames drawn, %.1f a second' % (sent, sent / max(0.1, time.time() - t0)))
        # The Lisa sent a command while the video was playing. Do it now.
        if pending and pending.upper() not in ('STOP', 'K'):
            self.log('< ' + pending)
            self.command(pending)

    def error_page(self, url, text):
        """A page that says what went wrong."""
        self.links = []
        self.send_line('b' + to_ascii(url)[:200])
        self.send_line('s4')
        self.send_line('xCannot show the page')
        self.send_line('s0')
        self.send_line('p')
        self.send_line('x' + to_ascii(text)[:200])
        self.send_line('e' + to_ascii(text)[:80])


# ------------------------------------------------------------------ video

def is_youtube(url):
    """Whether an address belongs to YouTube and leads to a video or a
    search."""
    p = urllib.parse.urlparse(url)
    host = p.netloc.lower().split(':')[0]
    if host in ('youtu.be', 'www.youtu.be'):
        return True
    if host.endswith('youtube.com') or host.endswith('youtube-nocookie.com'):
        return p.path.startswith(('/watch', '/shorts/', '/embed/', '/live/', '/results'))
    return False


def is_video_file(url):
    """Whether an address ends like a video file."""
    path = urllib.parse.urlparse(url).path.lower()
    return path.endswith(('.mp4', '.m4v', '.webm', '.mov', '.mkv', '.avi', '.ogv', '.mpg', '.mpeg'))


def tool(name):
    """The path of a program, or None when it is not installed."""
    return shutil.which(name)


def yt_dlp_cmd():
    """How to call yt-dlp: as a program or as a Python module. None when it is
    not there."""
    if tool('yt-dlp'):
        return ['yt-dlp']
    try:
        import yt_dlp  # noqa: F401
        return [sys.executable, '-m', 'yt_dlp']
    except ImportError:
        return None


def video_info(url):
    """A dict with title, uploader, duration, view_count, description,
    thumbnail, width, height (what is known), or {} """
    if url.startswith(('yt:', 'youtube:')):
        return {}
    ytd = yt_dlp_cmd()
    if ytd and (is_youtube(url) or not is_video_file(url)):
        # Ask yt-dlp first, which knows everything about a video.
        try:
            r = subprocess.run(ytd + ['-J', '--no-playlist', '--no-warnings', url],
                               capture_output=True, timeout=90)
            if r.returncode == 0:
                return json.loads(r.stdout)
        except Exception:
            pass
    if is_youtube(url):
        # Without it YouTube at least gives the title and the picture.
        try:
            data = fetch('https://www.youtube.com/oembed?format=json&url=' +
                         urllib.parse.quote(url, safe=''), 100000)[2]
            j = json.loads(data)
            return {'title': j.get('title'), 'uploader': j.get('author_name'),
                    'thumbnail': j.get('thumbnail_url'), 'width': j.get('width'),
                    'height': j.get('height')}
        except Exception:
            return {}
    if tool('ffprobe'):
        # A plain file: its size and length.
        try:
            r = subprocess.run(['ffprobe', '-v', 'error', '-select_streams', 'v:0', '-show_entries',
                                'stream=width,height:format=duration', '-of', 'json', url],
                               capture_output=True, timeout=30)
            j = json.loads(r.stdout)
            st = (j.get('streams') or [{}])[0]
            return {'title': urllib.parse.unquote(urllib.parse.urlparse(url).path.rsplit('/', 1)[-1]),
                    'width': st.get('width'), 'height': st.get('height'),
                    'duration': float(j.get('format', {}).get('duration', 0) or 0)}
        except Exception:
            pass
    return {'title': url.rsplit('/', 1)[-1]}


def screen_size(info, big):
    """The video screen in Lisa pixels: even rows of bytes, tall pixels"""
    w = VIDEO_W[1 if big else 0]
    sw, sh = info.get('width') or 16, info.get('height') or 9
    h = max(16, min(300, round(w * sh / sw * 2 / 3)))
    return w, h


# The order in which the dots of a 4 by 4 square turn black.
BAYER4 = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]


def dither_rows(gray, w, h):
    """Rows of a w x h grey frame (bytes, 0 black) as QuickDraw bit rows (1
    black), dithered with a 4 x 4 Bayer matrix: still pictures stay still
    from frame to frame, so fewer rows change than with error diffusion."""
    rb = ((w + 15) // 16) * 2
    # The same as limits between 0 and 255.
    thr = [[(BAYER4[y][x] * 16 + 8) for x in range(4)] for y in range(4)]
    rows = []
    for y in range(h):
        t = thr[y & 3]
        line = gray[y * w:(y + 1) * w]
        row = bytearray(rb)
        for x0 in range(0, w, 8):
            b = 0
            for k in range(8):
                x = x0 + k
                if x < w and line[x] <= t[x & 3]:
                    b |= 0x80 >> k
            row[x0 >> 3] = b
        rows.append(bytes(row))
    return rows


def frame_lines(rows, shown):
    """The protocol lines that turn the Lisa's screen (shown) into rows:
    f<n>, then n lines <row>:<data>. Updates shown."""
    out = []
    for y, row in enumerate(rows):
        if shown[y] != row:
            out.append('%d:%s' % (y, encode_row(row)))
            shown[y] = row
    return ['f%d' % len(out)] + out


def picture_gray(data, w, h):
    """A picture fitted (letterboxed) into w x h grey Lisa pixels"""
    if Image is None:
        return None
    try:
        im = Image.open(io.BytesIO(data)).convert('L')
    except Exception:
        return None
    # Fit the width, and put it in the middle of a black screen.
    im = im.resize((w, max(1, round(im.size[1] * w / im.size[0] * 2 / 3))), Image.LANCZOS)
    canvas = Image.new('L', (w, h), 0)
    canvas.paste(im, (0, (h - im.size[1]) // 2))
    return ImageOps.autocontrast(canvas, cutoff=1).tobytes()


def fmt_duration(sec):
    """Seconds as minutes and seconds, with hours if there are any."""
    sec = int(sec or 0)
    if not sec:
        return ''
    h, m, s = sec // 3600, sec // 60 % 60, sec % 60
    return '%d:%02d:%02d' % (h, m, s) if h else '%d:%02d' % (m, s)


class FrameReader(threading.Thread):
    """ffmpeg's frames of a video, VIDEO_FPS a second, grey; keeps the newest few"""

    def __init__(self, src, w, h):
        """Starts ffmpeg, which writes one grey picture after the other to a
        pipe."""
        super().__init__(daemon=True)
        self.w, self.h = w, h
        sw = h * 3 // 2           # the picture as square pixels, then squeezed
        self.proc = subprocess.Popen(
            ['ffmpeg', '-loglevel', 'error', '-nostdin', '-i', src, '-an', '-vf',
             'fps=%d,scale=%d:%d:force_original_aspect_ratio=decrease,pad=%d:%d:(ow-iw)/2:(oh-ih)/2,'
             'scale=%d:%d,format=gray' % (VIDEO_FPS, w, sw, w, sw, w, h),
             '-f', 'rawvideo', '-pix_fmt', 'gray', 'pipe:1'],
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        # The pictures by number, how many have come, and whether that was
        # all. The lock is needed because two threads use them.
        self.frames = {}
        self.count = 0
        self.done = False
        self.lock = threading.Condition()

    def run(self):
        """The thread: reads pictures and throws away old ones."""
        size = self.w * self.h
        while True:
            buf = self.proc.stdout.read(size)
            if not buf or len(buf) < size:
                break
            with self.lock:
                self.frames[self.count] = buf
                for k in [k for k in self.frames if k < self.want - 2]:
                    del self.frames[k]
                self.count += 1
                self.lock.notify_all()
                # do not run more than a few seconds ahead
                while self.count - self.wanted() > 4 * VIDEO_FPS and not self.done:
                    self.lock.wait(0.2)
        with self.lock:
            self.done = True
            self.lock.notify_all()

    # The picture that was asked for last.
    want = 0

    def wanted(self):
        """The number of that picture."""
        return self.want

    def get(self, i):
        """Frame i, or the newest before it if i has gone; None at the end"""
        with self.lock:
            self.want = i
            self.lock.notify_all()
            while i >= self.count and not self.done:
                self.lock.wait(0.5)
            if i >= self.count:
                return None
            # Look back for up to three seconds.
            for k in range(i, max(-1, i - 3 * VIDEO_FPS), -1):
                if k in self.frames:
                    return self.frames[k]
            return None

    def stop(self):
        """Ends the thread and ffmpeg."""
        self.done = True
        try:
            self.proc.kill()
        except Exception:
            pass


class StopVideo(Exception):
    """Raised to end a video."""
    pass


class StopPage(Exception):
    """Raised to end a page in the middle."""
    pass


def serve(args):
    """Waits for calls, and starts a thread for each."""
    logf = open(args.log, 'a') if args.log else sys.stderr
    lock = threading.Lock()

    def log(s):
        """Writes a line with the time. The lock keeps the lines of several
        calls apart."""
        with lock:
            print(time.strftime('%H:%M:%S ') + s, file=logf, flush=True)

    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind((args.bind, args.port))
    srv.listen(4)
    log('wayfarer-helper listening on %s:%d%s' % (args.bind, args.port,
        '' if Image else ' (no Pillow: pictures are shown as their alt text)'))

    def handle(conn, addr):
        """One call from its beginning to its end. An error ends only this
        call."""
        log('call from %s:%d' % addr)
        try:
            Session(conn, args, log).run()
        except Exception as e:
            log('session ended: %r' % e)
        finally:
            conn.close()
            log('hung up')

    while True:
        conn, addr = srv.accept()
        conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        threading.Thread(target=handle, args=(conn, addr), daemon=True).start()


def main():
    """The command line."""
    ap = argparse.ArgumentParser(description='The host side of Wayfarer, the Lisa web browser.')
    ap.add_argument('--port', type=int, default=8023)
    ap.add_argument('--bind', default='127.0.0.1',
                    help='address to listen on (default 127.0.0.1: this computer only)')
    ap.add_argument('--cps', type=int, default=1200,
                    help='characters a second to send, 0 for no pacing (9600 baud is 960)')
    ap.add_argument('--log', help='log file (default standard error)')
    ap.add_argument('--turbo', action='store_true',
                    help='larger pictures and video from the start (for lisarun --serial-speed turbo)')
    ap.add_argument('--no-audio', action='store_true',
                    help='do not play videos\' sound on this computer')
    ap.add_argument('--dump', metavar='ADDRESS',
                    help='print the protocol lines for one page and exit')
    args = ap.parse_args()
    # Send one page to the screen instead of to a Lisa.
    if args.dump:
        class Out:
            def sendall(self, d):
                sys.stdout.write(d.decode())
        s = Session(Out(), argparse.Namespace(cps=0, turbo=False, no_audio=True), lambda m: None)
        s.poll_stop = lambda: None
        s.show(address_to_url(args.dump) if args.dump != 'home' else 'about:home')
        return
    try:
        serve(args)
    except KeyboardInterrupt:
        pass


if __name__ == '__main__':
    main()
