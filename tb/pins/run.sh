#!/bin/bash
# The SoC programs of tb/pins/list.txt through the chip's pins (tb_tt_um.v), on the RTL or on a gate-level netlist.
#
#   bash tb/pins/run.sh                                   # RTL, every run of list.txt
#   bash tb/pins/run.sh ONLY='^syscon_'                   # the runs whose label matches a regex
#   bash tb/pins/run.sh GATES=test/gate_level_netlist.v PDK_ROOT=<dir>   # the same on the hardened netlist
#   options: JOBS=<n> (parallel runs, default 2), OUT=<dir> (default tb/pins/out-rtl or out-gl),
#            MAX_CYCLES=<n> (per run, default 5000000), CACHE_EN=1 (the instruction cache on after every reset),
#            LONG=1 (the runs of list-long.txt instead: give MAX_CYCLES=200000000)
#
# Each run leaves <label>.log and <label>.verdict (PASS / FAIL / TIMEOUT, the cycle count, the wall time) in OUT,
# and OUT/summary. A run passes when the bench prints "PASS tb_tt_um" and no FAIL or ERROR line. The exit status is
# 0 only if every run passed. The gate-level run takes the powered netlist (the one TinyTapeout's GL test uses) and
# the sky130_fd_sc_hd cell models under $PDK_ROOT/sky130A/libs.ref/sky130_fd_sc_hd/verilog; every flop starts at X.
set -u
for a in "$@"; do case $a in *=*) export "${a%%=*}=${a#*=}";; esac; done
D=$(cd "$(dirname "$0")" && pwd); R=$(cd "$D/../.." && pwd)
IVERILOG=${IVERILOG:-iverilog}; VVP=${VVP:-vvp}; JOBS=${JOBS:-2}; MAX_CYCLES=${MAX_CYCLES:-5000000}
GATES=${GATES:-}
if [ -z "$GATES" ]; then
  OUT=${OUT:-$D/out-rtl}
  SRC=$(sed -n '/^ *source_files:/,/^ *[a-z_]*:/s/^ *- *"\{0,1\}\([^" #]*\).*/\1/p' "$R/info.yaml" | sed "s#^#$R/src/#")
  DEFS=""
else
  OUT=${OUT:-$D/out-gl}; : "${PDK_ROOT:?PDK_ROOT=<dir with sky130A> is needed with GATES=}"
  CD=$PDK_ROOT/sky130A/libs.ref/sky130_fd_sc_hd/verilog
  SRC="$CD/primitives.v $CD/sky130_fd_sc_hd.v $(realpath "$GATES") $R/src/rf_top.v"
  DEFS="-DGL_TEST -DFUNCTIONAL -DSIM -DUNIT_DELAY=#1"
  grep -qm1 'VPWR' "$GATES" && DEFS="$DEFS -DUSE_POWER_PINS"
fi
LIST=$D/list.txt; MODELS=""
if [ "${LONG:-0}" = 1 ]; then   # LONG=1: the runs of list-long.txt (the bench built with -DTT_SD and the SD card model)
  LIST=$D/list-long.txt; DEFS="$DEFS -DTT_SD"; MODELS="$D/sd_spi_model.v"; OUT=${OUT%-rtl}; OUT=${OUT%-gl}-long
fi
mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd)
echo "compile: $DEFS" > "$OUT/compile.log"
$IVERILOG -g2012 -I "$R/src" $DEFS -DTCLK_NS=19.0 -o "$OUT/sim" -s tb_tt_um $SRC "$R/test/qspi_pmod_model.v" \
    "$D/rp2350_uart_model.v" "$D/ssd1331_model.v" "$D/keypad_model.v" "$D/gamepad_model.v" "$D/pin_meter.v" \
    $MODELS "$D/tb_tt_um.v" >> "$OUT/compile.log" 2>&1 || { echo "compile failed: $OUT/compile.log"; exit 2; }
run_one() { # label plusargs
  local l=$1 args=$2 s=$SECONDS v c
  [ "${CACHE_EN:-0}" = 1 ] && args="$args +CACHE_EN"
  ( cd "$OUT" && $VVP -n sim +FLASH_FILE="$D/firmware/hex/$l.hex" +RF_X +RF_COLLIDE_X $args +MAX_CYCLES=$MAX_CYCLES > "$l.log" 2>&1 )
  if grep -q '^PASS tb_tt_um' "$OUT/$l.log" && ! grep -qE '^(FAIL|ERROR)' "$OUT/$l.log"; then v=PASS
  elif grep -q '^TIMEOUT' "$OUT/$l.log"; then v=TIMEOUT; else v=FAIL; fi
  c=$(grep -oE '[0-9]+ cycles\)$|stuck at cycle [0-9]+|\(cycle [0-9]+\)' "$OUT/$l.log" | grep -oE '[0-9]+' | tail -1)
  echo "$v ${c:-0} cycles $((SECONDS - s)) s" > "$OUT/$l.verdict"; echo "$l: $(cat "$OUT/$l.verdict")"
}
n=0
while IFS='|' read -r label prog div cf pa; do
  case $label in ''|'#'*) continue;; esac
  [ -n "${ONLY:-}" ] && ! [[ $label =~ $ONLY ]] && continue
  [ -z "$div" ] && args="$pa" || args="+TEST=soc +PROG=$prog${pa:+ $pa}"
  rm -f "$OUT/$label.verdict"
  while [ "$(jobs -rp | wc -l)" -ge "$JOBS" ]; do sleep 2; done
  run_one "$label" "$args" & n=$((n + 1))
done < "$LIST"
wait
{ for v in PASS FAIL TIMEOUT; do echo "$v $(cat "$OUT"/*.verdict 2>/dev/null | grep -c "^$v")"; done
  echo "not PASS:"; grep -L '^PASS' "$OUT"/*.verdict 2>/dev/null | xargs -r -n1 basename | sed 's/\.verdict$//;s/^/  /'
} > "$OUT/summary"
cat "$OUT/summary"
[ "$n" -gt 0 ] && [ "$(grep -l '^PASS' "$OUT"/*.verdict | wc -l)" -eq "$(ls "$OUT"/*.verdict | wc -l)" ]
