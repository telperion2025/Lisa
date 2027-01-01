#!/usr/bin/env python3
"""vt-test-server.py - a small telnet server to try a Lisa terminal against.

    scripts/vt-test-server.py [PORT] [--log FILE]    (default port 2323)

Then, in Switchboard on the Lisa (lisarun --port-b modem):
    ATDT 127.0.0.1:2323

On each connection it asks for the client's terminal type and window size
(telnet DO TTYPE, DO NAWS) and offers WILL ECHO and WILL SGA, as a telnet
server does. It then draws a VT100 test page: clear screen, a frame drawn
with cursor addressing, bold, underline and inverse text, erase to end of
line, insert and delete line in a scrolling region, and a request for the
cursor position (ESC [ 6 n), and after that echoes what is typed, a line
at a time, like a shell. 'quit' hangs up.

What the client answered goes to the log (standard error by default), one
line per event, so a script can check the terminal's telnet:
    WILL TTYPE / DO ECHO / ... the client's answers to the options
    TTYPE VT100               the terminal type it sent
    NAWS 80x24                the window size it sent
    CPR 12;34                 the cursor position report
    LINE text                 each line typed

Copyright (c) 2026 Andrew Christison. MIT licence (see LICENSE).
"""
import socket, sys, threading

# Telnet's commands, its options, and the names for the log.
IAC, DONT, DO, WONT, WILL, SB, SE = 255, 254, 253, 252, 251, 250, 240
NAMES = {1: 'ECHO', 3: 'SGA', 24: 'TTYPE', 31: 'NAWS'}
VERBS = {DONT: 'DONT', DO: 'DO', WONT: 'WONT', WILL: 'WILL'}
ESC = b'\x1b'


def csi(s):
    """An escape sequence of the VT100 without the two bytes at its start."""
    return ESC + b'[' + s.encode()


def test_page():
    """The whole test page as bytes."""
    p = csi('2J') + csi('H')
    p += csi('1;1H') + b'+' + b'-' * 78 + b'+'
    for r in range(2, 12):
        p += csi('%d;1H' % r) + b'|' + csi('%d;80H' % r) + b'|'
    p += csi('12;1H') + b'+' + b'-' * 78 + b'+'
    p += csi('3;4H') + b'Switchboard test page from vt-test-server.py'
    p += csi('5;4H') + csi('1m') + b'bold' + csi('0m') + b'  '
    p += csi('4m') + b'underlined' + csi('0m') + b'  '
    p += csi('7m') + b' inverse ' + csi('0m') + b'  '
    p += csi('1;7m') + b' bold inverse ' + csi('m')
    # The line is erased to its end, which takes the frame with it, so that
    # the frame's right side is drawn again.
    p += csi('7;4H') + b'This line is erased after here: XXXXXXXX' + csi('7;36H') + csi('K')
    p += csi('7;79H') + b'|'
    # a scrolling region, rows 14-18: fill, then delete and insert a line
    for i in range(5):
        p += csi('%d;1H' % (14 + i)) + b'region line %d' % (i + 1)
    p += csi('14;18r') + csi('16;1H') + csi('M') + csi('18;1H') + b'region line 6 (after delete line)'
    p += csi('14;1H') + csi('L') + b'region line 0 (after insert line)'
    p += csi('r')
    # The answer to 6n is the position of the cursor behind this text.
    p += csi('9;4H') + b'cursor report: ' + csi('6n')
    p += csi('20;1H') + b'Type a line and press Return; "quit" hangs up.\r\n$ '
    return p


def serve(conn, log):
    """Talks to one client until it leaves."""
    def say(s):
        """Writes a line into the log."""
        log.write(s + '\n'); log.flush()
    # Ask for the terminal's type and its size, and offer to echo.
    conn.sendall(bytes([IAC, DO, 24, IAC, DO, 31, IAC, WILL, 1, IAC, WILL, 3]))
    conn.sendall(bytes([IAC, SB, 24, 1, IAC, SE]))   # TTYPE SEND
    conn.sendall(test_page())
    # The bytes are taken one at a time. state: 0 text, 1 after IAC, 2 after a
    # verb, 3 in a subnegotiation, 4 after an IAC in it.
    state, verb, sb, line, esc = 0, 0, bytearray(), bytearray(), bytearray()
    while True:
        data = conn.recv(1024)
        if not data:
            break
        for b in data:
            if state == 0:
                if b == IAC:
                    state = 1
                # An escape sequence, up to its last letter.
                elif esc or b == 27:
                    esc.append(b)
                    if len(esc) > 2 and 64 <= b <= 126:
                        if esc[1:2] == b'[' and b == ord('R'):
                            say('CPR ' + esc[2:-1].decode(errors='replace'))
                        else:
                            say('ESC ' + esc[1:].decode(errors='replace'))
                        esc = bytearray()
                # The end of a line: log it and answer.
                elif b in (13, 10):
                    if b == 13:
                        text = line.decode(errors='replace')
                        say('LINE ' + text)
                        conn.sendall(b'\r\n')
                        if text.strip() == 'quit':
                            conn.sendall(b'bye\r\n')
                            conn.close()
                            return
                        conn.sendall(b'you typed: ' + bytes(line) + b'\r\n$ ')
                        line = bytearray()
                elif b == 0:
                    pass                    # the NUL after a telnet CR
                # Backspace: go back, write a space, and go back again.
                elif b in (8, 127):
                    if line:
                        line.pop()
                        conn.sendall(b'\x08 \x08')
                else:
                    line.append(b)
                    conn.sendall(bytes([b]))
            # A command of telnet.
            elif state == 1:
                if b in VERBS:
                    verb, state = b, 2
                elif b == SB:
                    sb, state = bytearray(), 3
                else:
                    state = 0
            # The option that the verb is about.
            elif state == 2:
                say('%s %s' % (VERBS[verb], NAMES.get(b, str(b))))
                state = 0
            elif state == 3:
                if b == IAC:
                    state = 4
                else:
                    sb.append(b)
            # The end of a subnegotiation: the type, or the size as two
            # numbers.
            elif state == 4:
                if b == SE:
                    if sb[:2] == bytes([24, 0]):
                        say('TTYPE ' + sb[2:].decode(errors='replace'))
                    elif sb[:1] == bytes([31]) and len(sb) >= 5:
                        say('NAWS %dx%d' % (sb[1] * 256 + sb[2], sb[3] * 256 + sb[4]))
                    else:
                        say('SB ' + sb.hex())
                    state = 0
                else:
                    sb.append(b)
                    state = 3
    conn.close()


def main():
    """The command line, and one thread for each connection."""
    args = sys.argv[1:]
    log = sys.stderr
    if '--log' in args:
        i = args.index('--log')
        log = open(args[i + 1], 'a')
        del args[i:i + 2]
    port = int(args[0]) if args else 2323
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    # Only this computer can connect.
    s.bind(('127.0.0.1', port))
    s.listen(4)
    while True:
        conn, _ = s.accept()
        threading.Thread(target=serve, args=(conn, log), daemon=True).start()


if __name__ == '__main__':
    main()
