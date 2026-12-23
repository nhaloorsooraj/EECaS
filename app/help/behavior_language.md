# Chapter 1. Basics

## 1-1. What a behavior is

A behavior tells the simulator what a part does with its pins.

```fig
 voltage on a pin  ──►  behavior  ──►  voltage on a pin
 slider            ──►            ──►  screen, shaft, lamp, text
```

It is a short program in **Lua**, a small and common language. You write *when* something happens, and *what* to do then.

## 1-2. Your first part

Three steps:

1. Add the pins `A`, `B` and `Y`.
2. Write three lines.
3. Click `A` and `B` under **Try it**. Watch `Y`.

```part A=1A,IN1 B=1B,IN2 Y=1Y,OUT
always(function()
    Y:set(A:high() and B:high())
end)
```

That is a complete AND gate. In words: always, set Y to "A is high and B is high".

## 1-3. How a program looks

```
count = 0                       -- runs once, at power on

rises(CLK, function()           -- runs each time CLK goes high
    count = count + 1
    if count == 10 then
        count = 0
    end
end)
```

- The lines between `function()` and `end` are a **rule**. They run when the event happens.
- All other lines run once, at power on.
- `--` starts a comment. The rest of the line is ignored.
- Upper and lower case differ: `Count` is not `count`.
- A mistake is shown above the program with its line number.

CAUTION: Each `if`, `for`, `while` and `function` needs its own `end`. A rule ends with `end)`.

## 1-4. From datasheet to behavior

| The datasheet shows | Write | See |
|---|---|---|
| Truth table | `Y:set(A:high() and B:low())` | 2-2 |
| "On the rising edge of CLK" | `rises(CLK, ...)` | 3-1 |
| Output disabled, high impedance | `Y:release()` | 2-4 |
| Transfer curve, mV per unit | `OUT:volts(...)` | 2-3 |
| Delay, pulse width | `after(us(5), ...)` | 3-3 |
| Register map, I2C | `i2c.receives(...)` | 5-1 |
| Command table, SPI | `spi.receives(...)` | 5-2 |
| Speed against voltage | `spin(...)` | 6-2 |

NOTE: Write only what your circuit uses. A chip with 40 registers often needs 3.

# Chapter 2. Pins

## 2-1. Read a pin

| Write | You get |
|---|---|
| `A:high()` | true when the pin is above 1.5 V |
| `A:low()` | true when it is not |
| `A:volts()` | the voltage |
| `bits({D0, D1, D2})` | several pins as one number. The first is the lowest bit |

A pin that nothing drives is low and reads 0 V. Pins can only be read inside a rule.

## 2-2. Set a pin

| Write | Effect |
|---|---|
| `Y:set(true)` or `Y:set(1)` | high: the supply voltage of the part |
| `Y:set(false)` or `Y:set(0)` | low: 0 V |
| `setbits({Q0, Q1, Q2}, 5)` | sets several pins from one number |

Use `always` for an output that follows its inputs:

```part A=1A B=1B Y=1Y
always(function()
    Y:set(A:high() or B:high())
end)
```

Use `rises` or `falls` for an output that changes only at an edge. It keeps its level until the next one:

```part D Q CLK=CP,CLOCK
rises(CLK, function()
    Q:set(D:high())
end)
```

## 2-3. Voltages

```part OUT=AO,VOUT
input("temperature", 25, -40, 125)

always(function()
    OUT:volts(0.5 + temperature * 0.01)
end)
```

`OUT:volts(1.2)` puts a voltage on a pin. The Pico reads it with its ADC on GP26, GP27 or GP28.

## 2-4. Let go of a pin

| Write | Effect |
|---|---|
| `Y:release()` | the part stops driving the pin. Others may drive it |
| `SDA:pullup()` | a weak pull to the supply. Any part that drives the pin wins |

```part A=1A OE=/OE,G Y=1Y
always(function()
    if OE:high() then
        Y:release()
    else
        Y:set(A:high())
    end
end)
```

