# Code from KiCad

The workbench draws and moves tracks with KiCad's own router (PNS, "push and shove"), and its calculator uses KiCad's formulas. Barcodes come from the Zint library that KiCad uses. This folder holds all of it and what it needs.
It becomes three programs, `app/bin/pns_router`, `app/bin/kicad_calc` and `app/bin/barcode`, which the workbench starts and talks to over stdin and stdout.

- **Source:** KiCad 11.0.0-rc1, <https://gitlab.com/kicad/code/kicad>
- **Licence:** GPL, version 3 or later, see [LICENSE](LICENSE). That is why the workbench as a whole is GPL too. The authors are named at the top of every file.
  `thirdparty/` has its own licences: Clipper2 is under the Boost licence, rtree is in the public domain, Zint is under the GPL 3 as KiCad says in its folder, and its backend files carry the BSD licence

## Where things are

| Here | In KiCad | Changed |
|---|---|---|
| `router/` | `pcbnew/router/` | 4 files, see below. Without `pns_kicad_iface`, `pns_logger` and the `*_tool*` files: those belong to KiCad's windows |
| `router/length_delay_calculation.cpp` | `pcbnew/length_delay_calculation/` | only the functions that the router calls (lines 95-207 and 865-990) |
| `kimath/` | `libs/kimath/` | 1 file, see below |
| `core/include/` | `libs/core/include/` | no |
| `include/` | `include/`, and `pcb_track_types.h` from `pcbnew/` | no |
| `thirdparty/` | `thirdparty/` | no |
| `calculator/transline_calculations/` | `common/transline_calculations/` | no |
| `calculator/iec60664.cpp`, `.h` | `pcb_calculator/calculator_panels/` | no |
| `calculator/main.cpp` | - | ours: reads the values and prints the results |
| `../app/calculator/calculations.gd` | `pcb_calculator/calculator_panels/` | the formulas and tables of the small pages, written again in GDScript |
| `thirdparty/zint/backend/` | `thirdparty/zint/backend/` | no |
| `barcode/barcode.c` | - | ours: prints the squares of a barcode. `app/pcb/barcode.gd` draws them |
| `shim/` | - | ours: small stand-ins for wxWidgets and for KiCad's board classes |
| `../app/pcb/newstroke.gd` | `common/newstroke_font.cpp` | the table of KiCad's letters as a GDScript list. GPL, by Vladimir Uryvaev and others |
| `pns_server.cpp` | in place of `pcbnew/router/pns_kicad_iface.cpp` | ours: the board, the rules and the commands. They are described at its top |
| `test.txt`, `test.cmake` | - | ours: the check that CTest runs |

Changes in copied files:

| File | Change |
|---|---|
| `router/pns_helpers.cpp`, `.h` | `SnapToNearestTrack` taken out, it needs KiCad's board |
| `router/pns_tracks_spreader.cpp` | `#include <ranges>` added |
| `router/pns_shove.cpp` | `.c_str().AsChar()` is now `.c_str()`. Pads and holes are not cast to `LINKED_ITEM` any more |
| `kimath/src/math/util.cpp` | `kimathLogDebug` does nothing |

## How the workbench uses it

`app/pcb/track_router.gd` describes the board when a track is started, sends the mouse, and puts the answer on the board.
`app/pcb/pcb_canvas.gd` draws what it shows on the way. The windows of KiCad (wxWidgets) cannot run in Godot, so buttons and panels are ours.

## Build

- All systems: `cmake -S . -B build && cmake --build build --config Release` in the main folder. Needs a C++20 compiler
- Windows with MinGW: `build.bat`. It builds the router only if `app\bin\pns_router.exe` is missing

Built with MinGW and Visual Studio 2022. Not tried on Linux yet.

## Taking a newer KiCad

1. Copy the folders of the table again, and make the changes of the second table.
2. Build. What is missing belongs in `shim/`, with KiCad's default values.
3. `ctest --test-dir build -C Release -R router`, then `app\tests\run_tests.bat track_router`.

## Not there yet

Round corners, delay instead of length, and one's own rules (only the distances of net classes).
