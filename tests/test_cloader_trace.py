from lisa_emu.tools.cloader_trace import mmu_diff, m24


def test_mmu_diff_reports_findspar_scratch_segment():
    # Four contexts of 128 segments, all alike but one.
    old = [[(0, 0)] * 128 for _ in range(4)]
    new = [[(0, 0)] * 128 for _ in range(4)]
    old[0][0x29] = (0, 0xC00)
    new[0][0x29] = (0x19, 0x5EB)

    diffs = mmu_diff((False, 0, old), (False, 0, new))

    # The report has to name the segment, its addresses, and the old and the
    # new values.
    assert len(diffs) == 1
    assert diffs[0]["context"] == 0
    assert diffs[0]["seg"] == 0x29
    assert diffs[0]["seg_logical_base"] == "0x520000"
    assert diffs[0]["old_sorg_slim"] == [0, 0xC00]
    assert diffs[0]["new_sorg_slim"] == [0x19, 0x5EB]
    assert diffs[0]["sorg_times_512"] == "0x003200"


def test_m24():
    # Addresses have 24 bits.
    assert m24(0x1000000 + 0x520408) == 0x520408
    assert m24(-1) == 0xFFFFFF
