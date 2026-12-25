# 18. All commands

This chapter lists every command of the menus. The columns **Pl**, **Sch**, **PCB** and **3D** say in which tab a command works. In the others a message says that it does not.

A command that belongs to the drawing, such as **Electrical Check**, works on the schematic when the tab PCB or 3D is shown.

## 18.1 File

| Command | Key | What it does | Pl | Sch | PCB | 3D |
|---|---|---|---|---|---|---|
| New Project | Ctrl+N | Starts an empty project | yes | yes | yes | yes |
| Open Project | Ctrl+O | Opens a project or a single drawing, see 5.2 | yes | yes | yes | yes |
| Start Page | - | Opens the start panel, see 4.7 | yes | yes | yes | yes |
| Save Project | Ctrl+S | Saves under the same name. A new project asks for one | yes | yes | yes | yes |
| Save Project As | Ctrl+Shift+S | Saves under another name or as another kind of file, see 5.1 | yes | yes | yes | yes |
| Page Settings | - | Paper, title and frame of the sheets, or of the board, see 5.5 | yes | yes | yes | yes |
| Export Pdf | - | Sheets or layers of the board as a PDF file | yes | yes | yes | yes |
| Export Svg | - | Sheets or layers of the board as SVG pictures | yes | yes | yes | yes |
| Export Netlist | - | Netlist in KiCad's format | yes | yes | yes | yes |
| Print Drawing | Ctrl+P | Opens the sheets as a PDF file, to print them | yes | yes | yes | yes |
| Quit | Ctrl+Q | Ends EECaS. It asks if something is not saved | yes | yes | yes | yes |

## 18.2 Edit

| Command | Key | What it does | Pl | Sch | PCB | 3D |
|---|---|---|---|---|---|---|
| Undo | Ctrl+Z | Takes the last change back | yes | yes | yes | - |
| Redo | Ctrl+Y | Makes it again | yes | yes | yes | - |
| Cut | Ctrl+X | Copies the selection and deletes it | yes | yes | - | - |
| Copy | Ctrl+C | Copies the selection | yes | yes | - | - |
| Paste | Ctrl+V | Puts the copy on the mouse | yes | yes | - | - |
| Duplicate Selected | Ctrl+D | Copy and paste in one step | yes | yes | yes | - |
| Delete Selected | Del | Deletes the selection | yes | yes | yes | - |
| Select All | Ctrl+A | Selects everything in this tab | yes | yes | yes | - |
| Rotate Left | R | Turns the selection by 90 degrees to the left. In 3D it turns the board | yes | yes | yes | yes |
| Rotate Right | Shift+R | Turns the selection by 90 degrees to the right. In 3D it turns the board | yes | yes | yes | yes |
| Mirror Horizontal | X | Mirrors the selection left and right. On the PCB it puts parts on the other side | yes | yes | yes | - |
| Mirror Vertical | Y | Mirrors the selection up and down. On the PCB it puts parts on the other side | yes | yes | yes | - |
| Find And Replace | Ctrl+F | Finds and replaces texts on all sheets | yes | yes | yes | yes |
| Edit Fields | - | Table with the fields of all parts | yes | yes | yes | yes |
| Number Parts | - | Gives the parts new numbers | yes | yes | yes | yes |
| Net Classes | - | Sizes for groups of nets | yes | yes | yes | yes |
| Preferences | Ctrl+, | Settings and keys, see chapter 17 | yes | yes | yes | yes |

## 18.3 View

| Command | Key | What it does | Pl | Sch | PCB | 3D |
|---|---|---|---|---|---|---|
| Zoom In | Ctrl++ | Larger | yes | yes | yes | yes |
| Zoom Out | Ctrl+- | Smaller | yes | yes | yes | yes |
| Zoom To Fit | Home | Shows everything | yes | yes | yes | yes |
| Zoom Actual Size | Ctrl+0 | The usual size | yes | yes | yes | yes |
| Toggle Grid | Shift+G | Shows or hides the grid | yes | yes | yes | yes |
| Toggle Drawing Sheet | - | Shows or hides the frame around the sheet | yes | yes | - | - |
| Toggle Code | F10 | Shows or hides the code editor | yes | yes | yes | yes |
| Toggle Console | F9 | Shows or hides the console | yes | yes | yes | yes |
| Playground | Ctrl+1 | Goes to the tab Playground | yes | yes | yes | yes |
| Schematic Tab | Ctrl+2 | Goes to the tab Schematic | yes | yes | yes | yes |
| PCB Tab | Ctrl+3 | Goes to the tab PCB | yes | yes | yes | yes |
| Board In 3D | Ctrl+4 | Goes to the tab 3D | yes | yes | yes | yes |
| Toggle Properties | - | Shows or hides the panel Properties | yes | yes | yes | yes |

