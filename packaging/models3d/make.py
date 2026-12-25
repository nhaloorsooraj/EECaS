"""Makes app/libraries/models3d: STEP models of the parts that EECaS makes itself, so that they are there without KiCad.
   python make.py BOARDS KICAD_CLI        with the Python of KiCad 10, and KICAD10_3DMODEL_DIR set
BOARDS is a copy of https://github.com/sabogalc/KiCad-Arduino-Boards. Parts are copied from KiCad's library. The Arduino boards are
drawn there with USB-C: here they get the sockets of the real ones. 0 of a model is pad 1, as in KiCad's footprints."""
import concurrent.futures
import glob
import gzip
import os
import re
import subprocess
import sys
import tempfile

import pcbnew

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "../../app/libraries/models3d")
LIBRARY = os.environ["KICAD10_3DMODEL_DIR"]
PARTS = ["Resistor_THT.3dshapes/R_Axial_DIN0207_L6.3mm_D2.5mm_P%smm_Horizontal" % p for p in ("7.62", "10.16")]
PARTS += ["%s_SMD.3dshapes/%s_%s" % (kind, short, size) for kind, short in (("Resistor", "R"), ("Capacitor", "C"), ("LED", "LED"))
          for size in ("0603_1608Metric", "0805_2012Metric", "1206_3216Metric")]
PARTS += ["LED_THT.3dshapes/LED_D3.0mm", "LED_THT.3dshapes/LED_D5.0mm", "Button_Switch_THT.3dshapes/SW_PUSH_6mm", "Package_TO_SOT_THT.3dshapes/TO-92_Inline",
          "Package_TO_SOT_THT.3dshapes/TO-220-3_Vertical", "Package_TO_SOT_SMD.3dshapes/SOT-23", "Capacitor_THT.3dshapes/C_Disc_D5.0mm_W2.5mm_P5.00mm",
          "Capacitor_THT.3dshapes/CP_Radial_D5.0mm_P2.50mm", "Module.3dshapes/RaspberryPi_Pico_H"]
PARTS += ["Package_DIP.3dshapes/DIP-%d_W%smm" % (n, "7.62" if n <= 28 else "15.24") for n in (6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 28, 32, 40)]
PARTS += ["Package_SO.3dshapes/" + s for s in ("SOIC-8_3.9x4.9mm_P1.27mm", "SOIC-14_3.9x8.7mm_P1.27mm", "SOIC-16_3.9x9.9mm_P1.27mm", "SOIC-18W_7.5x11.6mm_P1.27mm",
          "SOIC-20W_7.5x12.8mm_P1.27mm", "SOIC-24W_7.5x15.4mm_P1.27mm", "SOIC-28W_7.5x17.9mm_P1.27mm")]
PARTS += ["Connector_PinHeader_2.54mm.3dshapes/PinHeader_1x%02d_P2.54mm_Vertical" % n for n in range(1, 41)]
PARTS += ["Connector_PinHeader_2.54mm.3dshapes/PinHeader_2x%02d_P2.54mm_Vertical" % n for n in range(2, 21)]
PARTS += ["Connector_JST.3dshapes/JST_XH_B%dB-XH-A_1x%02d_P2.50mm_Vertical" % (n, n) for n in range(2, 13)]

MICRO, MINI = "Connector_USB.3dshapes/USB_Micro-B_Molex_47346-0001.step", "Connector_USB.3dshapes/USB_Mini-B_Lumberg_2486_01_Horizontal.step"
USB_B = os.path.join(HERE, "usb_b.step")
# name: file, where pad 1 is in it, turn, socket, how far 0 of the socket is from the edge of the board (mm, + is outside)
BOARDS = {
    "Arduino_UNO_R3": ("Uno/Arduino Uno/Arduino UNO", (142.1511, 129.1336), 0, USB_B, 6.35),
    "Arduino_Leonardo": ("Arduino Leonardo/Arduino Leonardo", (142.1511, 129.1336), 0, MICRO, -2.67),
    "Arduino_Mega2560_R3": ("Arduino Mega 2560/Arduino Mega 2560", (125.6667, 129.1208), 0, USB_B, 6.35),
    "Arduino_Nano": ("Arduino Nano/Arduino Nano", (166.2811, 97.3836), 90, MINI, -4.3),
    "Arduino_Micro": ("Arduino Micro/Arduino Micro", (128.1811, 109.0676), -90, MICRO, -2.67),
}
GREEN, TEAL = rb"0\.3133\d*,\s*0\.4845\d*,\s*0\.4100\d*", b"0.,0.38,0.42"      # the mask as KiCad has it, and of the real boards


