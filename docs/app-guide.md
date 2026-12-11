# App guide

Details of the MacModemControl app. For install and first run, see the [README](../README.md).

`make app` builds `build/MacModemControl.app` (SwiftUI, needs only the Swift toolchain); `make app-install` also copies it to /Applications.
The sidebar has four sections: **Services** (Pat), **Modems** (Direwolf, VardeFM, Mercury, Data2G), **Rig Control** (rigctld) and **Audio** (the shared sound card). The app installs each
program when missing (Install button) and starts and stops it. Audio holds the sound-card pickers (input and output, chosen from the cards CoreAudio lists)
shared by both modems; each modem's own panel has its settings, taken from the linux-gateway: Direwolf baud (1200/9600), PTT and ports;
VardeFM mode, command port, PTT, tx gain, tx delay and tx tail; Mercury port, PTT and tx gain; Data2G ports, PTT and output volume.
Mercury and Data2G are HF modems that only talk to their own kind; Pat reaches them through its VARA HF transport.
Pat's config follows the running modem: starting a modem points Pat's transport address at it and sets Pat's `listen` list to that modem's transport (other entries such as telnet are kept). Pat reads its config only at start, so if Pat is already running the app shows a **Restart Pat** button.
Mercury has no macOS command-line release, so Install builds the pinned commit from source (Xcode Command Line Tools; Homebrew hamlib if the tree does not vendor it).
Data2G installs the pinned 1.0.0-beta1 macOS build (pinned checksum) under Application Support.
**Rig Control** runs Hamlib's `rigctld` (Install uses Homebrew `hamlib`) on localhost for the radio's CAT cable: pick the model from Hamlib's list and the serial port.
Set Mercury or Data2G's PTT to "CAT via rigctld" and starting the modem starts rigctld first; both reach it as Hamlib NET rigctl (model 2).
Pat also gets the rig (frequency control) while such a modem runs; the modem keeps PTT. Before such a modem starts, the app checks that rigctld can really read the radio (a listening port is not enough) and restarts a silent rigctld once.
**Digirig Lite:** it keys the radio two ways, from its CM108 GPIO pin (PTT CM108) and, with PTT None, from the audio alone (radio VOX off, about 0.7 level). Both work on the Mac; CM108 is the better choice because it does not depend on the audio level or the interface's hang time. Restart a modem after unplugging and replugging the card. The VardeFM panel has an "Apply the iPhone-tested values" button (narrow, 0.4 s leader, 0.1 s tail, 0.75 gain, Direwolf TXDELAY 40 / TXTAIL 30; tuned on an Icom ID-51A handheld, so the long leader may not be needed on other radios). It leaves PTT as you set it.

**Levels and test tones** (Audio section) tunes send and receive levels, following the linux-gateway dashboard: the macOS input/output volume of the chosen cards,
Direwolf's receive level (its `-a` statistics line and each decoded packet; aim for about 50 on a 0-200 scale), the radio's ALC (0-120, read through rigctld; shows the peak) and test transmissions.
Tests key the radio, so they are off at every launch until you tick "Allow transmitting tests" and each one asks for confirmation (use a dummy load); *Stop now* always works.
Direwolf and VardeFM have calibration tones (stop all modems first: the tone needs the sound card). Mercury and Data2G have no tone command, so, like the gateway, the transmit test makes the running modem send its
real connect frames to NOCALL over its command port; the ALC follows it. VardeFM offers both.
ARDOP is not supported: ardopcf has no macOS audio backend. Only one modem can run at a time: starting a second shows a warning
asking you to stop the running one first.
With the launch check switched on (off by default; Pat > Settings > Updates, or "Check now") the app asks GitHub whether newer releases of the installed tools exist and flags them in the service's header. An "Update to X" button installs that release. Updates are not pinned (they trust upstream's current release, see `SECURITY.md`); a fresh Install still gets what `versions.env` pins.

Settings live in `~/Library/Application Support/MacModemControl/`; the app regenerates `direwolf.conf` there and merges its fields into `~/.config/pat/config.json` without touching your password.
Tests (`make test`) need Xcode's XCTest.
The app icon is drawn by `scripts/make-icon.swift`; `make icon` regenerates `Resources/AppIcon.icns` (a dial, a modem burst and a transmit LED).
