# 12. Auto placer and auto router

Both work in the background. The bar in the corner shows how far they are. The **x** beside it, or **Esc**, stops them. You can look at the board in the meantime.

CAUTION: If you change the board while one of them works, its result is not used. The message says so.

## 12.1 Auto placer

It needs the outline of the board.

| Choice | Which parts it places |
|---|---|
| Place parts that are not on the board | Those outside the outline |
| Place the selected parts | Those that are selected |
| Clear tracks and place everything | All |

- Locked parts and parts with tracks stay where they are. Lock connectors and parts whose place is fixed first: select them and choose **Arrange > Lock**.
- It tries several layouts, lets the auto router try each one, and takes the one with the fewest open connections.
- A stop leaves the parts where they were.
- Parts that do not fit are put beside the board, and the message names them.

NOTE: The placer knows connections and room. It does not know heat, high frequencies, or where a hand must reach. Check the result.

## 12.2 Auto router

| Choice | What it does |
|---|---|
| Draw what is missing | Keeps the tracks that are there |
| Clear and route everything | Removes all tracks and vias first |
| Clear all tracks | Only removes them |
| Open a routed session | Reads the result of another router program, a Specctra file `.ses` |

- It uses the widths and distances of the panel, of the net classes, and for supplies the width of power tracks. Where there is no room, it goes thinner down to the least width.
- In an area with its own sizes (11.9) it uses those.
- It follows your own rules (11.2), also those for one net, one layer or one area. If a rule leaves a net no way, the net stays open and the message names the rule.
- If the board has rules of its own, the rule check runs at the end, and the message says how many places it names.
- It places vias through all layers only, also when the panel says something else.
- It works at most as long as **Edit > Preferences** says. 240 s is the usual value.
- A stop keeps what was found.
- **Ctrl+Z** takes the whole result back.

NOTE: A very dense board can keep open connections. In a test with a KiCad demo board with 1,345 connections, 27 were open after 90 s and 15 after 240 s. Give it more time or more layers, move parts apart, or draw the rest by hand.

## 12.3 Another router

1. Choose **Files for the factory > Specctra** and save the `.dsn` file.
2. Route it in the other program, such as FreeRouting, and save a session there (`.ses`).
3. Choose **Auto route > Open a routed session**.
