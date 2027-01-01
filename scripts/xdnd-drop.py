#!/usr/bin/env python3
"""xdnd-drop.py - drop a file onto an X11 window, as dragging it from a
file manager would, through the XDND protocol (version 5).

    scripts/xdnd-drop.py WINDOW_ID FILE [X Y]

WINDOW_ID is the target's X window id (xdotool search --name lisarun),
X Y the point in the window to drop at (default its middle). This is how
the window checks drop a disk image onto lisarun under Xvfb, where there
is no file manager to drag from: the drop reaches SDL2 as SDL_DROPFILE,
the same event a drag from the macOS Finder or a Linux file manager
gives. Needs python-xlib (pip3 install python-xlib).

The source side of XDND: take ownership of XdndSelection, send
XdndEnter (offering text/uri-list), XdndPosition, wait for XdndStatus,
send XdndDrop, answer the target's request for the selection with the
file's URI, and wait for XdndFinished.

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
"""
import os
import sys
import time
import urllib.parse

from Xlib import X, display, protocol, Xatom


def main():
    """Drops the file and waits until the window has taken it."""
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    target_id = int(sys.argv[1], 0)
    path = os.path.abspath(sys.argv[2])
    d = display.Display()
    root = d.screen().root
    target = d.create_resource_object('window', target_id)
    # Where the window is on the screen, since the protocol wants positions on
    # the whole screen.
    geo = target.get_geometry()
    pos = target.translate_coords(root, 0, 0)
    wx, wy = -pos.x, -pos.y
    if len(sys.argv) >= 5:
        px, py = int(sys.argv[3]), int(sys.argv[4])
    else:
        px, py = geo.width // 2, geo.height // 2

    # The protocol's names, as the numbers that the server gives them.
    atom = d.intern_atom
    xdnd_aware = atom('XdndAware')
    xdnd_selection = atom('XdndSelection')
    uri_list = atom('text/uri-list')
    names = ['XdndEnter', 'XdndPosition', 'XdndStatus', 'XdndDrop',
             'XdndFinished', 'XdndLeave', 'XdndActionCopy']
    a = {n: atom(n) for n in names}

    # SDL marks its top-level window XdndAware; climb to the one that is.
    win = target
    while True:
        prop = win.get_full_property(xdnd_aware, X.AnyPropertyType)
        if prop is not None:
            break
        tree = win.query_tree()
        if tree.parent == 0 or tree.parent == root:
            raise SystemExit('xdnd-drop: the window is not XdndAware')
        win = tree.parent
    version = min(5, prop.value[0])

    # A window of our own, which is never shown, owns the file that is
    # dropped.
    src = root.create_window(0, 0, 1, 1, 0, X.CopyFromParent)
    src.set_selection_owner(xdnd_selection, X.CurrentTime)
    uri = ('file://' + urllib.parse.quote(path) + '\r\n').encode()

    def send(kind, data):
        """Sends one message of the protocol to the target."""
        ev = protocol.event.ClientMessage(
            window=win, client_type=a[kind], data=(32, data))
        win.send_event(ev, event_mask=0)
        d.flush()

    # The mouse comes into the window and moves to the point.
    send('XdndEnter', [src.id, version << 24, uri_list, 0, 0])
    send('XdndPosition', [src.id, 0, ((wx + px) << 16) | (wy + py),
                          X.CurrentTime, a['XdndActionCopy']])

    # Answer what the target says, for up to ten seconds.
    deadline = time.time() + 10
    accepted = dropped = finished = False
    while time.time() < deadline and not finished:
        while d.pending_events():
            ev = d.next_event()
            # It says whether it would take the drop.
            if ev.type == X.ClientMessage and ev.client_type == a['XdndStatus']:
                if ev.data[1][1] & 1 and not dropped:
                    accepted = True
                    send('XdndDrop', [src.id, 0, X.CurrentTime, 0, 0])
                    dropped = True
            elif ev.type == X.ClientMessage and ev.client_type == a['XdndFinished']:
                finished = True
            # It asks for the data: put the address of the file into its
            # window and tell it.
            elif ev.type == X.SelectionRequest:
                req = ev.requestor
                prop_atom = ev.property or ev.target
                req.change_property(prop_atom, ev.target, 8, uri)
                reply = protocol.event.SelectionNotify(
                    time=ev.time, requestor=req, selection=ev.selection,
                    target=ev.target, property=prop_atom)
                req.send_event(reply, event_mask=0)
                d.flush()
        time.sleep(0.02)
    if not accepted:
        send('XdndLeave', [src.id, 0, 0, 0, 0])
        raise SystemExit('xdnd-drop: the window did not accept the drop')
    print('dropped %s%s' % (path, '' if finished else ' (no XdndFinished)'))


if __name__ == '__main__':
    main()