## 18.4 Place

| Command | Key | What it does | Pl | Sch | PCB | 3D |
|---|---|---|---|---|---|---|
| Add Symbol | A | Opens the panel with the parts | yes | yes | yes | yes |
| Draw Wire | W | Draws a wire. On the PCB it draws a track | yes | yes | yes | - |
| Move Selection | M | Moves the selection with the mouse. Wires stay | yes | yes | - | - |
| Drag Selection | G | Moves the selection with the mouse. Wires come along | yes | yes | - | - |
| New Part | - | Opens the part maker with an empty part | yes | yes | yes | yes |
| Edit Part | - | Opens the selected part in the part maker | yes | yes | yes | yes |
| Library Manager | - | All parts and footprints, see 7.1 | yes | yes | yes | yes |
| Draw Bus | B | Draws a bus | yes | yes | - | - |
| Add Sheet | - | Adds a sheet to the drawing | yes | yes | - | - |
| Place Junction | J | Joins wires that cross | yes | yes | - | - |
| Place Bus Entry | Z | The short slanted line between a wire and a bus | yes | yes | - | - |
| Place No Connect | Q | Marks a pin that stays free | yes | yes | - | - |
| Place Label | L | Name of a net on this sheet | yes | yes | - | - |
| Place Global Label | Shift+L | Name of a net on all sheets | yes | yes | - | - |
| Place Sheet Label | H | Joins with a pin of the sheet symbol | - | yes | - | - |
| Place Class Label | - | Gives the net a net class | - | yes | - | - |
| Draw Sheet | S | A sheet inside this sheet | - | yes | - | - |
| Place Sheet Pin | - | A pin on a sheet symbol | - | yes | - | - |
| Update Sheet Pins | - | Makes the pins of a sheet symbol from the sheet labels inside | - | yes | - | - |
| New Footprint | - | Opens the footprint editor | yes | yes | yes | yes |

## 18.5 Draw

| Command | Key | What it does | Pl | Sch | PCB | 3D |
|---|---|---|---|---|---|---|
| Add Text | T | A line of text | yes | yes | - | - |
| Add Text Box | - | Text in a box | yes | yes | - | - |
| Add Table | - | A table | yes | yes | - | - |
| Add Lines | I | Lines from point to point | yes | yes | - | - |
| Add Rectangle | - | A rectangle | yes | yes | - | - |
| Add Polygon | - | A closed shape | yes | yes | - | - |
| Add Circle | - | A circle | yes | yes | - | - |
| Add Ellipse | - | An ellipse | yes | yes | - | - |
| Add Arc | - | A part of a circle | yes | yes | - | - |
| Add Curve | - | A curve with two points that pull it | yes | yes | - | - |
| Add Rule Area | - | An area that gives its wires a net class | - | yes | - | - |
| Add Picture | - | A picture from a file | yes | yes | - | - |

## 18.6 Simulate

