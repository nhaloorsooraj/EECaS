class_name BehaviourExamples
## Programs to start from in the part editor. They are in Lua, see help/behavior_language.md.
##
## `pins` names the pins of the example, with other names a datasheet may use after it. When the part has such a pin,
## the program is written with the part's own name.

const LIST := [
	{ "title": "Logic gate", "pins": "A=1A,IN1,INA B=1B,IN2,INB Y=1Y,OUT,Q", "code": """-- always: the output follows its inputs.
always(function()
    Y:set(not (A:high() and B:high()))
end)
""" },
	{ "title": "Counter with reset", "pins": "CLK=CP,CLOCK,C RST=MR,RESET,CLR,R Q0=QA Q1=QB Q2=QC Q3=QD", "code": """count = 0

rises(CLK, function()
    count = (count + 1) % 10
end)

rises(RST, function()
    count = 0
end)

always(function()
    setbits({Q0, Q1, Q2, Q3}, count)
end)
""" },
	{ "title": "Shift register (74HC595)", "pins": "SER=DS,SI,DATA SRCLK=SHCP,SCK,CLK RCLK=STCP,LATCH OE=/OE,G SRCLR=/SRCLR,MR,/MR,SCLR QA=Q0 QB=Q1 QC=Q2 QD=Q3 QE=Q4 QF=Q5 QG=Q6 QH=Q7 QHS=QH',Q7S,SQH,QH*,Q7'", "code": """shift = 0
latch = 0
outputs = {QA, QB, QC, QD, QE, QF, QG, QH}

rises(SRCLK, function()
    if SRCLR:high() then
        shift = (shift << 1 | bits({SER})) & 0xff
    end
end)

falls(SRCLR, function()
    shift = 0
end)

rises(RCLK, function()
    latch = shift
end)

always(function()
    if OE:high() then
        for i = 1, 8 do outputs[i]:release() end
    else
        setbits(outputs, latch)
    end
    QHS:set(bit(shift, 7))
end)
""" },
	{ "title": "I2C sensor with registers", "pins": "SDA=SDI SCL=SCK,SCLK", "code": """-- Register 0 is the temperature, 1/256 degree per step, high byte first.
input("temperature", 25, -40, 125)

i2c(0x48, SDA, SCL)
register = 0
config = 0

i2c.receives(function(byte, index)
    if index == 0 then
        register = byte
    elseif register == 1 then
        config = byte
    end
end)

i2c.sends(function(index)
    local raw = round(temperature * 256)
    if register == 0 and index == 0 then return raw >> 8 end
    if register == 0 then return raw & 0xff end
    if register == 1 then return config end
end)

always(function()
    show(temperature, "C")
end)
""" },
	{ "title": "Analog sensor", "pins": "OUT=AO,AOUT,VOUT,SIG,S", "code": """-- 10 mV per degree and 0.5 V at 0 degrees, as a TMP36.
input("temperature", 25, -40, 125)

always(function()
    OUT:volts(0.5 + temperature * 0.01)
    show(temperature, "C")
end)
""" },
	{ "title": "SPI color screen (ST7735, ILI9341)", "pins": "SCK=SCL,CLK,SCLK SDA=SDI,MOSI,DIN,DI CS=/CS,CSX,SS DC=A0,RS,D/C,D/CX RST=RES,/RES,RESET,/RESET,RESX", "code": """screen(128, 160)
spi(0, SCK, SDA, nil, CS)

command = 0
n = 0                   -- bytes since the command
x0, x1, y0, y1 = 0, 127, 0, 159
x, y = 0, 0
first = 0
on = 0

falls(RST, function()
    fill(0)
    on = 0
end)

function pixels(byte)            -- two bytes each
    if n % 2 == 0 then
        first = byte
        return
    end
    pixel(x, y, rgb565(first << 8 | byte))
    x = x + 1
    if x > x1 then
        x = x0
        y = y + 1
        if y > y1 then y = y0 end
    end
end

spi.receives(function(byte)
    if DC:low() then
        command = byte
        n = 0
        if command == 0x29 then on = 1 end
        if command == 0x28 then on = 0 end
        if command == 0x2C then x, y = x0, y0 end
        return
    end
    if command == 0x2A then          -- column address
        if n == 1 then x0 = byte end
        if n == 3 then x1 = byte end
    elseif command == 0x2B then      -- row address
        if n == 1 then y0 = byte end
        if n == 3 then y1 = byte end
    elseif command == 0x2C then
        pixels(byte)
    end
    n = n + 1
end)

always(function()
    light(on)
end)
""" },
	{ "title": "DC motor", "pins": "P=+,M+,P1 N=-,M-,P2", "code": """-- 6000 turns a minute at 6 V. average() smooths PWM.
always(function()
    local speed = (P:average() - N:average()) * 1000
    spin(speed)
    show(round(speed), "rpm")
end)
""" },
	{ "title": "Motor driver (H bridge)", "pins": "IN1=AIN1,A1,1A,INA IN2=AIN2,A2,2A,INB EN=PWMA,ENA,1-2EN,SLP,NSLEEP VM=VS,VCC2,VMOT OUT1=AO1,1Y,OUTA,O1 OUT2=AO2,2Y,OUTB,O2", "code": """always(function()
    if EN:low() then
        OUT1:release()
        OUT2:release()
        return
    end
    OUT1:volts(IN1:high() and VM:volts() or 0)
    OUT2:volts(IN2:high() and VM:volts() or 0)
end)
""" },
	{ "title": "Servo", "pins": "PWM=SIG,S,SIGNAL,PULSE,CONTROL", "code": """-- Pulses of 0.5 to 2.5 ms are 0 to 180 degrees.
at = 90

falls(PWM, function()
    at = clamp(map(PWM:pulse(), 500, 2500, 0, 180), 0, 180)
end)

always(function()
    turn(at)
    show(round(at), "deg")
end)
""" },
	{ "title": "Stepper motor, 4 wires", "pins": "A=A+,1A,IN1 B=B+,2A,IN2 C=A-,1B,IN3 D=B-,2B,IN4", "code": """-- Follows the coil that is on, 200 steps a turn.
last = 0
steps = 0

function step()
    local now = 3
    if A:high() then now = 0
    elseif B:high() then now = 1
    elseif C:high() then now = 2 end
    if (now - last) % 4 == 1 then steps = steps + 1 end
    if (now - last) % 4 == 3 then steps = steps - 1 end
    last = now
end

rises(A, step)
rises(B, step)
rises(C, step)
rises(D, step)

always(function()
    turn(steps * 1.8)
    show(steps, "steps")
end)
""" },
	{ "title": "Ultrasonic distance sensor", "pins": "TRIG=TRIGGER,T ECHO=E", "code": """input("distance", 20, 2, 400)

falls(TRIG, function()
    if TRIG:pulse() < 10 then return end
    after(us(250), function()
        ECHO:set(true)
        after(us(distance * 58.3), function()
            ECHO:set(false)
        end)
    end)
end)

always(function()
    show(distance, "cm")
end)
""" },
	{ "title": "UART module", "pins": "RX=RXD,DI TX=TXD,DO", "code": """-- Answers every letter with the next one.
uart(9600, RX, TX)
uart.send("OK")

uart.receives(function(byte)
    uart.send(byte + 1)
    show("got", byte)
end)
""" },
	{ "title": "RGB LED", "pins": "R=RED,P1 G=GREEN,P3 B=BLUE,P4", "code": """-- duty() is the share of the time a pin is high.
always(function()
    local r, g, b = R:duty(), G:duty(), B:duty()
    light(math.max(r, g, b), rgb(255 * r, 255 * g, 255 * b))
end)
""" },
	{ "title": "Relay", "pins": "IN=COIL,S,SIG COM=C NO=A NC=B", "code": """on = false

changes(IN, function()
    after(ms(5), function()
        on = IN:high()
    end)
end)

always(function()
    NO:release()
    NC:release()
    if on then NO:volts(COM:volts()) else NC:volts(COM:volts()) end
    light(on)
end)
""" },
	{ "title": "Button module", "pins": "OUT=S,SIG,DO", "code": """-- Draw a Button in step 2 and write "pressed" on it.
input("pressed", 0, 0, 1)

always(function()
    OUT:set(pressed == 0)
end)
""" },
]