CAUTION: Two parts that drive one wire to different levels: the low one wins. In a real circuit this is a short.

## 2-5. Measure a signal

```fig
        ┌─────┐        ┌─────┐
 ───────┘     └────────┘     └─────
        │pulse│
        │◄── period ──►│      duty = pulse / period
```

| Write | You get |
|---|---|
| `A:pulse()` | length of the last high pulse, in us |
| `A:period()` | time between the last two rising edges, in us |
| `A:duty()` | high share of the signal, 0 to 1 |
| `A:average()` | mean voltage of a PWM signal. For a steady pin, its voltage |

## 2-6. Pin names

| Name in the symbol | Write |
|---|---|
| `SDA` | `SDA` |
| `/OE` | `OE` |
| `R/W` | `RW` or `pin("R/W")` |
| `1A`, `M+` | `pin("1A")`, `pin("M+")` |
| no name, pin number 3 | `P3` |

**Insert pin** above the program writes the right form for you. A long name can get a short one: `first = pin("1A")`

# Chapter 3. Rules: when something happens

## 3-1. When a pin changes

| Write | Runs |
|---|---|
| `rises(CLK, function() ... end)` | at the edge from low to high |
| `falls(CLK, function() ... end)` | at the edge from high to low |
| `changes(CLK, function() ... end)` | at both |

```part CLK=CP,CLOCK RST=MR,RESET Q0=QA Q1=QB Q2=QC Q3=QD
count = 0

rises(CLK, function()
    count = (count + 1) % 16
end)

rises(RST, function()
    count = 0
end)

always(function()
    setbits({Q0, Q1, Q2, Q3}, count)
end)
```

Every edge counts, also edges a fraction of a microsecond apart.

One function can serve several pins. Give it a name first:

```part A B OUT
function toggle()
    OUT:set(OUT:low())
end

rises(A, toggle)
rises(B, toggle)
```

## 3-2. Again and again

`every(ms(10), function() ... end)` runs every 10 ms. Times are `us(5)`, `ms(5)` or `s(5)`.

```part OUT=Q
every(ms(250), function()
    OUT:set(OUT:low())
end)
```

For a time that changes, write a function that returns it:

```part OUT=Q
input("hertz", 2, 1, 100)

function half()
    return ms(500 / hertz)
end

every(half, function()
    OUT:set(OUT:low())
end)
```

The shortest time is 0.1 us.

## 3-3. Later, once

```fig
 TRIG ──┐
        └────────────────────────
        │◄─ 250 us ─►┌────┐
 ECHO ───────────────┘    └──────
```

```part TRIG=TRIGGER ECHO
falls(TRIG, function()
    after(us(250), function()
        ECHO:set(true)
        after(us(100), function()
            ECHO:set(false)
        end)
    end)
end)
```

The lines below `after` do not wait. Up to 256 of them can wait at the same time.

## 3-4. At power on

Lines outside of functions run once, when the circuit starts and after **Restart**. They can set pins, but not read them.

## 3-5. All the time

`always(function() ... end)` runs whenever a pin, a slider or a variable may have changed.

```part EN=ENABLE IN OUT
always(function()
    if EN:high() then
        OUT:volts(IN:volts())
    else
        OUT:set(false)
    end
end)
```

CAUTION: Do not set one pin both in `always` and in another rule. `always` wins.

## 3-6. Order

1. A pin, a bus, a timer or a slider causes an event.
2. The rules for this event run, from top to bottom.
3. Then every `always` runs.

# Chapter 4. Memory, math and decisions

## 4-1. Variables

A variable is made by setting it. All rules share it.

| Write | Meaning |
|---|---|
| `count = 0` | outside a rule: the value at power on |
| `count = count + 1` | one more |
| `on = not on` | true becomes false, and back |
| `local x = 5` | exists only up to the next `end` |

## 4-2. Tables

A row of values. You choose the number of the first one.

