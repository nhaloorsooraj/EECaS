# 2. Installation and start

There are two ways. A finished version from the page of the releases is installed like any program, see 2.7. The source needs the tools of 2.1 and is built as in 2.3.

## 2.1 What the computer needs

| What | Needed | Remark |
|---|---|---|
| System | Windows 10 or 11, or Linux, 64 bit | EECaS was first developed on Windows. On Linux it was tested on one computer with X11 |
| Graphics | A card with Vulkan or Direct3D 12 | What Godot 4.8 needs for its renderer "Forward+" |
| Godot 4.8 | To run EECaS from its source | The standard version, not the one for .NET. From <https://godotengine.org> |
| C and C++ compiler | To build the engines | GCC (MinGW-w64) or Clang. C++20 is needed. Visual Studio cannot build the AVR chips, because simavr needs GNU C |
| CMake 3.21 or newer | To build the engines | From <https://cmake.org> |

## 2.2 What is optional

EECaS works without these. Only the named function is missing.

| What | For | How to get it |
|---|---|---|
| Arm GNU Toolchain (`arm-none-eabi-gcc`) | C, Arduino and assembly on the RP2040 | From Arm, or with the Pico extension of VS Code. MicroPython works without it |
| avr-gcc | Programs on the Arduinos and the AVR chips | Install the Arduino IDE with its package "Arduino AVR Boards". On Ubuntu and Debian: `sudo apt install gcc-avr avr-libc` |
| ngspice 47 | SPICE simulation | See 2.4 |
| Libraries of KiCad | More than 22,000 symbols and 15,000 footprints | See 2.5 |
| 3D models of KiCad | Real shapes in the 3D view | Install KiCad, or name the folder in **Edit > Preferences** |

EECaS looks for the compilers in the usual folders of their installers, and in the PATH.

## 2.3 Build and start from the source

1. Get the source with git, or as a zip file from its page on GitHub.
2. Open a terminal in its main folder.
3. Type `cmake -S . -B build -G "MinGW Makefiles" -DCMAKE_BUILD_TYPE=Release` and press Enter.
4. Type `cmake --build build` and press Enter. The programs go to `app/bin`.
5. Type `ctest --test-dir build` and press Enter. All tests must pass.
6. Start Godot 4.8, choose **Import**, and open `app/project.godot`.
7. Press **F5** in Godot. The start panel of EECaS appears.

NOTE: On Linux leave out `-G "MinGW Makefiles"` in step 3.

NOTE: `build.bat` does steps 3 and 4 on Windows without CMake. `app/run.bat` starts EECaS without the Godot editor, if Godot is in the folder `tools/godot` of the repository, or in the PATH as `godot`. On Linux `app/run.sh` does the same.

## 2.4 Install ngspice (Windows)

1. Open <https://sourceforge.net/projects/ngspice/files/ng-spice-rework/> and choose the folder of version 47.
2. Download `ngspice-47_dll_64.7z` and `ngspice-47_64.7z`.
3. Unpack the first one into `app/bin/ngspice`. The file `app/bin/ngspice/Spice64_dll/dll-vs/ngspice.dll` must exist afterwards.
4. Copy `samplerate.dll` and `sndfile.dll` from the second one into `app/bin/ngspice/Spice64_dll/dll-vs`. The first package does not have them, and ngspice does not start without them.

On Linux, EECaS uses the library `libngspice` of the system.

## 2.5 Get the libraries of KiCad

1. Install KiCad 10 from <https://www.kicad.org>, or download its repositories `kicad-symbols` and `kicad-footprints`.
2. In EECaS choose **Place > Library Manager**.
3. Press **Import** and choose **A folder with libraries**.
4. Choose the folder that has the folders `symbols` and `footprints` in it. For an installed KiCad that is `share/kicad` in its folder.
5. Wait until the bar is full. EECaS copies the libraries and looks once at each part to find out what can simulate it.

NOTE: The libraries of KiCad have their own licence, CC-BY-SA 4.0, with an exception that lets you use them in designs under any licence.

## 2.6 Where EECaS keeps its own data

The folder of the user is `%APPDATA%\Godot\app_userdata\RP2040 Workbench` on Windows, and `~/.local/share/Godot/app_userdata/RP2040 Workbench` on Linux.

| What | Started from the source | Installed |
|---|---|---|
| Settings, last projects, pictures of projects | Folder of the user | Folder of the user |
| Your parts | `app/components` | `components` in the folder of the user |
| Imported symbol libraries | `app/libraries` | `libraries` in the folder of the user |
| Footprints that you made or imported | `app/libraries/footprints` | `libraries/footprints` in the folder of the user |
| ngspice | `app/bin/ngspice` | `ngspice` in the folder of the user, or `bin/ngspice` in the folder of the program |

The folder of the settings has the name that the program had before it was called EECaS, so that older settings are still found.

## 2.7 Install a finished version

The page <https://github.com/nhaloorsooraj/EECaS/releases> has the finished versions, as soon as there is one.

| File | For | How |
|---|---|---|
| `EECaS-...-setup.exe` | Windows | Start it and follow the steps. It installs for you alone, or for all users if you choose that |
| `EECaS-...msi` | Windows, for administrators | Installs for all users. `msiexec /i <file> /qn` does it without a window |
| `EECaS-...-windows.zip` | Windows, without installing | Unpack it and start `EECaS.exe` |
| `eecas_..._amd64.deb` | Ubuntu 24.04 or newer, Debian 13 or newer | `sudo apt install ./<file>` |
| `EECaS-...-linux.tar.gz` | Other Linux systems, 64 bit | Unpack it and start `eecas` |

The files are not signed. Windows may therefore say that it does not know the publisher. `SHA256SUMS.txt` has the checksums of all files, to find out whether a download is complete.

The compilers, ngspice on Windows and the libraries of KiCad are not in them, see 2.2.

CAUTION: The Linux versions are new. The program is tested on Linux from its source, the finished packages are not yet.
