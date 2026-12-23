# 10. Exact curves (SPICE simulation)

**Simulate > Spice Simulation** hands the drawing that is shown to ngspice and shows the curves. ngspice must be installed, see 2.4.

## 10.1 What the circuit needs

1. A ground: a net with the name GND or 0.
2. At least one source: a voltage or current source. In the Playground, power symbols and the supply pins of boards are sources too.
3. A SPICE model for each part that matters. R, C, L, V and I have theirs already.

## 10.2 Run a simulation

1. Open the window and choose what to calculate.
2. Fill in the fields.
3. Press **Run**.
4. Click signals in the list, or press **Click wires and parts to add them** and click on the sheet.

| Kind | What it calculates | Fields | SPICE command |
|---|---|---|---|
| Over time | Voltages and currents as time goes on | Until, Step, Show from | `.tran` |
| Over frequency | Size and phase for small signals | From, To, Points per decade | `.ac` |
| Sweep of a source | Values while a source changes | Source, From, To, Step | `.dc` |
| Working point | The state at rest | - | `.op` |
| Noise | Noise at an output | Output, Input source, From, To, Points per decade | `.noise` |
| Distortion | How much of the second and third harmonic an output gets, in percent of the wanted signal | Source, its level, From, To, Points per decade | `.disto` |
| Own command | What you type | Command | Any |

Numbers can have a unit letter:

| Letter | f | p | n | u | m | k | Meg | G |
|---|---|---|---|---|---|---|---|---|
| Times | 10^-15 | 10^-12 | 10^-9 | 10^-6 | 10^-3 | 10^3 | 10^6 | 10^9 |

CAUTION: In SPICE, `M` and `m` both mean a thousandth. A million is `Meg`. In the value of a part on the sheet, EECaS reads `M` as a million.

## 10.3 Working with the curves

| Element | What it does |
|---|---|
| Rulers | Two lines to drag. The table shows the values there and the difference |
| Table of values | Lowest, highest, mean, RMS and frequency of each curve. Over time it also has the distortion (THD) |
| Phase | Shows the phase as well, for a calculation over frequency |
| Spectrum | Shows which frequencies are in a curve over time |
| Add a formula | A curve made of others, such as `V(/a)-V(/b)` |
| Add plot | Another plot with its own command and signals. A click on a plot chooses it |
| Once for each value of a part | One curve for each value, such as `R1` and `1k 2k 5k` |
| Tune | A slider for the value of the named part, from a tenth to ten times. It changes the simulation only, not the drawing |
| Show all | Fits the curves into the picture |
| Export | A table (`.csv`), a picture (`.png`), or the netlist (`.cir`) |
| Save settings | Keeps command and signals in `name.wbk` beside the project. KiCad reads this file too |

## 10.4 Edit the SPICE text of a part

1. Select the part, and choose **Simulate > Edit Behavior**.
2. Change the text on the page **SPICE**. It is a normal `.subckt` of ngspice. **Pins** writes a pin name, **Snippets** writes a line.
3. Press **Check**. EECaS runs the part alone and shows what ngspice says.
4. Press **Save**.

**Make a model** replaces the text with one that follows from the kind of part, its pins and its description. **Ctrl+Z** brings the old one back.

The page **Digital** has the program of the same part for the digital simulation.

| Part | Where the change is kept |
|---|---|
| Your own part, or one of EECaS | In the part. It counts everywhere |
| Symbol in a KiCad schematic | In the fields of this symbol, and in the folder `models` beside the project |

## 10.5 Take the model of a maker

1. Download the model file of the part from its maker.
2. Select the part and choose **Simulate > Simulation Model**.
3. Press **Browse** and choose the file.
4. Choose the model in the list, and check which pin of the symbol goes to which pin of the model.

| Ending | Kind |
|---|---|
| `.lib`, `.mod`, `.sub`, `.cir`, `.spi`, `.spice`, `.ckt`, `.inc`, `.txt` | SPICE models |
| `.ibs` | IBIS model of a pin: choose the component and the pin. Models in series between two pins are not used |

**Leave this part out of the simulation** is for connectors, holes and other parts without a function.

## 10.6 Circuits with digital parts

For a circuit with parts that ngspice calculates digitally, only the currents of sources and coils are there. The window says so.

A chip that runs a program is not calculated by SPICE. Its supply pins are sources.

## 10.7 Distortion

There are two ways to it:

| Way | Good for | How |
|---|---|---|
| Kind **Distortion** | Small signals, and one curve over all frequencies | Type the source and its level. The level is the peak of the input signal. The curves show the 2nd harmonic, the 3rd harmonic, and both together |
| Kind **Over time** | Large signals, clipping | Use a sine source and let it run for several periods. The column THD of the table has the result |

NOTE: ngspice calculates the kind **Distortion** only for diodes, bipolar transistors, JFETs and older MOSFET models. Models made of formulas, such as most amplifiers, add nothing to it. Use the second way for them.

## 10.8 Circuits with commands

A block that begins with `.control` holds commands for ngspice. Such commands can start programs and write files on the computer. EECaS therefore does not start a circuit that has one, in its own text or in a file that it includes. The message says what was found.

1. Read the commands. Go on only if you know what each of them does.
2. Open **Edit > Preferences** and switch on **Commands in SPICE circuits**.
3. Run the circuit, and switch it off again.

CAUTION: While it is switched on, every circuit may do this, also one from a project of somebody else.
