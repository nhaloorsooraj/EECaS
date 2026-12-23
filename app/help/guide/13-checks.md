# 13. The checks and their messages

Run both checks before you order a board. A click on a line shows the place. Errors come first, then warnings.

CAUTION: A check finds the kinds of mistakes in these tables and no others. An empty list does not prove that the circuit works.

## 13.1 Electrical check

**Inspect > Electrical Check** looks at the drawing without running it.

| Message | Kind | What it means | What to do |
|---|---|---|---|
| A and B are joined | Error | Two different voltages are on one net | Separate them |
| A gets no power | Error | A supply pin has a net, but nothing feeds it | Join it with a supply |
| A is not connected, U1 needs it to work | Error | No supply pin or no ground pin of the part is connected | Connect it |
| A works with 5 V, B only takes 3.3 V | Warning | An Arduino pin is joined with a pin of an RP2040 | Put a level shifter or a divider between them |
| Two outputs are joined | Warning | Both can drive the net at the same time | Remove one, or check that only one is active |
| U1 is not connected | Warning | No pin of the part has a wire | Connect or delete it |
| A is not connected | Warning | An input, or a pin of a small part, is open | Connect it, or mark it with **Q** |
| N is not connected to a part | Warning | A label or power symbol is on no pin | Connect or delete it |
| The label N is there only once | Warning | A label joins nothing, because there is no second one | Check the spelling |
| A wire on the bus B has none of its names | Warning | The wire has no label, or a wrong one | Give it one of the names of the bus |
| A wire ends without a connection | Warning | One end is in the air | Finish or delete it |

## 13.2 Rule check of the board

The button **Rule check** of the PCB tab. Some of it is checked all the time: open connections, and copper that is too close.

| Message | What it means | What to do |
|---|---|---|
| Short circuit: A and B | Copper of two nets touches | Move one of them |
| Places that are too close | Copper of two nets is nearer than the least distance | Move one of them |
| Not connected | Two pads of a net have no copper between them | Draw a track |
| Track is … mm wide, … is the least | It is thinner than the factory or your rule allows | Make it wider |
| Track is … mm wide, … is the most | A rule of yours sets a limit | Make it thinner |
| Via of … is … mm wide, … is the least | The via is too small | Take a larger one |
| … the hole is … mm, … is the least | The factory has no drill as thin as this | Take a larger hole |
| … has too little copper around its hole | The ring is too thin | Larger pad or smaller hole |
| … is less than … mm from the edge | Copper is too near to the edge | Move it inside |
| … is outside the board | Copper is outside the outline | Move it, or change the outline |
| … is on a side without copper | The board has no copper there | Other side, or more layers |
| A via needs copper on two layers | The board has one copper layer | Remove the via, or take two layers |
| … is a micro-via and goes through … layers | A laser reaches only the next layer | Take another kind of via, or one micro-via for each layer |
| The board has no outline | The factory does not know the shape | Draw the edge |
| A and B overlap | Two parts need the same room | Move one of them. This is a warning |
| … is in a keep-out area | It is not allowed there | Move it |
| R1: pin 2 has no pad in … | The footprint does not fit the symbol | Choose another footprint |
| … is not allowed here | A rule of yours with `disallow` | Move it |
| Own rules: … | A rule is not understood or not checked | Correct it in **Board Setup** |

## 13.3 What the checks do not know

- Whether a part gets too hot, or whether a track is wide enough for its current. The calculator has pages for that, see 16.1.
- Whether the distance is enough for mains voltage. See the page **Insulation for mains**.
- Whether a footprint is right for the part that you buy.
- Whether the values of the parts are right.
