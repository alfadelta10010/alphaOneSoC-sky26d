# Pin-level SoC programs, formal checks and riscv-formal

This directory holds checks that sit beside the TinyTapeout cocotb tests in
`test/`. None of them runs in TinyTapeout's CI; run them by hand.

* `tb/pins/` -- the whole chip through its 24 pins, clk and rst_n, on the
  RTL or on the hardened netlist: `tb_tt_um.v` with the demo board's devices
  around the pins (the QSPI Pmod model of `test/`, the RP2350's UART, the
  PmodOLEDrgb's SSD1331, the PmodKYPD, a SNES gamepad and an SD card) and the
  SoC programs in `tb/pins/firmware/`, one run per line of
  `tb/pins/list.txt` (and `list-long.txt` for the long ones).
* `tb/formal/` -- property harnesses (`*_props.sv`) for the core
  (`fyracore`), the CSR block, the multiplier/divider, the instruction cache,
  the memory controller with the QSPI controller (streaming on, off and
  toggling; PSRAM line bursts), the QSPI controller's own pin-level rules
  including the DDR read, the SoC bus, the PLIC, the 16550A UART, the pinmux,
  the PWM, the gamepad receiver, the SPI controller and the system
  controller.
* `tb/rvfi/` -- the core's RVFI port (compiled only under `RISCV_FORMAL`,
  zero area when it is off) and the riscv-formal wrapper, check list
  (`checks.cfg`), runner and fault runner. `RESULTS.md` has the recorded
  results and what is not covered.
* `tb/mutate/mutants.py` -- the fault catalogue (data only).
  `tb/formal/run.sh --nonvac` and `tb/rvfi/mutants.sh` read it to build the
  broken copies.

**Status, on this repository's RTL.** `tb/pins/run.sh`: all 41 runs of
`list.txt` and both of `list-long.txt` PASS on the RTL, and 15 of them
(`tt_pins.0`, `tt_reboot.0`, `uart_echo`, `oled_spi`, `keypad`,
`clint_decode`, `syscon_regs`, `syscon_wdt`, `sd_cs`, `pinmux`, `plic_uart`,
`gamepad`, `gpio_irq`, `cache_ctl`, `ddr_flash.1`) PASS on the hardened
netlist that TinyTapeout's GL test uses, at the same clock counts as on the
RTL (`tt_pins` and `tt_reboot` count one clock more: the netlist's flops
start at X). `tb/formal/run.sh` (sby): every one of the 59 default harnesses
gives its recorded verdict (PROVED, BOUNDED or COVERED, none FAILED), and
`--nonvac` rejects all 172 broken copies (NONVAC-OK). `tb/rvfi/run.sh`: a
10-check subset (`insn_add`, `insn_lw`, `insn_sw`, `insn_c_jal`, `insn_mul`,
`insn_divu`, `ill`, `reg`, `pc_fwd`, `causal`, each `_ch0`; `reg`, `pc_fwd`
and `causal` with `SOLVER=bmc3`, the rest with yices) PASS, BOUNDED;
`tb/rvfi/RESULTS.md` has the whole list.

## The pin-level programs (`tb/pins/`)

Every run boots a program from the Pmod model's flash and reports over the
UART: `tt_pins` and `tt_reboot` on their own, the others in mailbox frames
(`firmware/periph.h`: a cue the bench acts on at the pins, a value to check,
and the end). After the end the bench checks that the chip powered off (every
bidirectional pin released, `uo_out` at its reset value, held for 200 clocks).
What each program does and what the bench checks is in the program's header
and in `tb_tt_um.v`. In short:

| Runs | What |
|------|------|
| `tt_pins.0-2`, `tt_reboot.0-1` | the reset at the pins (clock stopped, mid-read, runt pulse), the straps, GPIO, the UART, a syscon reboot at the pins; at three Pmod timings, with and without the `ui_in[0]` strap |
| `uart_hello`, `uart_echo`, `uart_linux`, `plic_uart` | the 16550A UART: transmit at the reset divisor, echo with flow control, the register accesses of Linux's 8250 driver, and the Linux interrupt sequences end to end (PLIC source 1) |
| `oled_spi`, `keypad`, `irq_stall`, `periph_access` | the SSD1331 brought up through the SPI controller, the PmodKYPD scanned through GPIO, timer interrupts while a store is held by a peripheral's back-pressure, every access shape the core can make at the peripherals |
| `clint_decode`, `syscon_*` | only a store to the CLINT writes the CLINT; the syscon's registers, reboot, straps, failure code, watchdog (also between the two halves of a split fetch), power-off and pin reset |
| `sd_cs`, `pinmux`, `pwm_linux`, `pwm_timer`, `gamepad`, `gpio_irq`, `cache_ctl`, `reboot_dirty` | the SD CS# pin, every pinmux code, the PWM as Linux's pwm-sifive drives it, the PWM's removed features (no interrupt may pend), the gamepad receiver and its interrupt, GPIO input interrupts through the PLIC, `CACHE_CTL` and the cache's capacity, a reboot with every new block left dirty |
| `ddr_flash.0-2`, `ddr_sweep.*` | DDR flash reads at three capture points, and the boot-time capture sweep with its SDR fallback at seven Pmod timings |
| `sd_init`, `audio` (`list-long.txt`) | an SD card brought up the way Linux's mmc_spi does it, with block reads, a write and CRC16 checks; the eleven PWM1 tones, every period measured |

    bash tb/pins/run.sh                         # the RTL, every run of list.txt (JOBS=2 by default)
    bash tb/pins/run.sh ONLY='^syscon_'         # some of them
    bash tb/pins/run.sh LONG=1 MAX_CYCLES=200000000      # sd_init and audio
    bash tb/pins/run.sh GATES=test/gate_level_netlist.v PDK_ROOT=<dir>   # the hardened netlist

The flash images are checked in (`firmware/hex/`);
`bash tb/pins/firmware/build.sh` rebuilds them with a RISC-V GCC
(`TOOLCHAIN=riscv64-unknown-elf-` by default). The bench reads the pins
only, with three exceptions: on the RTL (not on a netlist) it checks that
`QSPI_CFG.STREAM` follows the no-stream strap; `reboot_dirty` reads the
instruction cache's enable flop after the reboot; and `CACHE_EN=1` forces that
flop on after every reset. The last two name the flop in a netlist too.

## Tools

The OSS CAD Suite (https://github.com/YosysHQ/oss-cad-suite-build) provides
yosys, sby, bitwuzla, yices and boolector. Source its `environment` file, or
put its `bin` directory in `FORMAL_BIN` for `tb/formal/run.sh`. riscv-formal
(https://github.com/YosysHQ/riscv-formal) is cloned by `tb/rvfi/run.sh` to
`build/riscv-formal` at the pinned commit, or pass `RVFORMAL=<checkout>`.
`tb/pins/` needs Icarus Verilog (12 or 13).

## Running the formal checks

    bash tb/formal/run.sh                      # every default harness
    bash tb/formal/run.sh csr core_fetch bus   # some of them
    bash tb/formal/run.sh --table              # the default list
    FORMAL_ENGINE=sby bash tb/formal/run.sh    # with sby instead of yosys's sat
    bash tb/formal/run.sh --nonvac csr         # the broken copies must FAIL
    iverilog -g2012 -DDFN=4 -o bounds_tb src/mem_ctrl.v src/qspi_ctrl.v \
        tb/formal/bounds_tb.v && vvp bounds_tb # measured latencies, not a proof

    bash tb/rvfi/run.sh --list                 # the riscv-formal checks
    ONLY=insn_add_ch0 bash tb/rvfi/run.sh      # one check
    bash tb/rvfi/run.sh RVFORMAL=<checkout>    # the whole list (long)
    bash tb/rvfi/mutants.sh <ID> <check>...    # a fault must make a check FAIL
    bash tb/rvfi/zero_area.sh <git revision>   # RVFI port adds no logic when off

Each harness is proved by k-induction or by pdr from a free power-up state
(verdict PROVED), checked by bounded model checking from reset (verdict
BOUNDED), or is a cover (verdict COVERED). `run.sh` is the driver; a sidecar
`<name>.conf` adds a harness, and `<name>.nonvac` lists broken copies of the
RTL that the harness must reject. `bounds_tb.v` is not a harness: it measures
the memory path's latencies (LP LF S LD LI) by random simulation.

## Verdict words

* `PROVED` -- k-induction closed (length 1 unless the harness says more), pdr
  closed from a free power-up state, or a structural walk found nothing.
* `BOUNDED` -- no counterexample within the stated depth from reset; not a proof
  for longer histories. Every riscv-formal PASS is BOUNDED.
* `COVERED k/k` -- every cover point of the harness was reached.
* `FAILED` -- a counterexample exists.
* `ERROR` -- no verdict (tool error, timeout, or an undriven/implicit wire in a
  harness). It never counts as a pass or as a kill.
* `NONVAC-OK` -- every broken copy was rejected; `NONVAC-MISS` -- one was not,
  so the harness may be vacuous.

`src/fyracore.v` also builds without the port: `tb/rvfi/strip_ifdef.py` removes
the `RISCV_FORMAL` regions and the result must equal the file as built for the
chip.