## The way a program writes a pin: /OE is OE, and names that are no plain words go in pin("1A").
static func written(pin: String, names: PackedStringArray) -> String:
	var word := RegEx.create_from_string("\\W")
	var plain := word.sub(pin, "", true)
	var same := Array(names).filter(func(n): return word.sub(n, "", true) == plain)
	return plain if plain.is_valid_ascii_identifier() and same.size() == 1 else "pin(\"%s\")" % pin

## The example's program with the names that this part uses.
static func program_for(example: Dictionary, names: PackedStringArray) -> String:
	var upper := Array(names).map(func(n): return n.to_upper())
	var own := {}
	for entry in example.pins.split(" "):
		var pin: String = entry.get_slice("=", 0)
		for other in [pin] + Array(entry.trim_prefix(pin).trim_prefix("=").split(",", false)):
			if other in upper and not own.has(pin): own[pin] = written(names[upper.find(other)], names)
	var out := ""
	var at := 0
	for m in RegEx.create_from_string("\\b\\w+\\b").search_all(example.code):
		out += example.code.substr(at, m.get_start() - at) + own.get(m.get_string(), m.get_string())
		at = m.get_end()
	return out + example.code.substr(at)

## Pins for a part that has none yet.
static func pins_of(example: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for entry in example.pins.split(" "):
		var pin_name: String = entry.get_slice("=", 0)
		out.append({ "number": str(out.size() + 1), "name": pin_name, "side": 0, "role": "Supply" if pin_name == "VM" else "Signal" })
	return out
