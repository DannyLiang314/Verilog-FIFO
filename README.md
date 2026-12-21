# Parameterised Synchronous FIFO (Verilog + SystemVerilog verification)

A synchronous first-in-first-out buffer written in Verilog, verified with a
self-checking SystemVerilog testbench, and implemented on an AMD Artix-7 FPGA.

| | |
|---|---|
| **Design** | Any `DEPTH` ≥ 1 (including non-powers of two), any `WIDTH`, wrap-bit pointers, registered output |
| **Verification** | Reference-model scoreboard, constrained-random stimulus, 9 assertions, covergroups with cross coverage |
| **Results** | 16 width/depth configurations pass, 100% functional coverage, 3 of 3 injected bugs caught |
| **FPGA** | Artix-7 xc7a35t-1: 19 LUTs, 18 FFs, 0 BRAM, ~344 MHz Fmax after place-and-route |

---

## Repository layout

```
fifo/
├── rtl/fifo.v        FIFO design (Verilog-2001)
├── tb/tb_fifo.sv     Self-checking testbench (SystemVerilog)
└── sim/run.ps1       Runs the testbench across several depths in Vivado xsim
```

---

## Interface

```verilog
fifo #(.WIDTH(8), .DEPTH(16)) u_fifo (
    .clk(clk), .rst(rst),
    .wr_en(wr_en), .din(din),
    .rd_en(rd_en), .dout(dout),
    .full(full), .empty(empty)
);
```

| Port | Dir | Width | Description |
|---|---|---|---|
| `clk` | in | 1 | Clock (both sides use the same clock) |
| `rst` | in | 1 | Synchronous, active-high reset. Empties the FIFO |
| `wr_en` | in | 1 | Write request. Ignored while `full` |
| `din` | in | `WIDTH` | Write data |
| `rd_en` | in | 1 | Read request. Ignored while `empty` |
| `dout` | out | `WIDTH` | Read data, valid **one clock after** an accepted read. Holds its value otherwise |
| `full` | out | 1 | No free slots |
| `empty` | out | 1 | No stored words |

| Parameter | Default | Description |
|---|---|---|
| `WIDTH` | 8 | Bits per word |
| `DEPTH` | 16 | Number of words. Any value ≥ 1 |

### Behaviour
- A write is accepted when `wr_en && !full`, and a read when `rd_en && !empty`.
  Writing to a full FIFO or reading from an empty one is ignored, so the FIFO
  cannot overflow or underflow.
- A read and a write can both be accepted in the same cycle.
- When **full**, a simultaneous read and write accepts only the read. When
  **empty**, it accepts only the write. The flags depend only on the current
  state, never on `rd_en`/`wr_en`, which keeps inputs off the flag logic.

---

## Design

### Wrap-bit pointers
The write and read pointers are each `AW + 1` bits wide, where
`AW = $clog2(DEPTH)` (clamped to 1 for `DEPTH = 1`). The lower `AW` bits select
a memory location. The extra top bit flips every time the pointer wraps, so it
counts laps:

- **empty**: the pointers are completely equal (same location, same lap)
- **full**: the locations are equal but the lap bits differ (the writer is one
  lap ahead)

This avoids both a separate occupancy counter and a permanently unused slot.

### Any depth
For a power-of-two depth a plain `+1` wraps on its own. For other depths it
would step past the end of the memory. The `next_ptr` function wraps
explicitly: when the location reaches `DEPTH-1` it returns to 0 and flips the
lap bit. This makes depths such as 3, 5 and 12 work correctly.

### RAM-friendly coding
- `dout` is registered (synchronous read), so synthesis can map the memory onto
  distributed RAM or block RAM instead of flip-flops.
- The memory is not reset; only the pointers are. Equal pointers mean "empty"
  whatever the memory holds.

---

## Verification

`tb/tb_fifo.sv` decides PASS or FAIL by itself.

### Reference model and scoreboard
- A SystemVerilog queue models the FIFO: `push_back` on an accepted write,
  `pop_front` on an accepted read.
- The model decides acceptance from its own size, never from the DUT's
  `full`/`empty`, so a wrong flag cannot hide itself.
- `dout` is compared with the expected value one cycle after each read, matching
  the read latency.
- Inputs are driven on the falling edge and checked on the rising edge to avoid
  races.

### Constrained-random stimulus
A `stimulus` class randomises `wr_en`, `rd_en` and `data` each cycle:
- weighted `dist` constraints set the read/write mix per phase
- data is biased towards all-zeros and all-ones (10% each), values that pure
  random data would almost never produce
- every `randomize()` result is checked

The test runs five phases:

| Phase | Write / read % | Length (cycles) | Purpose |
|---|---|---|---|
| 1 | 50 / 50 | 4·DEPTH + 100 | Balanced traffic |
| 2 | 80 / 20 | 4·DEPTH + 100 | Fill up, then stay full (overflow attempts) |
| 3 | 20 / 80 | 4·DEPTH + 100 | Drain, then stay empty (underflow attempts) |
| 4 | 100 / 100 | 200 | Read and write every cycle |
| 5 | 0 / 100 | DEPTH | Final drain (inline `randomize() with {...}`), so every stored word is checked |

### Assertions (9)
- **Immediate (2):** `full` and `empty` match the reference model every cycle.
- **Concurrent SVA (7):**
  - `full` and `empty` are never both high
  - full + write without read → still full next cycle (no overflow)
  - empty + read without write → still empty next cycle (no underflow)
  - a write to an empty FIFO → not empty next cycle
  - a read from a full FIFO → not full next cycle
  - `dout` is stable when no read is accepted
  - reset → `empty = 1`, `full = 0` on the next cycle

### Functional coverage
A covergroup, sampled every cycle, records:
- fill level: empty, full, and in between
- a cross of {empty, full} × `wr_en` × `rd_en`, covering overflow attempts,
  underflow attempts and simultaneous operations at the boundaries
- all-zeros and all-ones data actually written

A run fails if coverage is below 100%, if any check or assertion fails, or if
data is left unchecked in the model at the end.

### Results
All 16 configurations pass with **100% functional coverage**:
`DEPTH` ∈ {1, 2, 3, 5, 12, 16, 64, 256} × `WIDTH` ∈ {8, 32}, about 17,000
constrained-random cycles in total.

The testbench was also run against three deliberately broken copies of the
design. It failed on each one:

| Injected bug | Caught by |
|---|---|
| `!full` guard removed from the write | overflow assertions |
| `empty` ignores the wrap bit | flag assertions |
| `dout` updates on any `rd_en` | `dout`-stable assertion |

---

## FPGA implementation

Vivado 2026.1, Artix-7 **xc7a35tcpg236-1**, `WIDTH = 8`, `DEPTH = 16`.

| Resource | Used | Notes |
|---|---|---|
| LUTs | 19 | 6 as distributed RAM (the 16×8 memory), 13 as logic |
| Flip-flops | 18 | `wr_ptr` (5) + `rd_ptr` (5) + `dout` (8) |
| Block RAM | 0 | 128 bits is too small to justify an 18 Kb block RAM |

| Clock constraint | WNS | Fmax ≈ 1 / (period − WNS) |
|---|---|---|
| 3.2 ns (312.5 MHz) | +0.297 ns | **~344 MHz** |

The Fmax figure is register-to-register (no I/O delay constraints). The critical
path runs from `rd_ptr` through the `full` comparison to the distributed RAM's
write enable: 2 LUT levels, about 70% routing delay.

Constraint used:
```tcl
create_clock -period 3.200 -name clk [get_ports clk]
```

---

## Running the simulation

Requires the Vivado simulator (`xvlog`, `xelab`, `xsim`). Tested with Vivado
2026.1 on Windows.

### Using the script
```powershell
cd fifo\sim
.\run.ps1                  # depths 1,2,3,5,12,16,64,256 at WIDTH=8, random seed
.\run.ps1 -Width 32        # different data width
.\run.ps1 -Depths 3,16     # selected depths only
.\run.ps1 -Seed 7          # reproduce a run (the seed is printed every time)
```
The script prints a PASS/FAIL table and exits with code 1 if any depth fails.
Edit `$bin` at the top of `run.ps1` if Vivado is installed somewhere other than
`D:\AMDtools\2026.1\Vivado\bin`.

### Manually
```powershell
xvlog rtl/fifo.v
xvlog -sv tb/tb_fifo.sv
xelab tb_fifo -s tb_d12 -generic_top "WIDTH=8" -generic_top "DEPTH=12"
xsim tb_d12 -R -sv_seed 7
```
On Windows, pass each `-generic_top` value with literal quotes around it (for
example `'"DEPTH=12"'` in PowerShell). Otherwise `xelab.bat` splits the
argument at the `=`.

### In the Vivado GUI
Add `rtl/fifo.v` as a design source and `tb/tb_fifo.sv` as a simulation source,
with `tb_fifo` as the simulation top. The full test is longer than the default
1000 ns run time, so type `run all` in the Tcl console, or set
`xsim.simulate.runtime` to `all`.

---

## Possible improvements
- Register the `full`/`empty` flags (computed from the next pointer values) to
  take the comparison off the critical path.
- Add almost-full / almost-empty thresholds.
- Extend to an asynchronous (dual-clock) FIFO with Gray-code pointers and
  synchronisers.
