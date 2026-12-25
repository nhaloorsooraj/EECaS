# 5. Projects and files

## 5.1 The project file

**File > Save Project** writes one file with the ending `.prj`. It is the only file that keeps everything:

| Kept in | Playground | Schematic, all sheets | Board | Programs of the chips | Probes |
|---|---|---|---|---|---|
| `.prj` | yes | yes | yes | yes | yes |
| KiCad files | no | yes | yes | no | no |
| `.ply` | yes | no | no | yes | yes |
| `.sch` | no | yes | no | no | yes |
| `.pcb` | no | no | yes | no | no |

CAUTION: EECaS does not save the project by itself. A dot after the name in the title bar means that there are changes that are not saved. EECaS asks before it closes such a project or opens another one.

While there are changes that are not saved, EECaS writes a recovery copy every 3 minutes, in a folder of its own. If it ends without closing the project, as in a crash or a power cut, it offers the copy at the next start:

| Button | What it does |
|---|---|
| Recover | Opens the copy. Save it to keep it. The copy of a KiCad project opens as a new project, and Save asks for a name |
| Later | Asks again at the next start |
| Delete the copy | Removes it for good |

**Edit > Preferences** sets the minutes, or switches the copies off.

NOTE: `.ply`, `.sch` and `.pcb` write only one drawing. The project counts as not saved afterwards.

## 5.2 What can be opened

**File > Open Project**, or drop a file on the window.

| Ending | What happens |
|---|---|
| `.prj` | The project opens |
| `.kicad_sch`, `.kicad_pcb`, `.kicad_pro` | The KiCad project opens, with the schematic and the board of the same name |
| `.ply`, `.sch` | One drawing opens. EECaS makes the other one from it |
| `.pcb` | The board opens and goes with the circuit that is open now |
| `.kicad_sym`, `.lib`, `.lbr`, `.kicad_mod` | Symbols and footprints are imported into the library |
| `.kicad_wks` | The drawing sheet opens in the drawing sheet editor |
| Gerber, drill, `.zip`, `.gbrjob` | The files open in the Gerber viewer |
| `.uf2`, `.elf`, `.bin` | The program is loaded into the chosen chip |

A project of 3 MB or more opens in the background, and a window says how far it is.

A project file may only have in it what EECaS writes itself. Any other one is refused, with the message "This file has something in it that EECaS does not write, and was not opened".

## 5.3 KiCad projects

| Item | Rule |
|---|---|
| Versions | Schematics from KiCad 6 to 10 and boards up to KiCad 10. Older schematics must be saved with a newer KiCad first |
| What is saved | Schematics are written in the format of KiCad 9. KiCad 9 and newer open them. A drawing that came from a newer version keeps its version |
| Names | The files `name.kicad_sch`, `name.kicad_pcb`, `name.kicad_pro` and `name.kicad_dru` belong together. EECaS writes all of them |
| Things that EECaS does not know | They stay in the board file as they are. Only what you changed is written anew |
| A board file that is not the one that was opened | It is not overwritten when you save the schematic. The message says so |
| Not kept in KiCad files | Programs, the playground, colours of wires, groups in the schematic, probes |
| Sheets that are used twice | They are saved as two files |

NOTE: Files that EECaS saved were compared with the files of KiCad's own demo projects. They have not been opened in every version of KiCad. Keep a copy of a project that matters before you save it with EECaS.

To change a KiCad project into an EECaS project, choose **File > Save Project As** and a name that ends with `.prj`.

## 5.4 Drawings and lists for others

| Command | Result |
|---|---|
| File > Export Pdf | All sheets in one file. On the PCB and 3D tab: the layers of the board that you choose |
| File > Export Svg | One file for each sheet. On the PCB and 3D tab: the layers of the board that you choose |
| File > Export Netlist | A netlist in KiCad's format, ending `.net` |
| File > Print Drawing | Makes a PDF file and opens it in the program for PDF files. Print it there |
| Inspect > Parts List | The parts with number, value and footprint. **Save as CSV** writes a table |
| Files for the factory | See chapter 14 |

## 5.5 Page settings

**File > Page Settings** changes the paper and what stands in the corner of the sheet: title, date, revision, company and nine comments. The paper can be small, a standard size, or upright.

On the PCB and 3D tab the command changes the page of the board.

**Frame** chooses the frame around the drawing. **Change** opens it in the drawing sheet editor, see 16.3.
