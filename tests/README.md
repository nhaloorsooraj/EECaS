# Tests of the RP2040 emulator

| Here | What it is |
|---|---|
| `run_tests.sh` | Runs the programs in `prebuilt` and checks what they print |
| `equiv.sh` | Runs each program in the fast and in the exact way, and compares every instruction and pin |
| `vcd_ws2812.py` | Checks the signal for WS2812 lamps in a recorded file |
| `strange_firmware.c`, `strange/` | Damaged programs and 3D models. `ctest` checks that they are refused and stop nothing |
| `prebuilt/` | Finished programs, so that no Pico SDK is needed |
| `firmware/` | Their source. `CMakeLists.txt` in it builds them with the Pico SDK |

The tests of the whole program are in [`app/tests`](../app/tests).
