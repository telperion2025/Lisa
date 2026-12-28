from lisa_emu.core.via import LisaIO

# VIA2 IFR bit 1 = CA1. ROM H polls reg13 (IFR) then reads reg1 (IRA).
# Where the keyboard's VIA lies, its registers used here, and the distance
# between two registers.
VIA2_BASE = 0x00FCDD81
REG_ORA_IRA = 1
REG_IFR = 13
STRIDE = 2


def test_cops_byte_queue_delivers_via_ifr_and_ira():
    io = LisaIO()
    # Two bytes from the COPS are waiting.
    io.push_cops_bytes([0xF4, 0x00])

    # No byte visible until IFR/IRA path refreshes (queue -> latch happens on read)
    assert io.via2.ifr & 0x02 == 0

    ifr = io.read(VIA2_BASE + REG_IFR * STRIDE, 1)
    assert ifr & 0x02 == 0x02  # CA1 pending

    data = io.read(VIA2_BASE + REG_ORA_IRA * STRIDE, 1)
    assert data == 0xF4

    # After IRA read, CA1 cleared and next byte becomes pending.
    ifr2 = io.read(VIA2_BASE + REG_IFR * STRIDE, 1)
    assert ifr2 & 0x02 == 0x02
    data2 = io.read(VIA2_BASE + REG_ORA_IRA * STRIDE, 1)
    assert data2 == 0x00

    # Queue empty -> no pending byte.
    ifr3 = io.read(VIA2_BASE + REG_IFR * STRIDE, 1)
    assert ifr3 & 0x02 == 0x00


if __name__ == "__main__":
    # Can also be run without a test program.
    test_cops_byte_queue_delivers_via_ifr_and_ira()
    print("ok")
