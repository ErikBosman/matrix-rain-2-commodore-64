#!/bin/sh
# requires: 64tass, c1541 (VICE), python3
set -e
cd "$(dirname "$0")"
python3 mkcharset.py
64tass -q -Wall -Wno-implied-reg --cbm-prg -a matrix2.asm -o matrix2.prg
c1541 -format "matrix rain 2.0,64" d64 matrix-rain-2.0.d64 -write matrix2.prg "matrix rain 2.0" -list
