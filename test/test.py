# SPDX-License-Identifier: Apache-2.0

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge

H_TOTAL = 800  # clocks per line
H_SYNC = 96    # clocks that hsync stays low


@cocotb.test()
async def test_project(dut):
    # 40 ns period = 25 MHz
    cocotb.start_soon(Clock(dut.clk, 40, unit="ns").start())

    # Reset the design
    dut.ena.value = 1
    dut.ui_in.value = 0
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10)
    dut.rst_n.value = 1

    # The bidirectional pins are unused, so they must all be 0
    await FallingEdge(dut.clk)
    assert int(dut.uio_out.value) == 0
    assert int(dut.uio_oe.value) == 0

    # Record hsync (bit 7) and vsync (bit 3) for three lines.
    # Sampling on the falling edge means the outputs have settled.
    hsync, vsync = [], []
    for _ in range(3 * H_TOTAL):
        await FallingEdge(dut.clk)
        out = int(dut.uo_out.value)
        hsync.append((out >> 7) & 1)
        vsync.append((out >> 3) & 1)

    # Positions where hsync goes low (start of a pulse) and high (end)
    starts = [i for i in range(1, len(hsync)) if hsync[i - 1] and not hsync[i]]
    ends = [i for i in range(1, len(hsync)) if not hsync[i - 1] and hsync[i]]

    assert len(starts) == 3, f"expected 3 hsync pulses, got {len(starts)}"
    assert starts[1] - starts[0] == H_TOTAL
    assert starts[2] - starts[1] == H_TOTAL
    assert ends[0] - starts[0] == H_SYNC

    # We are still near the top of the screen, so no vsync pulse yet
    assert all(vsync), "vsync went low too early"
