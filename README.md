# XoverLab

**Unofficial, open-source tuning tool for Klipsch The Fives powered speakers.**
Change the crossover, sub-out, EQ and Dynamic Bass by patching the official firmware update
files, then install them with the speaker's normal USB update.

## ⬇️ Download

| | |
|---|---|
| **Mac app** (recommended) | **[Download XoverLab for macOS](https://github.com/coffeec0der/XoverLab/releases/download/latest/XoverLab-macOS.zip)** (macOS 14 or later, Apple silicon and Intel) |
| **Command-line tool** | **[Download xoverlab.py](https://raw.githubusercontent.com/coffeec0der/XoverLab/main/cli/xoverlab.py)** (right-click → *Save Link As…*; needs Python 3) |

All versions are on the [Releases page](https://github.com/coffeec0der/XoverLab/releases).

**Opening the app the first time:** unzip it and move **XoverLab** to Applications. The app
isn't notarized by Apple, so macOS blocks it the first time: open **System Settings → Privacy
& Security**, scroll down and click **Open Anyway**. Tested on an Apple silicon Mac (M1);
not tested on Intel Macs.

You also need the official firmware from
[Klipsch's support page](https://support.klipsch.com/hc/en-us/articles/360046482812-The-Fives-USB-Firmware-Update-Step-1).
Then follow [How to use it](#how-to-use-it) below.

> [!IMPORTANT]
> **XoverLab is in beta.** It works, but it's early and still being updated, so expect rough edges.
>
> **This project is completely vibe-coded.** It was written almost entirely with an AI assistant.
> I'm not an audio or firmware engineer and honestly don't really know what I'm doing.
> It works on my own pair of speakers, but that's all I can promise. Treat it as an experiment.

> [!WARNING]
> **Use at your own risk.** Flashing modified firmware can make the speaker unusable, damage
> the drivers and void your warranty. Read the [disclaimer](DISCLAIMER.md) first and
> **always keep the original firmware files** so you can go back to stock.

> [!CAUTION]
> **Don't change the woofer/tweeter crossover frequency.** The speaker's drivers and acoustic
> design are made for Klipsch's crossover. Moving it isn't what the speaker is designed for:
> lowering it can overload and damage the tweeter, and raising it pushes the woofer into a range
> it doesn't play well. In the app it's locked behind **Expert mode** for experiments only; leave it at stock.

*XoverLab is not affiliated with, endorsed by or supported by Klipsch Group, Inc. "Klipsch" and
"The Fives" are trademarks of their owner and are used only to describe compatibility.
This repository contains no manufacturer firmware or code.*

## What it can change

- **Sub-out crossover:** the crossover between the speakers and the subwoofer output (stock 80 Hz),
  with slope and Q presets, sub level and polarity.
- **Tweeter level** (and, for experiments only, the woofer/tweeter crossover: **leave it at stock**, see the caution above).
- **Tonal EQ:** adjust or flatten Klipsch's built-in voicing filters.
- **Dynamic Bass:** how much bass boost you get at each volume, the shape and frequency of the
  boost, and the fixed boost. For example: full bass at low volume, less boost (and less
  distortion) at high volume.
- **Extra correction bands:** up to three of your own EQ bands (frequency, gain, Q), for
  example to tame a room or furniture resonance. They replace the bass/mid/treble tone controls.
- **Expert mode:** looser limits for experiments. Every filter is still checked for validity and stability.

## Screenshots

> [!NOTE]
> XoverLab is still being updated, so the app may look slightly different from these screenshots.

| | |
|---|---|
| ![Firmware page: loaded files, checksum and self-test](docs/screenshots/firmware.webp) | ![Sub-Out page: crossover frequency, slope and Q presets](docs/screenshots/sub-out.webp) |
| **Firmware:** load the official files; the app checks them | **Sub-Out:** crossover to the subwoofer, slope and Q |
| ![Export page: FAT32 guide and Prepare USB Stick](docs/screenshots/export.webp) | ![Levels & EQ page: levels and factory tonal EQ](docs/screenshots/levels-eq.webp) |
| **Export:** prepares the USB stick with the patched files | **Levels & EQ:** levels, fixed boost and Klipsch's EQ |

## Supported models

| Model | Status |
|---|---|
| Klipsch The Fives, hardware revision **02.00.01** (`DSPTFV02/03.bin` + `MCUTFV02/03.bin`) | **Tested on one pair (mine).** Crossover, sub-out, levels, EQ, Dynamic Bass and the extra correction bands (bass and mid band tested) all confirmed by ear. |
| Other hardware revisions of The Fives | **Not tested.** You can see yours in the Klipsch app. Probably the same if your speaker uses the DSPTFV/MCUTFV files, but not verified. `FIVESDSP/FIVESMCU` files are copied unchanged. |
| Other firmware versions of The Fives | **Not officially supported.** Older or newer releases should also work as long as they are the USB update files, but only the current Klipsch download has been tested. The app refuses files it doesn't recognise. |
| The Sevens, The Nines, other models | **Not supported.** The tool refuses files it doesn't recognise. |

## How to use it

1. **Get the official firmware from Klipsch.** XoverLab doesn't include any firmware; you download
   it yourself from Klipsch's official support page:
   [The Fives USB Firmware Update, Step 1](https://support.klipsch.com/hc/en-us/articles/360046482812-The-Fives-USB-Firmware-Update-Step-1)
   (or [download the file directly](https://pubklipschfirmwarefiles.s3.us-east-2.amazonaws.com/Fives/FivesUpdaterFiles/Fives_Combo_Update_Step1.zip)
   from Klipsch's server). Unzip it and keep this folder as your untouched backup.
2. **Load it.** Open XoverLab, accept the disclaimer and drag the firmware folder onto the
   **Firmware** page. The app checks the files and shows what it found.
3. **Adjust.** Use the pages in the sidebar (Sub-Out, Crossover, Levels & EQ, Dynamic Bass).
   Charts show the result. **Change one thing at a time** and start with small changes.
4. **Format a USB stick as FAT32.** XoverLab doesn't format drives. In **Disk Utility**
   (the app has a button for it), choose View → Show All Devices, select the stick itself,
   click **Erase**, choose Format **MS-DOS (FAT)** and Scheme **Master Boot Record**. This erases the stick.
5. **Prepare the USB stick.** On the **Export** page, click **Prepare USB Stick** and select the
   stick itself. The app writes the complete update package with the patched files swapped in,
   plus `XoverLab-changes.txt` listing what you changed. It warns you if the stick isn't FAT32.
6. **Update the speaker** with the stick, following Klipsch's normal USB update procedure.
7. **Power cycle.** When the update is done, unplug the speakers for about 30 seconds and plug them back in.
8. **Listen.** Not happy? Go back to step 3. You can also save your settings as a preset.

**Back to stock:** copy the original, untouched firmware files to the USB stick and run the
update again.

**Already-patched files:** you can load files XoverLab made earlier. The app recognises them,
shows their settings and always exports from the factory values, so nothing gets patched twice.

## Command-line tool

There is also a Python 3 command-line tool with the same features, in one file with no
dependencies. [Download `xoverlab.py`](https://raw.githubusercontent.com/coffeec0der/XoverLab/main/cli/xoverlab.py)
(right-click → *Save Link As…*), or in Terminal:

```bash
curl -LO https://raw.githubusercontent.com/coffeec0der/XoverLab/main/cli/xoverlab.py
```

macOS asks to install the developer tools the first time you run `python3`; that's normal.
Examples (in the repository the file is at `cli/xoverlab.py`):

```bash
python3 xoverlab.py info DSPTFV03.bin                                       # show filters, check file
python3 xoverlab.py patch DSPTFV03.bin -o out/DSPTFV03.bin --sub-xover 100  # sub-out crossover
python3 xoverlab.py patch DSPTFV03.bin -o out/DSPTFV03.bin --tweeter-level -1.5
python3 xoverlab.py dynbass MCUTFV03.bin --knee 24 --rate 1.0 -o out/MCUTFV03.bin
python3 xoverlab.py dynbass MCUTFV03.bin --band1 194:-7:6.5 --band2 271:-4:9 -o out/MCUTFV03.bin
```

Run `python3 xoverlab.py <command> -h` for all options. Copy patched files to the USB
stick **under their original file names**, together with the rest of the official package.

## Build from source

Needs macOS 14+ and Xcode 15+ (or the Swift command-line tools):

```bash
cd macos
./scripts/build-app.sh      # -> macos/build/XoverLab.app
swift test                  # run the tests
```

See [`macos/README.md`](macos/README.md) for details.

## License and legal

[MIT](LICENSE): free to use, modify and share, **without any warranty**.
Not legal advice (see [DISCLAIMER.md](DISCLAIMER.md)), but this project:
- contains no Klipsch code or firmware; it only patches files you downloaded yourself;
- doesn't bypass any encryption or signatures (the firmware has none);
- uses the Klipsch and The Fives names only to describe compatibility.