| Command | Key | What it does | Pl | Sch | PCB | 3D |
|---|---|---|---|---|---|---|
| Run Or Pause | Space | Lets the circuit run, or stops it | yes | yes | yes | yes |
| Step Forward | F6 | Lets the time beside the button **Step** pass | yes | yes | yes | yes |
| Reset Run | F5 | Starts everything from the beginning | yes | yes | yes | yes |
| Run Faster | F8 | The next higher speed | yes | yes | yes | yes |
| Run Slower | Shift+F8 | The next lower speed | yes | yes | yes | yes |
| Build And Run | F7 | Compiles the program in the code editor and starts it | yes | yes | yes | yes |
| Load Firmware | Ctrl+L | Loads a finished program into the chosen chip | yes | yes | yes | yes |
| Remove Firmware | - | Empties the chosen chip | yes | yes | yes | yes |
| Build And Debug | Ctrl+F7 | Compiles the program and stops at the first breakpoint, see 8.8 | yes | yes | yes | yes |
| Toggle Breakpoint | Ctrl+F9 | Sets or removes a breakpoint at the line of the cursor | yes | yes | yes | yes |
| Debug Continue | F4 | Goes on to the next breakpoint | yes | yes | yes | yes |
| Step Over | F12 | Next line, functions run through | yes | yes | yes | yes |
| Step Into | F11 | Next line, also inside functions | yes | yes | yes | yes |
| Step Out | Shift+F11 | To the end of this function | yes | yes | yes | yes |
| Oscilloscope | - | Shows voltages of the running circuit, see 9.4 | yes | yes | yes | yes |
| Logic Analyser | - | Records up to 16 wires and reads I2C, SPI, serial and CAN, see 9.8 | yes | yes | yes | yes |
| Phone | - | The phone that Bluetooth modules talk to, see 9.10 | yes | yes | yes | yes |
| Spice Simulation | - | Opens the window for ngspice, see chapter 10 | yes | yes | yes | yes |
| Simulation Model | - | The SPICE model of the selected symbol, see 10.5 | yes | yes | yes | yes |
| Edit Behavior | - | SPICE text and program of the selected part, see 10.4 | yes | yes | yes | yes |
| Voltage Probe | - | Shows a voltage on the sheet | yes | yes | - | - |
| Voltage Difference Probe | - | Shows the voltage between two points | yes | yes | - | - |
| Current Probe | - | Shows the current into a pin | yes | yes | - | - |
| Power Probe | - | Shows the power of a part | yes | yes | - | - |
| Remove Probes | - | Takes all probes off the sheet | yes | yes | - | - |

## 18.7 Inspect

| Command | Key | What it does | Pl | Sch | PCB | 3D |
|---|---|---|---|---|---|---|
| Electrical Check | - | Looks for mistakes in the drawing, see 13.1 | yes | yes | yes | yes |
| Parts List | - | Parts with number, value and footprint | yes | yes | yes | yes |
| Highlight Net | the key left of 1 | Lights up a net. On the PCB the key does it, or the button in the strip | yes | yes | - | - |
| Board Setup | - | Least sizes and your own rules, see 11.2 | yes | yes | yes | yes |

## 18.8 Tools

| Command | Key | What it does | Pl | Sch | PCB | 3D |
|---|---|---|---|---|---|---|
| Calculator | - | See 16.1 | yes | yes | yes | yes |
| Gerber Viewer | - | See 16.2 | yes | yes | yes | yes |
| Drawing Sheet Editor | - | See 16.3 | yes | yes | yes | yes |
| Picture Converter | - | See 16.4 | yes | yes | yes | yes |

## 18.9 Plugins

| Command | Key | What it does | Pl | Sch | PCB | 3D |
|---|---|---|---|---|---|---|
| Manage Plugins | - | Shows the plugins, and lets you allow them, see 16.5. Below it are the commands of those that run | yes | yes | yes | yes |

## 18.10 Help

| Command | Key | What it does | Pl | Sch | PCB | 3D |
|---|---|---|---|---|---|---|
| User Guide | F1 | This manual | yes | yes | yes | yes |
| Making Parts | - | The manual for the part maker | yes | yes | yes | yes |
| Behavior Language | - | The manual for programs of parts, in Lua | yes | yes | yes | yes |
| RP2040 Reference | - | How the emulator of the RP2040 works, block by block | yes | yes | yes | yes |
| Ngspice Manual | - | Opens the page of ngspice in the browser | yes | yes | yes | yes |
| Keyboard Shortcuts | - | Opens the page with all keys | yes | yes | yes | yes |
| Feedback | - | Reports a bug or an idea, see 20.5 | yes | yes | yes | yes |
| About EECaS | - | Version, author, licence and what EECaS is made with | yes | yes | yes | yes |

## 18.11 Keys of the board

These work on the PCB tab and come before the keys of the menus there.

| Command | Key |
|---|---|
| Put the selected parts on the other side | F |
| Place a via | V |
| Fill all areas | B |
| Light up the net under the mouse | the key left of 1 |
| Front copper | PageUp |
| Back copper | PageDown |
| Next layer | + |
| Previous layer | - |
