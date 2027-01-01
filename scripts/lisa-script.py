#!/usr/bin/env python3
"""lisa-script.py - turn a short spec into a lisarun input script.

    scripts/lisa-script.py < SPEC > SCRIPT

Spec lines (blank lines and # comments are skipped):
    wait N          let N more steps pass before the next event
    type TEXT       type TEXT (Python escapes, so \\n is Return)
    ret             press Return
    screen FILE     save the screen
    insert PATH     put a floppy in the drive (waits for the last eject)
    raw LINE        an input-script line as is (+@ means "after the waits")
    ws              at the Environments window, pick the Workshop and Start

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
"""
import os, subprocess, sys
# The finished lines, and the steps that "wait" has saved up for the next
# event.
out=[]
pend=0
def ev(s):
    """Adds an event. "+@" at the start is replaced by the steps that were
    waited for."""
    global pend
    out.append(s.replace('+@','+%d'%max(pend,1),1) if s.startswith('+@') else s); pend=0
def typ(t):
    """Adds the key events for a text, which come from lisa-type.py. The first
    of them comes after the saved up wait."""
    global pend
    lines=subprocess.run(['python3','-I',os.path.join(os.path.dirname(os.path.abspath(__file__)), 'lisa-type.py'),t],capture_output=True,text=True).stdout.split('\n')
    lines=[l for l in lines if l.strip()]
    first=lines[0].split(' ',1)
    lines[0]='+%d %s'%(int(first[0][1:])+pend,first[1]); pend=0
    out.extend(lines)
# One line of the spec after the other.
for line in sys.stdin:
    line=line.rstrip('\n')
    if not line or line.startswith('#'): continue
    cmd,_,arg=line.partition(' ')
    if cmd=='wait': pend+=int(arg)
    elif cmd=='type': typ(arg.encode().decode('unicode_escape'))
    elif cmd=='ret': typ('\n')
    elif cmd=='screen': ev('+@ screen %s'%arg)
    elif cmd=='insert': ev('+@ insert %s'%arg)
    elif cmd=='raw': ev(arg)
    # The two clicks that start the Workshop from the Environments window.
    elif cmd=='ws':
        out.extend(['90000000 mouseto 147 144','+300000 click','+300000 mouseto 548 224','+300000 click']); pend=60000000
print('\n'.join(out))
