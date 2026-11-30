#!/bin/bash
# Builds the flash image of every run in ../list.txt and ../list-long.txt into hex/<label>.hex (the images are checked in:
# run.sh needs no RISC-V compiler). Usage: bash tb/pins/firmware/build.sh [TOOLCHAIN=riscv64-unknown-elf-]
set -eu
for a in "$@"; do case $a in *=*) export "${a%%=*}=${a#*=}";; esac; done
D=$(cd "$(dirname "$0")" && pwd)
TOOLCHAIN=${TOOLCHAIN:-riscv64-unknown-elf-}; CC=${TOOLCHAIN}gcc; OC=${TOOLCHAIN}objcopy
FLAGS="-march=rv32imac_zicsr_zifencei -mabi=ilp32 -static -std=gnu99 -O2 -mcmodel=medany -fvisibility=hidden"
FLAGS="$FLAGS -nostdlib -nostartfiles -DBOOT_CLEAR_MSCRATCH -T $D/link.ld -I$D"
mkdir -p "$D/hex" "$D/elf"
while IFS='|' read -r label prog div cf pa; do
  case $label in ''|'#'*) continue;; esac
  # MB_DIV empty: the program reports on its own (tt_pins, tt_reboot); '-': mailbox frames on the UART at the
  # program's own divisor; a number: mailbox frames, and the program sets that UART divisor.
  df=""; [ -n "$div" ] && df="-DMB_UART -DUART_DIV_RESET=34"; [ -n "$div" ] && [ "$div" != - ] && df="$df -DMB_DIV=$div"
  $CC $FLAGS $df $cf "$D/$prog.S" -o "$D/elf/$label.elf"
  $OC -O verilog -j .text.init -j .text -j .rodata --change-addresses=-0x20000000 "$D/elf/$label.elf" "$D/hex/$label.hex"
done < <(cat "$D/../list.txt" "$D/../list-long.txt")
rm -rf "$D/elf"
echo "built $(ls "$D/hex" | wc -l) images in $D/hex"
