"""Saves the board that is open in KiCad, opens it in EECaS, and reads it again when EECaS is closed."""
import json
import os
import subprocess
import sys


def content(path):
    with open(path, "rb") as file:
        return file.read()


def plain_environment():
    """KiCad brings libraries and a Python of its own, which another program must not get."""
    return {k: v for k, v in os.environ.items() if not k.startswith(("PYTHON", "KICAD_API")) and k not in ("LD_LIBRARY_PATH", "VIRTUAL_ENV")}


def edit(board, program):
    path = os.path.join(board.get_project().path, os.path.basename(board.name))
    board.save()
    before = content(path)
    # KiCad would show what EECaS prints as warnings.
    subprocess.run(program + [path], env=plain_environment(), check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if content(path) == before:
        return False
    board.revert()
    return True


def main():
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "eecas.json"), encoding="utf-8") as file:
        program = json.load(file)["program"]
    from kipy import KiCad
    edit(KiCad().get_board(), program)


if __name__ == "__main__":
    try:
        main()
    except Exception as error:  # KiCad shows what is written here
        sys.exit("EECaS: %s" % error)