| Write | Meaning |
|---|---|
| `memory = {}` | an empty table |
| `for i = 0, 255 do memory[i] = 0 end` | 256 zeros, number 0 to 255 |
| `letters = {"a", "b", "c"}` | three values, number **1** to 3 |
| `memory[i] = 7` | set one |
| `x = memory[i] or 0` | read one, 0 if it was never set |

## 4-3. Sliders

`input` makes a slider in **Properties**, and in **Try it**. Its name becomes a variable.

| Write | You get |
|---|---|
| `input("level", 50, 0, 100)` | a slider from 0 to 100 that starts at 50 |
| `input("on", 0, 0, 1)` | a switch |

Write plain numbers here, no calculations.

A **Button** drawn in step 2 sets an input to its highest value while it is held. Write the input's name on the button.

## 4-4. Values

| Write | Meaning |
|---|---|
| `255`, `0xff` | the same number |
| `0.5` | a fraction |
| `true`, `false` | yes, no |
| `"rpm"` | a text |
| `nil` | no value |

CAUTION: The number 0 counts as true. Write `if x ~= 0 then`, not `if x then`.

## 4-5. Calculate

| Write | Meaning |
|---|---|
| `+` `-` `*` `/` | as usual |
| `//` | divide and round down |
| `%` | remainder |
| `^` | power |
| `&` <code>&#124;</code> `~` | and, or, exclusive or, bit by bit |
| `~x` | invert all bits |
| `<<` `>>` | shift left, right |

`&`, `<<` and the like need whole numbers. `math.floor(x)` and `round(x)` make one.

## 4-6. Compare and decide

| Write | Meaning |
|---|---|
| `==` `~=` | equal, not equal |
| `<` `<=` `>` `>=` | smaller, larger |
| `and` `or` `not` | combine |
| `test and a or b` | `a` if the test is true, otherwise `b` |

```
if level > 80 then
    light(1)
elseif level > 20 then
    light(0.3)
else
    light(0)
end
```

CAUTION: `==` compares. `=` sets.

## 4-7. Repeat

| Write | Runs with i = |
|---|---|
| `for i = 0, 7 do ... end` | 0 to 7 |
| `for i = 8, 1, -1 do ... end` | 8 down to 1 |
| `while x > 0 do ... end` | as long as this is true |

`break` leaves the loop.

CAUTION: A loop does not take time. A `while` that waits for a pin never ends: use `rises` or `falls`.

## 4-8. Your own functions

```part A B C Y
function count_high(a, b, c)
    local n = 0
    if a then n = n + 1 end
    if b then n = n + 1 end
    if c then n = n + 1 end
    return n
end

always(function()
    Y:set(count_high(A:high(), B:high(), C:high()) >= 2)
end)
```

## 4-9. Built-in functions

| Function | Result |
|---|---|
| `clamp(x, low, high)` | `x`, kept between the limits |
| `map(x, a, b, c, d)` | scales `x` from the range a..b to c..d |
| `round(x)` | the nearest whole number |
| `bit(x, n)` | bit n of x: 1 or 0 |
| `signed(x, bits)` | two's complement: `signed(0xff, 8)` is -1 |
| `bcd(x)` | 0 to 99 as clock chips store it: `bcd(42)` is 0x42 |
| `time()` | now, in us since the start |

Lua's own `math`, `string` and `table` are there too: `math.sqrt` `math.sin` `math.abs` `math.floor` `math.min` `math.max` `math.random` `math.pi` `string.format` `string.byte` `table.insert` and more. Searching in texts (`string.find` and the like) and everything that reaches files or Windows is left out.

NOTE: Any Lua 5.4 guide helps with the language. The words for pins, rules and buses are only in this handbook.

# Chapter 5. Buses

The simulator handles the bits, the addresses and the acknowledge. You handle whole bytes.

| Name | Meaning |
|---|---|
| `byte` | the byte that came in |
| `index` | its place: 0 is the first since the start |
| `return` | gives the byte to send back. Without it, 0 is sent |

## 5-1. I2C

`i2c(0x48, SDA, SCL)` gives the address and the pins.

