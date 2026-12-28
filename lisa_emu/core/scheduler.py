"""Minimal cycle/event scheduler for Lisa emulation (M2 scaffold).

Master clock is the 5 MHz 68000 CPU clock. Other devices run from the same
timebase (video line/frame events, VIA ticks, etc.). This is intentionally
small; it will grow as M2/M3 devices land.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from heapq import heappush, heappop


@dataclass(order=True)
# One event. Events are ordered by time, and those at the same time by the
# order in which they were asked for.
class _Event:
    when: int                           # in cycles since the start
    seq: int                            # a running number, for the order
    name: str = field(compare=False)    # for people reading a trace
    callback: object = field(compare=False)


class Scheduler:
    """A clock that counts cycles, and a heap of what is to happen when.
    Nothing happens by itself: whoever runs the CPU calls advance()."""
    def __init__(self, hz: int = 5_000_000) -> None:
        self.hz = hz
        self.now = 0
        self._seq = 0                   # events ever scheduled
        self._q: list[_Event] = []

    def schedule(self, cycles_from_now: int, name: str, callback) -> None:
        """Calls callback(when) after so many cycles; at once, that is at the
        next run_due, for 0 or less."""
        self._seq += 1
        heappush(self._q, _Event(self.now + max(0, int(cycles_from_now)), self._seq, name, callback))

    def next_due(self) -> int | None:
        """The time of the next event, or None."""
        return self._q[0].when if self._q else None

    def run_due(self) -> int:
        """Run all events due at or before now. Returns count."""
        n = 0
        while self._q and self._q[0].when <= self.now:
            ev = heappop(self._q)
            ev.callback(ev.when)
            n += 1
        return n

    def advance(self, cycles: int) -> int:
        """Moves the clock on and runs what has come due. Returns how many
        events ran."""
        self.now += max(0, int(cycles))
        return self.run_due()