def pack(name, data):
    # No time of day inside, so that the same model is the same file.
    os.makedirs(os.path.dirname(os.path.join(OUT, name)), exist_ok=True)
    with open(os.path.join(OUT, name + ".stpz"), "wb") as file:
        file.write(gzip.compress(data, 9, mtime=0))


def model_of(path, x=0.0, y=0.0):
    model = pcbnew.FP_3DMODEL()
    model.m_Filename = path if os.path.isabs(path) else os.path.join(LIBRARY, path)
    model.m_Offset = pcbnew.VECTOR3D(x, y, 0)
    return model


def prepare(boards, name, folder):
    source, home, turn, socket, out_by = BOARDS[name]
    source = os.path.join(boards, "KiCad Projects", source + ".kicad_pcb")
    board = pcbnew.LoadBoard(source)
    edge = board.GetBoardEdgesBoundingBox()
    missing = []
    for part in board.GetFootprints():
        models = list(part.Models())
        part.Models().clear()
        if re.search("USB_C", part.GetFPIDAsString()):
            at = pcbnew.ToMM(part.GetPosition().x)
            # The part is turned by -90 degrees: its own Y goes to the left, over the edge.
            part.Models().append(model_of(socket, 0, -(at - pcbnew.ToMM(edge.GetLeft()) + out_by)))
            continue
        for model in models:
            path = re.sub(r"^\$\{KICAD\d_3DMODEL_DIR\}/", "", model.m_Filename)
            path = path.replace("${KIPRJMOD}", os.path.dirname(source))
            path = os.path.join(LIBRARY, re.sub(r"\.wrl$", ".step", path))
            if not os.path.isfile(path):
                missing.append(path)
                continue
            model.m_Filename = path
            part.Models().append(model)
    pivot = pcbnew.VECTOR2I_MM(*home)
    for item in list(board.GetFootprints()) + list(board.GetDrawings()):
        item.Rotate(pivot, pcbnew.EDA_ANGLE(turn, pcbnew.DEGREES_T))
    for item in list(board.GetTracks()) + list(board.Zones()):
        board.Delete(item)
    to = os.path.join(folder, name + ".kicad_pcb")
    pcbnew.SaveBoard(to, board)
    return to, home, missing


def export(cli, name, file, home):
    step = file[:-10] + ".step"
    run = subprocess.run(cli + ["pcb", "export", "step", "-f", "--no-dnp", "--user-origin", "%fx%fmm" % home, "-o", step, file], capture_output=True, text=True)
    with open(step, "rb") as got:
        data = got.read()
    problems = [line for line in run.stdout.splitlines() if "not" in line.lower()]
    # Name, time and place on this computer are nobody's business.
    data = re.sub(rb"FILE_NAME\(.*?\);", b"FILE_NAME('%s.step','',(''),(''),'','','');" % name.encode(), data, count=1, flags=re.S)
    data, found = re.subn(GREEN, TEAL, data)
    if found != 1:
        problems.append("the colour of the board was not found")
    return data, problems


def main():
    boards, cli = sys.argv[1], sys.argv[2:]
    for part in PARTS:
        with open(os.path.join(LIBRARY, part + ".step"), "rb") as file:
            pack(part, file.read())
    with tempfile.TemporaryDirectory() as folder, concurrent.futures.ThreadPoolExecutor(3) as pool:
        ready = {name: prepare(boards, name, folder) for name in BOARDS}
        done = {name: pool.submit(export, cli, name, ready[name][0], ready[name][1]) for name in BOARDS}
        for name in BOARDS:
            data, problems = done[name].result()
            pack("Module.3dshapes/" + name, data)
            print(name, len(data), "missing:", ready[name][2], problems)


main()