```fig
 write:  START  address+W  byte    byte    STOP
                   │       index 0 index 1   │
          starts ──┘       receives          └── stops

 read:   START  address+R  reply   reply   STOP
                           index 0 index 1
                           sends
```

| Rule | Runs |
|---|---|
| `i2c.starts(function() ... end)` | when the part hears its address |
| `i2c.receives(function(byte, index) ... end)` | for every byte written to the part |
| `i2c.sends(function(index) ... end)` | for every byte read from it. `return` the byte |
| `i2c.stops(function() ... end)` | at the end |

```part SDA=SDI SCL=SCK,SCLK
input("temperature", 25, -40, 125)
i2c(0x48, SDA, SCL)
register = 0

i2c.receives(function(byte, index)
    if index == 0 then register = byte end      -- the Pico picks a register
end)

i2c.sends(function(index)
    local raw = round(temperature * 256)
    if register ~= 0 then return 0 end
    if index == 0 then return raw >> 8 end
    return raw & 0xff
end)
```

For an address that follows pins, give a function:

```part SDA SCL A0 A1 A2
function address()
    return 0x20 + bits({A0, A1, A2})
end

i2c(address, SDA, SCL)
```

A datasheet that lists 0x90 and 0x91 means address 0x48. Divide by 2.

NOTE: SDA and SCL need pull-ups: resistors on the sheet, or those of the Pico.

## 5-2. SPI

`spi(0, SCK, MOSI, MISO, CS)` gives the mode and the pins.

Write `nil` for a pin the part does not have: `spi(0, SCK, SDA, nil, CS)`

| Mode | Clock at rest | Data is read on |
|---|---|---|
| 0 | low | rising edge |
| 1 | low | falling edge |
| 2 | high | falling edge |
| 3 | high | rising edge |

| Rule | Runs |
|---|---|
| `spi.starts(function() ... end)` | CS goes low. `return` the first byte to send |
| `spi.receives(function(byte, index) ... end)` | after every byte. `return` the next one to send |
| `spi.stops(function() ... end)` | CS goes high |

SPI sends and receives at the same time. So the byte you return goes out with the **next** one:

```part SCK=SCLK,CLK MOSI=SDI,DIN,DI MISO=SDO,DOUT,DO CS=/CS,SS
spi(0, SCK, MOSI, MISO, CS)
memory = {}
command = 0
address = 0

spi.receives(function(byte, index)
    if index == 0 then
        command = byte
    elseif index == 1 then
        address = byte
    elseif command == 2 then
        memory[address] = byte
    end
    if command == 3 then return memory[address] or 0 end
end)
```

## 5-3. UART

`uart(9600, RX, TX)` gives the speed and the pins.

`RX` is the pin where the **part** receives. Wire it to TX of the Pico.

| Write | Meaning |
|---|---|
| `uart.receives(function(byte) ... end)` | runs for every byte |
| `uart.send(65)` | sends one byte |
| `uart.send("OK")` | sends a text. Up to 1024 bytes can wait |

```part RX=RXD TX=TXD
uart(9600, RX, TX)

uart.receives(function(byte)
    uart.send(byte)
end)
```

The format is 8 data bits, no parity, 1 stop bit.

NOTE: A part can have one I2C, one SPI and one UART.

# Chapter 6. What you see

Screen, shaft, lamp and readout appear on the part by themselves. Move them in step 2.

## 6-1. Screen

`screen(128, 64)` makes a screen, up to 640 x 480 pixels. Point 0, 0 is the top left corner.

```fig
 0,0 ──► x
  │   ┌────────────┐
  ▼   │            │
  y   └────────────┘
```

| Write | Draws |
|---|---|
| `fill(c)` | the whole screen |
| `pixel(x, y, c)` | one point |
| `rect(x, y, width, height, c)` | a filled box |
| `text(x, y, "Hello", c)` | letters of 5 x 8 points, 6 points apart |

