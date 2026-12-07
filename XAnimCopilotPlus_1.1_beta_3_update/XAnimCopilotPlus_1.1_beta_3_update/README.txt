XAnimCopilot+  -  BETA
A voice first officer for X-Plane 12, for the Level Up 737NG and the Zibo
737-800 mod: a real Boeing first officer, in 3D, who flows the FCOM
procedures with his hands, reads the checklists, answers your voice, calls
out and monitors.

This is a beta: things can still go wrong. Your feedback makes it better
(section 5).

=====================================================================
1. WHAT YOU NEED FIRST
=====================================================================
  - X-Plane 12 on Windows 10 / 11, macOS (Apple Silicon or Intel) or Linux
    (x86-64). Each system has its own zip: XAnimCopilotPlus_<version>.zip is
    Windows, ..._macOS.zip and ..._Linux.zip the others.
  - The Level Up 737NG and / or the Zibo 737-800 mod.
  - FlyWithLua NG+ (free, forums.x-plane.org: search "FlyWithLua NG+").
  - A microphone (a headset is best).
  Everything else is in the zip: the 3D copilot and the voice engine with its
  own Python. You do not need XAnimCopilot. Nothing else to install, no
  internet needed.

=====================================================================
2. INSTALL
=====================================================================
  WINDOWS
  1. Close X-Plane.
  2. Right-click the zip > "Extract All" (anywhere, the Desktop is fine).
  3. Double-click INSTALL.bat.
     It finds X-Plane 12 (and your Level Up / Zibo 737s), copies
     everything to the right place (about a minute) and backs up every file
     it replaces.
     If Windows shows "Windows protected your PC":
     "More info" > "Run anyway".
  4. At the end it says "Done". If something fails, the message says what to do
     (everything is also written to install_log.txt: send it if needed).

  macOS
  1. Close X-Plane. Double-click the _macOS zip: it extracts itself.
  2. Right-click INSTALL.command > Open > Open (macOS asks this once, the
     package is not from the App Store). Or in Terminal: type "sh ", drag
     install.sh into the window, press Enter.
  3. Same steps as on Windows: it finds X-Plane 12 (or asks: drag the X-Plane
     12 folder into the window, Enter), installs, says "Done".
  4. The first flight, macOS asks if X-Plane may use the microphone: OK.
     (Said no? System Settings > Privacy & Security > Microphone > X-Plane.)

  LINUX
  1. Close X-Plane. Extract the _Linux zip (unzip, or your file manager).
  2. In a terminal, in that folder:   sh install.sh
  3. The voice engine needs PortAudio, the sound library most systems have.
     Missing, the installer says it, with the line to type (Ubuntu / Debian:
     sudo apt install libportaudio2), then run it again.

  ZIBO 737: the 3D copilot sits in the right seat when the Zibo's .acf has a
  place for a copilot figure (jdcopilot.obj), as the Level Up has; the
  installer tells you if it has none (then: voice copilot, no 3D figure). A
  figure of another add-on already there (JARDesign Co-Pilot...) is left
  alone.

=====================================================================
3. FIRST FLIGHT
=====================================================================
  1. PUSH-TO-TALK: X-Plane Settings > Keyboard (or Joystick), search
     "push-to-talk" and bind "XAC+ : push-to-talk" to a key or a button.
     The copilot listens ONLY while you hold it. No key bound: the
     microphone is always open.
  2. The copilot bar shows at the bottom left. Its big button always shows the
     NEXT action of the flight: click it, or say it.
  3. Start with GPU or battery ON. Bar > ^ > INFO > CALIB MIC: say the 3
     phrases he asks for (20 s). Then follow the blue button (PREFLIGHT, a
     checklist, APU START, BEFORE START...).

=====================================================================
4. A FEW PHRASES (push-to-talk key held)
=====================================================================
  Procedures: "preflight flow", "before start flow", "start engines",
              "before taxi flow", "before takeoff flow", "line up",
              "descent flow", "approach flow", "shutdown flow", "secure flow"
  Checklists: "before start checklist", "checklist" (the next one), "check"
  Orders:     "flaps five", "gear up", "gear down", "autobrake two",
              "set heading two seven zero", "speed two one zero",
              "flight level three five zero", "QNH one zero one three",
              "minimums two hundred", "landing lights on", "A P U start",
              "takeoff", "go around"
  ATC:        "cleared for takeoff", "cleared to land"
  Info:       "takeoff briefing", "approach briefing", "fuel check", "status"
  Not understood: he answers "say again".
  Preflight, shutdown and secure (many switches): he asks "confirm ...?":
  say it again. From the bar: no question asked.

=====================================================================
5. IF SOMETHING GOES WRONG
=====================================================================
  Contact: Discord razflp_26227, or the XAnimCopilot+ page on
  forums.x-plane.org / x-plane.to (comments).
  Send:
  - X-Plane 12\Log.txt (the "[XAnimCopilot+]" lines);
  - X-Plane 12\XAnimCopilot_Voice\voice_log.txt (what he heard);
  - the flight report: X-Plane 12\XAnimCopilot_Voice\reports\
    (written at the end of the secure flow, or bar > INFO > REPORT).

=====================================================================
6. UPDATE
=====================================================================
  The copilot checks for updates by itself (GitHub). A new version: he tells
  you, and the bar shows UPDATE: one click installs it, in the sim, nothing
  else to do (the copilot restarts; a new 3D model needs the aircraft
  reloaded). Your settings and microphone calibration are kept.
  Offline (Windows): download the "..._update.zip", close X-Plane, extract it
  and double-click its INSTALL.bat. macOS / Linux: install the full package
  of the new version over yours (your settings stay).

=====================================================================
7. UNINSTALL
=====================================================================
  With X-Plane closed, double-click UNINSTALL.bat (macOS: UNINSTALL.command;
  Linux: sh uninstall.sh): everything is put back as
  it was before the first installation (updates included, the Level Up's own
  files included). The XAnimCopilot_Voice folder goes too, with your flight
  reports: copy them first if you want to keep them.

=====================================================================
8. CREDITS
=====================================================================
  - 3D copilot model and texture: Degorap, the author of XAnimCopilot, used
    and modified (gestures added) with permission.
  - Speech recognition: Vosk, faster-whisper (Whisper model).
  - Copilot voice: Piper, "Ryan" voice.
  - Python (python.org; macOS / Linux: python-build-standalone), FlyWithLua
    NG+.
  Free beta, provided as is, for simulation use only.

What's new in each version: WHATS_NEW.txt.