| Color | Write |
|---|---|
| red, green, blue, each 0 to 255 | `rgb(255, 0, 0)` |
| 16 bits, as small color screens use | `rgb565(n)` |
| black, white | `0`, `0xffffff` |

```part LEVEL=IN,AI
screen(64, 16)

every(ms(50), function()
    fill(0)
    rect(0, 4, LEVEL:volts() / 3.3 * 64, 8, rgb(0, 200, 0))
end)
```

## 6-2. Shaft

| Write | Effect |
|---|---|
| `spin(rpm)` | keeps turning. Negative turns the other way |
| `turn(degrees)` | goes to an angle and stays |
| `angle()` | where the shaft is now, in degrees |

```part P=+,M+ N=-,M-
always(function()
    spin((P:average() - N:average()) * 1000)
end)
```

## 6-3. Lamp

| Write | Effect |
|---|---|
| `light(1)` | full. `light(0)` is off, `light(0.5)` is half |
| `light(1, rgb(255, 0, 0))` | with a color of its own |

## 6-4. Readout

`show("speed", 1200, "rpm")` writes: speed 1200 rpm. Texts and numbers in any order.

# Chapter 7. When it does not work

## 7-1. The part does nothing

| Check | Because |
|---|---|
| Supply and ground are wired | a part without power is off |
| The pin roles in step 1 | Supply and Ground tell which pins those are |
| The circuit is not paused | |
| I2C has pull-ups, and the address fits | see 5-1 |
| RX is wired to TX, and TX to RX | see 5-3 |

## 7-2. Messages

| Message | Do this |
|---|---|
| is not a pin or a variable | check the spelling, or set the variable first |
| is a pin: write A:high() to read it | a pin itself is neither true nor a number |
| has no value yet | set the variable at the top of the program |
| has a meaning of its own | choose another name for the variable |
| 'end' expected | an `if`, `for` or `function` has no `end` |
| ')' expected near ... | a rule ends with `end)` |
| a pin can only be read inside a function | put the line into `always(function() ... end)` |
| describe the bus first | put `i2c(...)`, `spi(...)` or `uart(...)` above its rules |
| attempt to perform arithmetic on a nil value | a variable in the calculation has no value |
| number has no integer representation | use `round(x)` before `&` or `<<` |
| this never ends | replace `while` by `rises` or `every` |
| the pins keep changing each other | two rules or parts undo each other. Put an `after` in between |

While a part has such an error, it lets go of all its pins.

## 7-3. Limits

| | |
|---|---|
| Pins of a part | 100 |
| `input` lines | 32 |
| `every` rules | 32 |
| Other rules | 200 |
| Memory of a part | 32 MB |
| Screen | 640 x 480 |

- The part sees every clock edge of the Pico it is wired to. Between two Picos, signals pass about 500 times a second.
- A resistor has its real value in dividers and pull-ups.
- Currents, capacitors, coils and heat are not simulated. Write their effect on the voltage, if it matters.
- Only the Pico runs firmware. An Arduino board can be drawn and wired, but not programmed.

# Chapter 8. All words

| Group | Words |
|---|---|
| Rules | `rises` `falls` `changes` `always` `every` `after` |
| Times | `us` `ms` `s` `time` |
| Of a pin | `high` `low` `set` `volts` `release` `pullup` `pulse` `period` `duty` `average` |
| Pins | `pin` `bits` `setbits` |
| Set up | `input` `screen` `i2c` `spi` `uart` |
| Bus rules | `starts` `receives` `sends` `stops` `send` |
| Show | `fill` `pixel` `rect` `text` `rgb` `rgb565` `spin` `turn` `angle` `light` `show` |
| Numbers | `clamp` `map` `round` `bit` `signed` `bcd` |
| Lua | `if` `then` `elseif` `else` `end` `for` `while` `do` `repeat` `until` `break` `function` `return` `local` `and` `or` `not` `true` `false` `nil` |
| Lua's own | `math` `string` `table` `pairs` `ipairs` `tostring` `tonumber` `type` `select` `next` `error` `assert` |
