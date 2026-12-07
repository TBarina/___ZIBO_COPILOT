"""
XAnimCopilot+ voice engine (Vosk, offline).

Started by the FlyWithLua module XAnimCopilot_Plus.lua. Listens to the default
microphone, recognises only the copilot vocabulary (grammar mode), converts
what it hears to the module's phrase format (e.g. "SET HEADING 2 7 0",
"FLAPS 20 5", "A.P.U. START") and writes it to recognized.txt.

Files in this folder (exchanged with the Lua module):
  ptt.txt         written by Lua: "open" (always listening), "1" (key held), "0"
  heartbeat.txt   written by Lua every second; the engine quits if it gets old
  recognized.txt  written here: "<sequence>|<phrase>"
  status.txt      written here: "ready", "listening", "error: ..."
"""
import array
import json
import math
import os
import queue
import subprocess
import sys
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
P_PTT = os.path.join(HERE, "ptt.txt")
P_BEAT = os.path.join(HERE, "heartbeat.txt")
P_OUT = os.path.join(HERE, "recognized.txt")
P_STATUS = os.path.join(HERE, "status.txt")
P_LOCK = os.path.join(HERE, "engine_alive.txt")
P_SAY = os.path.join(HERE, "say.txt")              # written by Lua: lines "<sequence>|<text to speak>"
P_SAY_RAW = P_SAY
P_SPEAK = os.path.join(HERE, "speaking.txt")       # written here: "1" while the copilot speaks
P_CALIB = os.path.join(HERE, "calib.txt")          # Lua: "start" -> here: "running", then "done ..."
P_MIC = os.path.join(HERE, "mic.json")             # the calibration: how loud THIS captain speaks on THIS mic
P_PTT_HW = os.path.join(HERE, "ptt_hw.txt")        # written here: "1" while the push-to-talk KEY is held
P_VOCAB = os.path.join(HERE, "vocab_extra.txt")    # written by the active aircraft's module: its own extra words
P_VOCAB_LOADED = os.path.join(HERE, "vocab_loaded.txt")   # written here: the extra words this engine loaded
P_KEYS = os.path.join(os.path.dirname(HERE), "Output", "preferences", "X-Plane Keys.prf")
P_JOY = os.path.join(os.path.dirname(HERE), "Output", "preferences", "X-Plane Joystick Settings.prf")
PTT_COMMAND = "XAnimCopilotPlus/push_to_talk"

# ---- the push-to-talk key, read straight from the keyboard ----
# Seen in flight: the key bound in X-Plane (N) reached the copilot's command once in a whole flight
# (X-Plane gives key presses to a window holding the keyboard first). The engine reads the very key
# X-Plane binds to the command (X-Plane Keys.prf) from Windows, while X-Plane is the active window.
VK_NAMED = {"SPACE": 0x20, "TAB": 0x09, "ENTER": 0x0D, "RETURN": 0x0D, "ESCAPE": 0x1B, "BACKSPACE": 0x08,
            "INSERT": 0x2D, "DELETE": 0x2E, "HOME": 0x24, "END": 0x23, "PAGEUP": 0x21, "PAGEDOWN": 0x22,
            "UP": 0x26, "DOWN": 0x28, "LEFT": 0x25, "RIGHT": 0x27, "CAPSLOCK": 0x14, "PAUSE": 0x13}
VK_MODS = {"SHIFT": 0x10, "CTRL": 0x11, "ALT": 0x12}


def key_vk(name):
    """X-Plane's key name -> Windows virtual-key code (None if unknown)"""
    n = name.strip()
    u = n.upper().replace("_", "").replace(" ", "")
    if len(n) == 1 and (n.isalpha() or n.isdigit()):
        return ord(n.upper())
    if u in VK_NAMED:
        return VK_NAMED[u]
    if u.startswith("F") and u[1:].isdigit() and 1 <= int(u[1:]) <= 24:
        return 0x70 + int(u[1:]) - 1
    for p in ("NUMPAD", "KEYPAD", "KP"):
        if u.startswith(p) and u[len(p):].isdigit():
            return 0x60 + int(u[len(p):])
    if len(n) == 1 and os.name == "nt":                    # punctuation: as the keyboard layout puts it
        try:
            import ctypes
            r = ctypes.windll.user32.VkKeyScanW(ord(n))
            if r != -1:
                return r & 0xFF
        except Exception:  # noqa: BLE001
            pass
    return None


def parse_ptt_binding(lines, command=PTT_COMMAND):
    """X-Plane Keys.prf lines "<key> <modifiers> <command> <description>" -> (vk, (mod vks), "N")"""
    for ln in lines:
        parts = ln.strip().split()
        if len(parts) >= 3 and parts[2] == command:
            vk = key_vk(parts[0])
            if vk is None:
                return None
            mods = () if parts[1] == "<NONE>" else tuple(VK_MODS[m] for m in parts[1].split("+") if m in VK_MODS)
            return vk, mods, (parts[1] + "+" if parts[1] != "<NONE>" else "") + parts[0]
    return None


def joystick_bound(lines, command=PTT_COMMAND):
    """a joystick button bound to the command in X-Plane Joystick Settings.prf ("_joy_BUTN_use7 <command>")"""
    import re
    return any(re.match(r"_joy_BUTN_use\d+\s", ln) and ln.split()[1:2] == [command] for ln in lines)


class HardwarePTT:
    """The push-to-talk key held on the keyboard (Windows), only while X-Plane is the active window.
    Also knows if X-Plane has ANY push-to-talk key or joystick button (else 'PTT only' cannot work)."""

    def __init__(self, prf=P_KEYS, joy=P_JOY):
        self.prf, self.binding, self.next_read, self.fg_t, self.fg = prf, None, 0.0, 0.0, False
        self.joy_prf, self.joy = joy, False
        self.app_prefix = "x-plane"                          # the active window's program (x-plane.exe)
        self.ok = os.name == "nt"
        if self.ok:
            try:
                import ctypes
                self.user32, self.kernel32 = ctypes.windll.user32, ctypes.windll.kernel32
            except Exception:  # noqa: BLE001
                self.ok = False

    def read_binding(self):
        try:
            with open(self.joy_prf, encoding="utf-8", errors="ignore") as f:
                self.joy = joystick_bound(f.read().splitlines())
        except OSError:
            self.joy = False
        try:
            with open(self.prf, encoding="utf-8", errors="ignore") as f:
                return parse_ptt_binding(f.read().splitlines())
        except OSError:
            return None

    def any_binding(self, now):
        """a key or a joystick button can hold the push-to-talk"""
        if now >= self.next_read:
            self.next_read, self.binding = now + 20.0, self.read_binding()
        return bool(self.binding) or self.joy

    def xplane_active(self, now):
        if now - self.fg_t < 0.5:
            return self.fg
        self.fg_t, self.fg = now, False
        try:
            import ctypes
            from ctypes import wintypes
            hwnd = self.user32.GetForegroundWindow()
            pid = wintypes.DWORD()
            self.user32.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
            h = self.kernel32.OpenProcess(0x1000, False, pid.value)      # PROCESS_QUERY_LIMITED_INFORMATION
            if h:
                buf, n = ctypes.create_unicode_buffer(520), wintypes.DWORD(520)
                if self.kernel32.QueryFullProcessImageNameW(h, 0, buf, ctypes.byref(n)):
                    self.fg = os.path.basename(buf.value).lower().startswith(self.app_prefix)
                self.kernel32.CloseHandle(h)
        except Exception:  # noqa: BLE001
            self.fg = False
        return self.fg

    def down(self, now):
        if not self.ok:
            return False
        if now >= self.next_read:                            # (the captain may bind another key)
            self.next_read, self.binding = now + 20.0, self.read_binding()
        if not self.binding:
            return False
        vk, mods, _ = self.binding
        held = lambda k: bool(self.user32.GetAsyncKeyState(k) & 0x8000)
        if not held(vk):
            return False
        # exactly the modifiers of the binding (N alone is not SHIFT+N, X-Plane's night vision)
        if any(held(m) != (m in mods) for m in VK_MODS.values()):
            return False
        return self.xplane_active(now)
VOICE = "Microsoft Zira Desktop"                   # fallback: Windows built-in English voice
WINDOWS = os.name == "nt"
NO_WINDOW = 0x08000000 if WINDOWS else 0           # CREATE_NO_WINDOW (Windows only: 0 elsewhere)
# Piper: the program (Windows: piper\piper.exe; an Intel Mac: piper/piper), else its Python module
# (the macOS Apple Silicon / Linux packages: piper-tts in the shipped Python)
PIPER_EXE = os.path.join(HERE, "piper", "piper.exe" if WINDOWS else "piper")
# the neural male voice (Piper, offline): the first one installed. The free package ships "Ryan" (CC BY-NC-SA,
# non-commercial); the A320 product ships "John" (public domain, LibriVox). XACP_PIPER_VOICE: a bench's choice.
PIPER_VOICES = ("en_US-ryan-high.onnx", "en_US-john-medium.onnx")
PIPER_VOICE = next((p for p in [os.environ.get("XACP_PIPER_VOICE")] + [os.path.join(HERE, "voices", n) for n in PIPER_VOICES]
                    if p and os.path.exists(p)), os.path.join(HERE, "voices", PIPER_VOICES[0]))
PIPER_RATE = 22050

WORDS = """set heading speed altitude course radio comm transponder standby flaps flap up down gear landing
taxi strobe logo wing wheel runway turnoff turn off on lights light beacon seat belts seatbelts probe heat windows
window engine engines anti ice yaw damper flight directors weather radar a p u apu start auto brake max r t o mode
arm approach hold level change l v nav i s ils t cas tcas checklist check cut close continuous idle connect locked
pre preflight flight before after takeoff thrust climb descend descent parking cockpit preparation flow shutdown
secure left clear pushback request autopilot altimeter battery status condition decimal point zero oh one two
three four five six seven eight nine niner ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen
nineteen twenty thirty forty hundred thousand positive rate starting line minus plus
fifty sixty seventy eighty ninety please the to select put give me us and for do our maintain at of an switch
squawk procedure procedures cruise alt field level collision anti strobes beacons belt fasten signs sign
extend retract command engage disengage shut stop shutdown maximum wings well probes window
okay ok it briefing departure arrival fuel remaining go around minimums minimum decision height baro barometer altimeters q n h vertical intervention""".split()
# ("joke" is NOT in the grammar: on a quiet microphone "check" was read "joke" - a checklist
#  answer must never tell a joke. Jokes: by themselves in the cruise, or JOKE in the bar.)

NUM = {"zero": "0", "oh": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6",
       "seven": "7", "eight": "8", "nine": "9", "niner": "9", "ten": "10", "eleven": "11", "twelve": "12",
       "thirteen": "13", "fourteen": "14", "fifteen": "15", "sixteen": "16", "seventeen": "17",
       "eighteen": "18", "nineteen": "19", "twenty": "20", "thirty": "30", "forty": "40",
       "fifty": "50", "sixty": "60", "seventy": "70", "eighty": "80", "ninety": "90",
       "thousand": "000", "hundred": "00", "decimal": ".", "point": "."}

# multi-word spoken forms -> the module's tokens (longest first)
JOIN = [
    ("q and h", "QNH"), ("q an h", "QNH"), ("q n h", "QNH"), ("q h", "QNH"), ("q n", "QNH"), ("q", "QNH"), ("a p u", "A.P.U."), ("apu", "A.P.U."), ("r t o", "R.T.O."), ("i l s", "I.L.S."), ("ils", "I.L.S."), ("l s", "I.L.S."),
    ("t cas", "T.CAS"), ("tcas", "T.CAS"), ("l nav", "L.NAV"), ("v nav", "V.NAV"),
    ("auto brake", "AUTOBRAKE"), ("seat belts", "SEAT-BELTS"), ("seatbelts", "SEAT-BELTS"),
    ("anti ice", "ANTI-ICE"), ("pre flight", "PRE-FLIGHT"), ("preflight", "PRE-FLIGHT"),
    ("yaw damper", "YAW DUMPER"), ("runway turn off", "RUNWAY TURNOFF"), ("runway turnoff", "RUNWAY TURNOFF"),
    ("window heat", "WINDOWS HEAT"), ("descent", "DESCEND"), ("flight director", "FLIGHT DIRECTORS"),
    ("cut off", "CUT OFF"), ("engine start", "ENGINE START"),
]


# a checklist "check" whose last consonant the grammar turns into a letter (seen in flight:
# "check q" -> CHECK QNH six times, Whisper heard "Check." each time)
CHECK_ALIKE = {"check q", "check q h", "check q n", "check you", "shut q", "check it q"}


def normalise(text):
    if text.lower().strip() in CHECK_ALIKE:
        return "CHECK"
    t = " " + text.lower().strip() + " "
    for a, b in JOIN:
        t = t.replace(" " + a + " ", " " + b + " ")
    out = []
    for w in t.split():
        out.append(NUM.get(w, w).upper())
    s = " ".join(out)
    s = s.replace("SET NAV ", "SET I.L.S. ").replace("NAV 1 ", "I.L.S. 1 ")
    s = s.replace("I.L.S. MODE", "LOCALIZER MODE").replace("ARM I.L.S.", "ARM LOCALIZER")
    s = s.replace("I.L.S.", "LOCALIZER") if s.startswith(("SET I.L.S.", "I.L.S. 1")) else s
    return s


P_VLOG = os.path.join(HERE, "voice_log.txt")       # what was heard, kept or thrown away (diagnosis)

# ---- second opinion: Whisper (accent-robust), on the phrases Vosk segmented ----
WHISPER_DIR = os.path.join(HERE, "whisper", "base.en")
WHISPER_PROMPT = ("Boeing 737 cockpit, the captain calls: flaps 5, gear up, heading 270, speed 210, flight level 120, "
                  "QNH 1013, minimums 200, before taxi checklist, LNAV, VNAV, level change, APU start, autobrake 2, "
                  "landing lights on, probe heat on, check.")
_W_ABBR = {"fl": "flight level", "qnh": "q n h", "lnav": "l nav", "vnav": "v nav", "ils": "i l s", "rto": "r t o",
           "tcas": "t cas", "apu": "a p u", "hdg": "heading", "spd": "speed", "ok": "okay", "flap": "flaps",
           "seatbelt": "seat belts", "seatbelts": "seat belts", "o": "oh", "lvl": "level", "chg": "change",
           "flc": "level change", "mins": "minimums", "autobrakes": "autobrake"}


def whisper_words(text):
    """Whisper's free text ('Flaps 5.', 'FL350', 'QNH 1,013', 'V-NAV') -> the engine's spoken words"""
    import re
    t = text.lower()
    t = re.sub(r"(?<=\d),(?=\d{3})", "", t)                                  # 12,000 -> 12000
    t = re.sub(r"(?<![a-z0-9])[-−](?=\d)", " minus ", t)                 # V/S -1000 (the sign kept)
    t = re.sub(r"(?<![a-z0-9])\+(?=\d)", " plus ", t)
    t = re.sub(r"\bv\s*/\s*s\b", " vertical speed ", t)                      # "V/S" -> vertical speed
    t = re.sub(r"(\d+)\.(\d+)", lambda m: " ".join(m.group(1)) + " decimal " + " ".join(m.group(2)), t)  # 121.5
    t = re.sub(r"([a-z])(\d)", r"\1 \2", t)
    t = re.sub(r"(\d)([a-z])", r"\1 \2", t)                                    # fl350, 5000ft
    t = re.sub(r"[^a-z0-9 ]", " ", t)                                          # punctuation, hyphens
    out = []
    for w in t.split():
        out.extend(_W_ABBR.get(w, w).split())
    return " ".join(out)


_ACTION_RE = None


def is_action(c):
    """a phrase the module acts on (same forms as dev_tools/intent_test.py)"""
    import re
    global _ACTION_RE
    if _ACTION_RE is None:
        _ACTION_RE = re.compile("|".join([
            r"^FLAPS? (UP|\d+)$", r"^GEAR (UP|DOWN)$", r"^HEADING \d+$", r"^SPEED \d+$", r"^ALTITUDE \d+$",
            r"^COURSE \d+$", r"^VERTICAL SPEED -?\d+$", r"^(FLT|LAND) ALT \d+$", r" MODE$", r"^AUTOPILOT$", r"^AUTOBRAKE (R\.T\.O\.|OFF|MAX|[1-3])$",
            r"^TRANSPONDER (STANDBY|T\.CAS|\d \d \d \d)$",
            r"^A\.P\.U\. (START|OFF)$", r"^START ENGINES$", r"^(LANDING|TAXI|STROBE|LOGO|WING|WHEEL|RUNWAY|BEACON) LIGHTS (ON|OFF)$",
            r"^(SEAT-BELTS|PROBE HEAT|WINDOWS HEAT|ENGINE ANTI-ICE|WING ANTI-ICE|YAW DUMPER|FLIGHT DIRECTORS|WEATHER RADAR) (ON|OFF)$",
            r"^TAKEOFF THRUST$", r"CHECKLIST$", r" FLOW$", r"^GO AROUND$", r"^QNH \d+$", r"^MINIMUMS \d+$", r"BRIEFING$",
            r"^FUEL CHECK$", r"CLEAR.*(TAKEOFF|LAND)"]))
    return bool(c) and bool(_ACTION_RE.search(c))


class SpeechGate:
    """Keeps the captain's words, throws away what the grammar 'forced' out of noise
    (engine hum, sim sounds): with an open microphone the recognizer otherwise hears
    HEAT, HEIGHT, WHEEL, "1"... all the time.
      * loudness: the phrase must stand clearly above the background noise level
      * confidence: Vosk's per-word confidence (low for noise squeezed into a word)"""

    def __init__(self):
        self.floor = None          # background noise level (RMS), learnt continuously
        self.peak = 0.0            # loudest chunk since the last phrase
        self.loud = 0              # chunks clearly above the noise
        try:                       # the log keeps the whole flight (engine restarts included)
            with open(P_VLOG, encoding="ascii", errors="ignore") as f:
                self.log = f.read().splitlines()[-400:]
        except OSError:
            self.log = []
        self.log.append(time.strftime("%H:%M:%S ") + "---- voice engine started ----")
        self.last = (0.0, 0.0)     # (peak, noise) of the last phrase judged (calibration)
        self.load_mic()

    def load_mic(self):
        """the calibration (Calibration below): the speech level of this microphone sets the
        thresholds instead of fixed ones (a quiet microphone is no longer taken for noise)"""
        self.min_level, self.k_noise = 60.0, 3.0
        try:
            with open(P_MIC, encoding="utf-8") as f:
                m = json.load(f)
            self.min_level = max(25.0, min(60.0, 0.25 * float(m["speech_peak"])))
            self.k_noise = max(2.0, min(3.0, 0.3 * float(m["ratio"])))
            if self.floor is None:                     # start from the calibrated background, not
                self.floor = max(5.0, float(m["noise"]))   # from the first chunk heard (his voice)
        except (OSError, ValueError, KeyError, TypeError):
            pass

    def reset(self):
        self.peak, self.loud = 0.0, 0

    def feed(self, data, learn_only=False):
        """learn_only: the microphone between push-to-talk presses (nobody speaking to us) - it only
        teaches the background level. With push-to-talk the floor used to be learnt from the held
        key alone, i.e. from his VOICE: it started at 1700 (x70 the real 24) and threw away
        'cockpit preparation' said at confidence 1.00 for four minutes"""
        a = array.array("h", data)
        if not a:
            return 0.0
        rms = math.sqrt(sum(x * x for x in a[::4]) / max(1, len(a[::4])))
        if self.floor is None:
            self.floor = rms
        elif rms < self.floor:                         # quieter than the floor: the floor was too high
            self.floor = 0.8 * self.floor + 0.2 * rms  # (a burst, his voice): comes down in seconds
        elif rms < self.floor * 1.6:                   # quiet chunk: follows the background slowly
            self.floor = 0.97 * self.floor + 0.03 * rms
        else:
            self.floor = 0.999 * self.floor + 0.001 * rms
        if learn_only:
            return rms
        self.peak = max(self.peak, rms)
        # relative to THIS microphone's background (a quiet mic speaks at ~150-200, noise ~20)
        if rms > max(40.0, self.floor * 2.2):
            self.loud += 1
        return rms

    def judge(self, result, ptt_held=False):
        """returns the text to send to the module, "UNKNOWN", or None (noise)"""
        words = [w for w in result.get("result", []) if w.get("word") != "[unk]"]
        raw = result.get("text", "")
        floor = self.floor or 0.0
        # loud enough above the background: 2 loud chunks, or one very loud (a short word: "check").
        # No fixed level: the microphone's own noise floor is the reference; confidence does the rest
        voiced = self.peak > max(self.min_level, floor * self.k_noise) and (self.loud >= 2 or self.peak > floor * 5.0)
        peak, loud = self.peak, self.loud
        self.last = (peak, floor)
        self.reset()
        # push-to-talk: he spoke ON PURPOSE - if nothing is understood he must know it (the copilot
        # asks "say again"); before, a key press that gave nothing looked like a dead key
        spoke = ptt_held and peak > max(60.0, floor * 2.5)
        if not raw.strip():
            if spoke:
                self._log("(push-to-talk, nothing understood)  peak %.0f / noise %.0f  -> UNKNOWN" % (peak, floor))
                return "UNKNOWN"
            return None
        confs = [w.get("conf", 1.0) for w in words]
        mean = sum(confs) / len(confs) if confs else 0.0
        # a sure word said quietly ("check" at 2.8 x the noise, confidence 1.00, was thrown away)
        if mean >= 0.95 and peak > max(50.0, floor * 2.5):
            voiced = True
        if ptt_held:                                    # push-to-talk: the captain is speaking
            voiced = voiced or peak > floor * 1.8
        # clearly spoken (far above the noise, or key held): the grammar's confidence is often low
        # on a short answer ("on" at 15 x the noise, confidence 0.48, was thrown away). Noise
        # squeezed into words ("heat", "height") stays at 1-3 x the noise: never taken
        # Only for a lone checklist answer word (open microphone) or with the key held: a longer
        # phrase read with a low confidence stays thrown away (a wrong order is worse than none)
        strong = peak > floor * 8.0 and loud >= 2
        answer = len(words) == 1 and words[0].get("word", "").upper() in ANSWER_WORDS
        if ptt_held:
            need_mean, need_one = 0.50, 0.45
        elif strong and answer:
            need_mean, need_one = 0.40, 0.40
        else:
            need_mean, need_one = 0.62, 0.85
        ok = voiced and words and (mean >= need_mean and (len(words) > 1 or confs[0] >= need_one))
        text = normalise(" ".join(w["word"] for w in words)) if words else ""
        verdict = text if ok else ("UNKNOWN" if (voiced and loud >= 3 and not words) or spoke else None)
        self._log("%s  conf %.2f  peak %.0f / noise %.0f  -> %s" % (raw, mean, peak, floor, verdict or "thrown away"))
        return verdict

    def _log(self, line):
        self.log.append(time.strftime("%H:%M:%S ") + line)
        self.log = self.log[-400:]
        try:
            with open(P_VLOG, "w", encoding="ascii", errors="ignore") as f:
                f.write("\n".join(self.log) + "\n")
        except OSError:
            pass


class Calibration:
    """About ten seconds (asked from the copilot bar): the copilot asks for three phrases, the
    engine measures how loud the captain speaks above the background on THIS microphone and how
    well it understands him. Saved in mic.json, used by the speech gate (load_mic). Nothing
    heard meanwhile is ever sent as an order."""
    PHRASES = [("flaps five", "FLAPS 5"), ("gear up", "GEAR UP"), ("before taxi checklist", "BEFORE TAXI CHECKLIST")]
    LISTEN = 7.0                                        # seconds to say each phrase

    def __init__(self):
        self.active = False

    def start(self, now):
        self.active, self.i, self.state, self.t = True, 0, "ask", now
        self.peaks, self.floors, self.got, self.mx = [], [], [], 0.0

    def tick(self, now, talking, gate):
        """returns a phrase for the copilot to say (or None)"""
        if not self.active:
            return None
        if self.state == "ask":
            self.state, self.t = "wait_voice", now
            return ("Microphone check. " if self.i == 0 else "") + "Please say: " + self.PHRASES[self.i][0] + "."
        if self.state == "wait_voice":                  # he has finished asking: the captain's turn
            if now - self.t > 0.5 and not talking:
                self.state, self.t, self.mx = "listen", now, 0.0
            return None
        if self.state == "listen":
            self.mx = max(self.mx, gate.peak)
            if now - self.t > self.LISTEN:              # nothing understood: what was heard is still measured
                return self.take(None, self.mx, gate.floor or 0.0)
        return None

    def take(self, text, peak, floor):
        self.peaks.append(max(peak, self.mx))
        self.floors.append(floor)
        self.got.append(text == self.PHRASES[self.i][1])
        self.i += 1
        if self.i < len(self.PHRASES):
            self.state = "ask"
            return None
        return self.finish()

    def finish(self):
        self.active = False
        peaks = sorted(self.peaks)
        speech = peaks[len(peaks) // 2]                 # the median phrase
        floor = max(1.0, sorted(self.floors)[len(self.floors) // 2])
        ratio = speech / floor
        n = sum(self.got)
        if ratio < 2.0 or speech < 20:                  # he did not speak: nothing is changed
            write(P_CALIB, "done nothing heard, calibration not saved")
            return "Microphone check: I did not hear you. Calibration not saved."
        quality = "good" if ratio >= 6 else ("fair" if ratio >= 3.5 else "low")
        write(P_MIC, json.dumps({"speech_peak": round(speech, 1), "noise": round(floor, 1), "ratio": round(ratio, 2),
                                 "understood": n, "date": time.strftime("%Y-%m-%d %H:%M")}))
        write(P_CALIB, "done level %s (speech %.0f, noise %.0f), understood %d/3" % (quality, speech, floor, n))
        tip = "" if n >= 2 else " Speak a little closer to the microphone."
        return "Microphone calibrated. Level %s, %d phrases out of 3 understood.%s" % (quality, n, tip)


class AutoGain:
    """A quiet microphone (speech peak ~150-200) is recognised far worse: the signal is
    brought to a comfortable level (speech peaks ~4000) before the recognizer, x20 max,
    following the recent speech level (not the noise)."""

    def __init__(self):
        self.level = None          # recent loud level (RMS of the loudest chunks)

    def apply(self, data, gate):
        a = array.array("h", data)
        if not a:
            return data
        rms = math.sqrt(sum(x * x for x in a[::4]) / max(1, len(a[::4])))
        floor = gate.floor or rms
        if rms > floor * 2.5:                          # speech: follow its level
            self.level = rms if self.level is None else max(rms, 0.9 * self.level + 0.1 * rms)
        ref = self.level or floor * 6
        gain = max(1.0, min(20.0, 1500.0 / max(ref, 1.0)))
        if gain <= 1.05:
            return data
        return array.array("h", (max(-32767, min(32767, int(x * gain))) for x in a)).tobytes()


ANSWER_WORDS = {"CHECK", "CHECKED", "SET", "ON", "OFF", "ARM", "ARMED", "AUTO", "UP", "DOWN", "CUT", "CLOSE", "CLOSED",
                "OKAY", "OK", "THE", "AND", "IT", "IDLE", "STANDBY", "CONTINUOUS", "CLEAR", "LOCKED"}


class SecondOpinion:
    """Whisper re-reads, in its own thread, a phrase Vosk heard (Whisper understands accents far
    better; Vosk stays the fast first reading). The module uses Whisper's reading only when
    Vosk's is not a command AND both share a key word."""

    def __init__(self):
        self.ok = False
        self.model = None
        self.q = queue.Queue(maxsize=2)
        self.out = queue.Queue()
        if not os.path.exists(os.path.join(WHISPER_DIR, "model.bin")):
            return
        try:
            import faster_whisper  # noqa: F401  (checked here, loaded in the thread)
        except Exception:  # noqa: BLE001
            return
        self.ok = True
        threading.Thread(target=self._run, daemon=True).start()

    def wanted(self, text):
        """a checklist answer ("check", "set", "on") needs no second reading"""
        words = text.split()
        return bool(words) and text != "UNKNOWN" and not all(w in ANSWER_WORDS for w in words)

    def submit(self, vosk_text, pcm):
        if self.ok and self.model is not None and self.wanted(vosk_text) and pcm:
            try:
                self.q.put_nowait((vosk_text, pcm))
            except queue.Full:
                pass

    def _run(self):
        # loaded a while after the engine is ready: no extra load on the PC at the very moment the
        # engine (re)starts during a flight (Vosk alone works meanwhile)
        time.sleep(float(os.environ.get("XACP_WHISPER_DELAY", "20")))
        try:
            import numpy as np
            from faster_whisper import WhisperModel
            # 2 threads: X-Plane keeps the rest of the CPU
            self.model = WhisperModel(WHISPER_DIR, device="cpu", compute_type="int8", cpu_threads=2)
        except Exception:  # noqa: BLE001
            self.ok = False
            return
        while True:
            vosk_text, pcm = self.q.get()
            try:
                t0 = time.time()
                a = np.frombuffer(pcm, dtype=np.int16).astype(np.float32) / 32768.0
                segs, _ = self.model.transcribe(a, language="en", beam_size=1, without_timestamps=True,
                                                condition_on_previous_text=False, initial_prompt=WHISPER_PROMPT,
                                                vad_filter=False, temperature=0.0)
                txt = " ".join(s.text for s in segs).strip()
                self.out.put((vosk_text, normalise(whisper_words(txt)) if txt else "", txt, time.time() - t0))
            except Exception:  # noqa: BLE001
                pass


class Utterance:
    """the audio of the phrase being spoken (what Vosk heard), for the second reading"""

    def __init__(self):
        self.chunks = []           # (pcm, rms)

    def add(self, data, rms):
        self.chunks.append((data, rms))
        del self.chunks[:-40]      # 10 s at most

    def take(self, floor):
        """the loud part, with a little margin (not the long silence before it)"""
        ch, self.chunks = self.chunks, []
        loud = [i for i, (_, r) in enumerate(ch) if r > max(40.0, (floor or 0) * 2.2)]
        if not loud:
            return b""
        a, b = max(0, loud[0] - 2), min(len(ch), loud[-1] + 3)
        return b"".join(d for d, _ in ch[a:b])

    def clear(self):
        self.chunks = []


def rms_of(data):
    a = array.array("h", data)
    return math.sqrt(sum(x * x for x in a[::4]) / max(1, len(a[::4]))) if a else 0.0


def read_say_queue():
    """say.txt holds the last phrases as complete lines "<sequence>|<text>"."""
    raw = read(P_SAY_RAW, "")
    out = []
    for line in raw.split("\n"):
        n, sep, text = line.partition("|")
        if sep and n.strip().isdigit():
            out.append((int(n), text))
    return out


def read(path, default=""):
    try:
        with open(path, "r", encoding="ascii", errors="ignore") as f:
            return f.read().strip()
    except OSError:
        return default


def write(path, text):
    tmp = path + ".tmp"
    try:
        with open(tmp, "w", encoding="ascii", errors="ignore") as f:
            f.write(text)
        os.replace(tmp, path)
    except OSError:
        pass


# ---- updates: a newer XAnimCopilot+ is found on GitHub and installed in flight, on request ----
# The module writes update_ctx.txt (its version, the aircraft folder, check=1/0); this engine reads
# version.json from GitHub (at start, then every 6 h) and writes update.txt:
#   none|<version>   available|<version>|<notes>|<aircraft reload 0/1>   manual|<version>|<page>
#   installing|<version>   done|<version>|<lua,voice,model,aircraft>   failed|<why>   error|<why>
# The captain's click writes update_go.txt = "go": the update package (the small cumulative zip,
# its SHA-256 checked) is applied like INSTALL.bat does it (old files saved, a manifest that
# UNINSTALL.bat undoes). Only from the project's own GitHub releases; never the Python runtime.
UPDATE_URL = "https://raw.githubusercontent.com/razintel3-byte/XAnimCopilotPlus/main/version.json"
UPDATE_ALLOWED = "https://github.com/razintel3-byte/XAnimCopilotPlus/releases/download/"
P_UPD = os.path.join(HERE, "update.txt")
P_UPD_GO = os.path.join(HERE, "update_go.txt")
P_UPD_CTX = os.path.join(HERE, "update_ctx.txt")


def version_key(v):
    """'1.0 beta 2' < '1.0 beta 10' < '1.0' < '1.0.1' < '1.1 beta 1'"""
    import re
    m = re.match(r"\s*v?(\d+)(?:\.(\d+))?(?:\.(\d+))?\s*(?:[-_ ]?(beta|b)[-_ ]?(\d+))?", v or "", re.I)
    if not m:
        return (0, 0, 0, 0, 0)
    a, b, c = int(m.group(1)), int(m.group(2) or 0), int(m.group(3) or 0)
    return (a, b, c, 0, int(m.group(5) or 0)) if m.group(4) else (a, b, c, 1, 0)


def foreign_figure(slot):
    """the aircraft's copilot slot holds ANOTHER add-on's figure (JARDesign Co-Pilot... in a Zibo)"""
    try:
        if os.path.getsize(slot) <= 4096:
            return False                                  # (the aircraft's own empty stub)
        with open(slot, "rb") as f:
            return b"xanimcopilot" not in f.read(4096).lower()
    except OSError:
        return False


def apply_update(data, version, aircraft, xp=None, voice=None, log=None, a320=None):
    """the files\\... of an update package -> their places; returns what changed
    ({lua, voice, model, aircraft}). Each replaced file saved first; manifest written as it goes.
    aircraft: the Level Up 737's folder; a320: the ToLiss A320's (its 3D copilot), each or None."""
    import io, shutil, zipfile
    voice = voice or HERE
    xp = os.path.normpath(xp or os.path.dirname(voice))
    ac = os.path.normpath(aircraft) if aircraft else None
    a320 = os.path.normpath(a320) if a320 else None
    fwl = os.path.join(xp, "Resources", "plugins", "FlyWithLua", "Scripts")
    z = zipfile.ZipFile(io.BytesIO(data))
    bk = os.path.join(xp, "XAnimCopilotPlus_backup", time.strftime("%Y%m%d_%H%M%S") + "_update")
    os.makedirs(bk, exist_ok=True)
    man_path = os.path.join(bk, "manifest.txt")
    man = ["VERSION|" + version, "XPLANE|" + xp, "AIRCRAFT|" + (ac or "")]

    def save_manifest():
        with open(man_path, "w", encoding="utf-8", newline="\r\n") as f:
            f.write("\n".join(man) + "\n")
    save_manifest()
    flags = set()
    for info in z.infolist():
        if info.is_dir():
            continue
        parts = info.filename.replace("\\", "/").split("/")
        if "files" not in parts:
            continue
        rel = parts[parts.index("files") + 1:]
        if len(rel) < 2 or any(p in ("", ".", "..") or ":" in p for p in rel):
            continue
        top, rest = rel[0], rel[1:]
        if top == "FlyWithLua":
            base, flag = fwl, "lua"
        elif top == "Aircraft" and ac:
            if rest[0] == "objects" and foreign_figure(os.path.join(ac, "objects", "jdcopilot.obj")):
                continue                                  # (another add-on's copilot figure: kept)
            base, flag = ac, ("model" if rest[-1].lower().endswith((".obj", ".dds", ".png")) else "aircraft")
        elif top == "ToLissA320" and a320:                  # (the A320 module gives it only when the slot is ours)
            base, flag = a320, ("model" if rest[-1].lower().endswith((".obj", ".dds", ".png")) else "aircraft")
        elif top == "XAnimCopilot_Voice" and rest[0] != "python" and (WINDOWS or rest[0] != "piper"):
            # (the running Python: never live; the piper program of the package is Windows')
            base, flag = voice, "voice"
        else:
            continue
        dst = os.path.normpath(os.path.join(base, *rest))
        new = z.read(info)
        if os.path.exists(dst):
            with open(dst, "rb") as f:
                if f.read() == new:
                    continue
            try:
                relp = os.path.relpath(dst, xp)
            except ValueError:
                relp = os.path.join("other", os.path.basename(dst))
            save = os.path.join(bk, "files", relp)
            os.makedirs(os.path.dirname(save), exist_ok=True)
            shutil.copy2(dst, save)
            man.append("BAK|%s|%s" % (dst, save))
        else:
            d, missing = os.path.dirname(dst), []
            while not os.path.exists(d):
                missing.insert(0, d)
                d = os.path.dirname(d)
            for m in missing:
                os.makedirs(m, exist_ok=True)
                man.append("MKDIR|" + m)
            man.append("ADD|" + dst)
        save_manifest()                                  # (an update cut in the middle: still undone)
        tmp = dst + ".xacp_new"
        with open(tmp, "wb") as f:
            f.write(new)
        os.replace(tmp, dst)
        flags.add(flag)
        if log:
            log("  update: " + os.path.relpath(dst, xp))
    save_manifest()
    return flags


class Updater:
    def __init__(self, log, voice=None):
        self.log = log
        self.voice = voice                                # (the voice folder: this one; the test bench's)
        self.busy = False
        self.info = None
        self.restart = False
        self.next_check = time.time() + 20                # (the engine's start first)

    @staticmethod
    def ctx():
        d = {}
        for ln in read(P_UPD_CTX, "").splitlines():
            if "=" in ln:
                k, v = ln.split("=", 1)
                d[k.strip()] = v.strip()
        return d

    @staticmethod
    def fetch(url, limit):
        import urllib.request
        req = urllib.request.Request(url, headers={"User-Agent": "XAnimCopilotPlus-updater", "Cache-Control": "no-cache"})
        with urllib.request.urlopen(req, timeout=30) as r:
            data = r.read(limit + 1)
        if len(data) > limit:
            raise ValueError("file too big")
        return data

    def tick(self, now):                                  # main loop, once a second
        if self.busy:
            return
        c = self.ctx()
        if read(P_UPD_GO, "") == "go":
            write(P_UPD_GO, "")
            if self.info:
                self.busy = True
                threading.Thread(target=self.install, args=(dict(self.info), c), daemon=True).start()
            return
        if c.get("check", "1") != "0" and c.get("version") and now >= self.next_check:
            self.next_check = now + 6 * 3600
            self.busy = True
            threading.Thread(target=self.check, args=(c,), daemon=True).start()

    def check(self, c):
        try:
            j = json.loads(self.fetch(UPDATE_URL + "?t=%d" % int(time.time()), 64 * 1024).decode("utf-8"))
            ver, mine = str(j.get("version", "")), c["version"]
            if version_key(ver) <= version_key(mine):
                write(P_UPD, "none|" + mine)
                return
            notes = " ".join(str(j.get("notes", "")).split())[:300].replace("|", "/")
            if j.get("base") and version_key(mine) < version_key(j["base"]) or not j.get("url"):
                write(P_UPD, "manual|%s|%s" % (ver, str(j.get("page", "")).replace("|", "")))   # a full download
            elif str(j["url"]).startswith(UPDATE_ALLOWED) and len(str(j.get("sha256", ""))) == 64:
                self.info = j
                write(P_UPD, "available|%s|%s|%d" % (ver, notes, 1 if j.get("aircraft_reload") else 0))
            else:
                write(P_UPD, "error|untrusted update address")
            self.log("update check: %s available (installed %s)" % (ver, mine))
        except Exception as e:  # noqa: BLE001   (no internet: nothing said, nothing changed)
            write(P_UPD, "error|" + str(e)[:150].replace("|", "/"))
        finally:
            self.busy = False

    def install(self, j, c):
        import hashlib
        try:
            write(P_UPD, "installing|" + j["version"])
            self.log("update: downloading %s" % j["url"])
            data = self.fetch(j["url"], 300 * 1024 * 1024)
            if hashlib.sha256(data).hexdigest().lower() != str(j["sha256"]).lower():
                raise ValueError("the download is damaged (checksum)")
            flags = apply_update(data, j["version"], c.get("aircraft"), voice=self.voice, log=self.log, a320=c.get("a320"))
            self.info = None
            write(P_UPD, "done|%s|%s" % (j["version"], ",".join(sorted(flags))))
            self.log("update %s installed (%s)" % (j["version"], ",".join(sorted(flags)) or "nothing new"))
            if "voice" in flags:
                self.restart = True                       # this engine restarts on its new code
        except Exception as e:  # noqa: BLE001
            write(P_UPD, "failed|" + str(e)[:150].replace("|", "/"))
            self.log("update failed: %s" % e)
        finally:
            self.busy = False


class Tts:
    """Copilot voice: Windows built-in English voice (Microsoft Zira) through one
    persistent PowerShell process (nothing to install). Speeches are queued."""

    def __init__(self):
        self.p = None
        if not WINDOWS:
            return
        try:
            self.p = subprocess.Popen(
                ["powershell", "-NoProfile", "-NonInteractive", "-Command", "-"],
                stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                text=True, creationflags=NO_WINDOW)
            self.send("Add-Type -AssemblyName System.Speech")
            self.send("$s = New-Object System.Speech.Synthesis.SpeechSynthesizer")
            self.send("try { $s.SelectVoice('" + VOICE + "') } catch { }")
            self.send("$s.Rate = 1")
        except Exception:  # noqa: BLE001
            self.p = None

    def send(self, line):
        self.p.stdin.write(line + "\n")
        self.p.stdin.flush()

    def speak(self, text):
        if self.p is None or self.p.poll() is not None:
            return False
        try:
            self.send("$null = $s.SpeakAsync('" + text.replace("'", "''") + "')")
            return True
        except OSError:
            return False

    def close(self):
        try:
            if self.p and self.p.poll() is None:
                self.p.stdin.close()
                self.p.wait(timeout=5)
        except Exception:  # noqa: BLE001
            pass


class PiperTts:
    """Copilot voice: Piper neural TTS (voice 'Ryan', male), kept loaded so it
    answers at once; audio is played while it is produced."""

    def __init__(self, sd):
        self.p = None
        self.buf = bytearray()
        self.lock = threading.Lock()
        self.last_sound = 0.0
        self.sent_at = 0.0
        self.last_chunk = 0.0
        # paths RELATIVE to this folder (cwd): piper.exe takes its arguments in the ANSI code page and finds
        # espeak-ng-data from its own absolute path - both failed in "D:\Jeux été\..." (audit B3, measured)
        self.p = subprocess.Popen(
            [PIPER_EXE, "--model", os.path.relpath(PIPER_VOICE, HERE), "--output_raw", "--length_scale", "0.92",
             "--sentence_silence", "0.35",    # a real pause after each phrase (no run-on speech)
             "--espeak_data", os.path.join("piper", "espeak-ng-data")],
            cwd=HERE, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            creationflags=(NO_WINDOW | 0x00008000) if WINDOWS else 0)    # + ABOVE_NORMAL_PRIORITY
        self.playing = False
        threading.Thread(target=self._reader, daemon=True).start()
        self._open_output(sd)

    def _open_output(self, sd):
        self.out = sd.RawOutputStream(samplerate=PIPER_RATE, channels=1, dtype="int16",
                                      blocksize=2048, latency="high", callback=self._play)
        self.out.start()

    def _reader(self):
        while True:
            chunk = self.p.stdout.read1(4096) if hasattr(self.p.stdout, "read1") else self.p.stdout.read(4096)
            if not chunk:
                break
            with self.lock:
                self.buf.extend(chunk)
                self.last_chunk = time.time()

    def _play(self, outdata, frames, t, status):
        n = frames * 2
        with self.lock:
            # start a phrase only with 0.35 s of audio ready (or when the phrase is complete):
            # under X-Plane load, playing each chunk as it came made the voice stutter
            if not self.playing:
                if len(self.buf) >= int(PIPER_RATE * 2 * 0.35) or (self.buf and time.time() - self.last_chunk > 0.25):
                    self.playing = True
                    # Piper starts each phrase on its very first sample: a short lead-in keeps
                    # the attack of short words ("on", "set") from being swallowed
                    self.buf[0:0] = b"\x00" * (int(PIPER_RATE * 0.08) * 2)
            if self.playing:
                data = bytes(self.buf[:n])
                del self.buf[:n]
                if not self.buf:
                    self.playing = False
            else:
                data = b""
        if data:
            self.last_sound = time.time()
        outdata[:len(data)] = data
        if len(data) < n:
            outdata[len(data):] = b"\x00" * (n - len(data))

    def speak(self, text):
        if self.p is None or self.p.poll() is not None:
            return False
        try:
            self.p.stdin.write((text.replace("\n", " ") + "\n").encode("utf-8"))
            self.p.stdin.flush()
            self.sent_at = time.time()
            return True
        except OSError:
            return False

    def speaking(self):
        now = time.time()
        with self.lock:
            pending = len(self.buf) > 0
        # sound still queued, played less than 0.4 s ago, or text sent and audio not yet produced
        return pending or now - self.last_sound < 0.4 or (now - self.sent_at < 1.5 and self.last_sound < self.sent_at)

    def close(self):
        try:
            self.out.stop()
            self.p.stdin.close()
            self.p.wait(timeout=5)
        except Exception:  # noqa: BLE001
            pass


class PiperModuleTts(PiperTts):
    """The same voice (Piper 'Ryan', same pace and pauses) through Piper's Python module, in a thread
    of this engine: the macOS (Apple Silicon) and Linux packages, which have no piper program.
    Played by PiperTts's player (same buffering, same lead-in)."""

    def __init__(self, sd):
        from piper import PiperVoice, SynthesisConfig
        self.p = None
        self.buf = bytearray()
        self.lock = threading.Lock()
        self.last_sound = self.sent_at = self.last_chunk = 0.0
        self.playing = False
        self.voice = PiperVoice.load(PIPER_VOICE, download_dir=HERE)
        self.cfg = SynthesisConfig(length_scale=0.92)
        self.rate = self.voice.config.sample_rate
        self.q = queue.Queue()
        self.alive = True
        threading.Thread(target=self._work, daemon=True).start()
        self._open_output(sd)

    def _work(self):
        silence = b"\x00\x00" * int(self.rate * 0.35)          # a real pause after each phrase
        try:                                                   # warmed up once, not heard: the first
            for _ in self.voice.synthesize("Ready.", syn_config=self.cfg):   # phrase came 1.8 s late
                pass
        except Exception:  # noqa: BLE001
            pass
        while self.alive:
            text = self.q.get()
            if text is None:
                break
            try:
                for chunk in self.voice.synthesize(text, syn_config=self.cfg):
                    with self.lock:
                        self.buf.extend(chunk.audio_int16_bytes + silence)
                        self.last_chunk = time.time()
            except Exception:  # noqa: BLE001   (one phrase lost, never the engine)
                pass

    def speak(self, text):
        if not self.alive:
            return False
        self.q.put(text.replace("\n", " "))
        self.sent_at = time.time()
        return True

    def close(self):
        self.alive = False
        self.q.put(None)
        try:
            self.out.stop()
        except Exception:  # noqa: BLE001
            pass


class SystemTts:
    """Last fallback outside Windows: the system's own voice - macOS 'say', Linux spd-say / espeak-ng.
    One phrase at a time, in order (a thread waits for each)."""

    def __init__(self):
        import shutil
        self.cmd = None
        if sys.platform == "darwin" and shutil.which("say"):
            self.cmd = ["say", "-r", "190"]
        else:
            for c in (["spd-say", "-w", "-l", "en"], ["espeak-ng", "-v", "en-us"], ["espeak", "-v", "en-us"]):
                if shutil.which(c[0]):
                    self.cmd = c
                    break
        self.q = queue.Queue()
        self.busy_until = 0.0
        self.talking = False
        threading.Thread(target=self._work, daemon=True).start()

    def _work(self):
        while True:
            text = self.q.get()
            if text is None:
                break
            self.talking = True
            try:
                subprocess.run(self.cmd + [text], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=60)
            except Exception:  # noqa: BLE001
                pass
            self.talking = False
            self.busy_until = time.time() + 0.3

    def speak(self, text):
        if not self.cmd:
            return False
        self.q.put(text.replace("\n", " "))
        self.talking = True
        return True

    def speaking(self):
        return self.talking or not self.q.empty() or time.time() < self.busy_until

    def close(self):
        self.q.put(None)


def make_tts(sd, log=None):
    """the copilot's voice: Piper (program, else module), else the system's voice"""
    makers = []
    if os.path.exists(PIPER_VOICE):
        if os.path.exists(PIPER_EXE):
            makers.append(("piper", lambda: PiperTts(sd)))
        makers.append(("piper module", lambda: PiperModuleTts(sd)))
    makers.append(("windows voice", Tts) if WINDOWS else ("system voice", SystemTts))
    for name, make in makers:
        try:
            t = make()
            if log:
                log("copilot voice: " + name)
            return t
        except Exception as e:  # noqa: BLE001
            if log:
                log("copilot voice: %s unavailable (%s)" % (name, str(e)[:120]))
    return Tts()


LICENCE_LOG = [None]                                    # (the licence thread logs through the gate's log)


def open_mic(sd, rate, cb, log=None):
    """Open the microphone as 16 kHz mono int16 blocks for Vosk, whatever the device accepts.
    Some mics / drivers refuse 16 kHz mono ("PaErrorCode -9999 the specified format is not
    supported", forum 2026-12-04): try the default device as is, then at its own rate and channel
    count, then the other host APIs' default inputs (MME converts almost anything); the audio is
    downmixed and resampled to `rate` before it reaches the recognizer."""
    tries, seen = [], set()

    def add(dev):
        try:
            info = sd.query_devices(dev, "input")
        except Exception:  # noqa: BLE001
            return
        key = info.get("index", dev)
        if key in seen:
            return
        seen.add(key)
        own = int(info.get("default_samplerate") or rate)
        chs = max(1, int(info.get("max_input_channels") or 1))
        for r, c in ((rate, 1), (own, 1), (own, min(2, chs)), (48000, min(2, chs)), (44100, min(2, chs))):
            if (key, r, c) not in tries:
                tries.append((key, r, c))
    add(None)
    try:
        for api in sd.query_hostapis():
            if api.get("default_input_device", -1) >= 0:
                add(api["default_input_device"])
    except Exception:  # noqa: BLE001
        pass
    err = None
    for dev, r, c in tries:
        try:
            sd.check_input_settings(device=dev, samplerate=r, channels=c, dtype="int16")
        except Exception as e:  # noqa: BLE001
            err = err or e
            continue
        if r == rate and c == 1:
            use = cb
        else:
            import numpy as np
            step = rate / float(r)
            phase = [0.0]

            def use(indata, frames, t, status, c=c, r=r):
                x = np.frombuffer(bytes(indata), dtype=np.int16).astype(np.float32)
                if c > 1:
                    x = x.reshape(-1, c).mean(axis=1)
                if r != rate:
                    pos = np.arange(phase[0], len(x), 1.0 / step)
                    phase[0] = pos[-1] + 1.0 / step - len(x) if len(pos) else phase[0] - len(x)
                    x = np.interp(pos, np.arange(len(x)), x)
                cb(np.clip(x, -32768, 32767).astype(np.int16).tobytes(), len(x), t, status)
        try:
            s = sd.RawInputStream(device=dev, samplerate=r, blocksize=int(r // 4), dtype="int16",
                                  channels=c, callback=use)
        except Exception as e:  # noqa: BLE001
            err = err or e
            continue
        if log and (dev, r, c) != tries[0]:
            try:
                name = sd.query_devices(s.device)["name"]
            except Exception:  # noqa: BLE001
                name = str(dev)
            log("microphone opened as %d Hz, %d channel(s) on '%s' (converted to %d Hz mono)" % (r, c, name, rate))
        return s
    raise err or RuntimeError("no microphone found")


def main():
    # single instance: another engine already running?
    try:
        if time.time() - os.path.getmtime(P_LOCK) < 3:
            return
    except OSError:
        pass
    write(P_LOCK, str(int(time.time())))
    try:
        os.chdir(HERE)                                  # (models opened by relative paths: accents)
    except OSError:
        pass
    # the A320 copilot's licence (xacp_license.py, A320 payware package only: the 737 never asks):
    # license_a320.txt written now from the activation on disk, an online check at most every 30 days,
    # in the background (offline: nothing waits, nothing is refused before the long grace period)
    try:
        if HERE not in sys.path:                        # (the shipped Python's ._pth: no script folder)
            sys.path.insert(0, HERE)
        import xacp_license

        xacp_license.License(HERE).write_status()       # (now, before the models load)

        def _licence_loop():
            time.sleep(30)                              # (the engine's start first; log: the gate's)
            while True:
                xacp_license.engine_check(HERE, LICENCE_LOG[0])
                time.sleep(6 * 3600)
        threading.Thread(target=_licence_loop, daemon=True).start()
    except Exception:  # noqa: BLE001                   (the free package: no licence module at all)
        pass
    # phrases queued from now on (even while the model loads) will be spoken once ready
    say_seq = max([q[0] for q in read_say_queue()] or [0])
    write(P_STATUS, "starting")
    try:
        import sounddevice as sd
        from vosk import KaldiRecognizer, Model, SetLogLevel
        SetLogLevel(-1)
        # (relative: Vosk fails on an absolute path with accents / Cyrillic - audit B3, measured)
        model = Model("model")
        rate = 16000
        # the active aircraft's module may add its own words (vocab_extra.txt: the A320's "full",
        # "medium", "spoilers"...); the 737 writes none, so its grammar stays exactly as tuned
        # vocab_extra.txt may also say "=only" (its words REPLACE the 737's: a short grammar of its own
        # - on the A320 the 737's 250 words made "power up" heard "below up", "logo idle"...) and give
        # Whisper its own example sentence ("prompt: ..." line)
        global WHISPER_PROMPT
        vtxt = read(P_VOCAB, "")
        only, words = False, []
        for ln in vtxt.splitlines():
            if ln.strip().lower().startswith("prompt:"):
                WHISPER_PROMPT = ln.split(":", 1)[1].strip() or WHISPER_PROMPT
            else:
                for w in ln.lower().split():
                    if w == "=only":
                        only = True
                    elif w.isalpha():
                        words.append(w)
        extra = sorted(set(words))
        write(P_VOCAB_LOADED, vtxt.strip())
        grammar = json.dumps(sorted(set(extra) if only else (set(WORDS) | set(extra))) + ["[unk]"])
        grammar_note = "grammar: %d words%s" % (len(json.loads(grammar)) - 1, " (the aircraft's own)" if only else "")
        rec = KaldiRecognizer(model, rate, grammar)
        rec.SetWords(True)                              # per-word confidence: noise is thrown away
    except Exception as e:  # noqa: BLE001
        write(P_STATUS, "error: " + str(e)[:200])
        return

    audio = queue.Queue()

    def cb(indata, frames, t, status):
        audio.put(bytes(indata))

    gate = SpeechGate()
    tts = make_tts(sd, gate._log)                       # Piper, else the system's voice
    gate._log(grammar_note)
    LICENCE_LOG[0] = gate._log
    agc = AutoGain()
    second = SecondOpinion()                            # Whisper, if installed (whisper/base.en)
    utt = Utterance()
    speaking_flag = None
    mute_until = 0.0
    last = read(P_OUT, "0|").splitlines()
    seq = int((last[-1] if last else "0|").split("|")[0] or 0)
    sent = []                                           # the last phrases, all in recognized.txt

    def send(text):
        nonlocal seq
        seq += 1
        sent.append("%d|%s" % (seq, text.replace("\n", " ")))
        del sent[:-6]
        # several lines: a phrase quickly followed by its second reading is never lost
        write(P_OUT, "\n".join(sent) + "\n")

    calib = Calibration()
    calib_say = []                                      # what the calibration asks the copilot to say

    def heard(out, pcm):
        if calib.active:                                # microphone check: measured, NEVER sent as an order
            if calib.state == "listen" and out:
                msg = calib.take(out, gate.last[0], gate.last[1])
                if msg:
                    calib_say.append(msg)
            return
        if out:
            send(out)
            second.submit(out, pcm)

    was_open = False
    prev_ptt = None
    last_beat_check = 0.0
    started_at = time.time()
    hw = HardwarePTT()
    updater = Updater(gate._log)
    hw_prev = "0"
    write(P_PTT_HW, "0")
    b = hw.read_binding()
    gate._log("push-to-talk key: %s, joystick button: %s" % (
        (b[2] + " (X-Plane key binding, read from the keyboard)") if b else "none bound to XAnimCopilotPlus/push_to_talk",
        "yes" if hw.joy else "no"))
    try:
        with open_mic(sd, rate, cb, gate._log):
            write(P_STATUS, "ready")
            while True:
                now = time.time()
                if now - last_beat_check > 1.0:
                    last_beat_check = now
                    write(P_LOCK, str(int(time.time())))
                    try:
                        # X-Plane / the module is gone. At startup X-Plane often loads scenery for a
                        # long time without running the scripts: 90 s of grace then (it used to quit
                        # and stay "stopped" for the whole flight), 30 s afterwards
                        # (30 s was too short in flight: the engine stopped 4 times in one A320 flight,
                        #  X-Plane busy with scenery or a screenshot; the module's watchdog restarted it)
                        # (and 90 s at startup was too short too: "no heartbeat for 90 s" while X-Plane
                        #  loaded the ToLiss and its scenery, the module had to start it again: 240 s)
                        limit = 240 if now - started_at < 300 else 60
                        age = now - os.path.getmtime(P_BEAT)
                        if age > limit:
                            gate._log("engine stops: no heartbeat from X-Plane for %.0f s" % age)
                            break
                    except OSError:
                        gate._log("engine stops: heartbeat file gone")
                        break
                    updater.tick(now)                       # a newer version? installed when asked
                    if updater.restart:                     # its own code was updated: the module
                        gate._log("engine stops: restarting on its updated code")
                        break                               # starts it again (on the new code)
                    if not calib.active and read(P_CALIB, "") == "start":    # asked from the copilot bar
                        write(P_CALIB, "running")
                        calib.start(now)
                        gate._log("---- microphone calibration ----")
                ptt = read(P_PTT, "open")
                if ptt == "quit":
                    gate._log("engine stops: asked by the module (quit)")
                    break
                # the push-to-talk key held on the keyboard counts like the X-Plane command
                hw_down = hw.down(now)
                # "PTT only" asked but X-Plane has no key / button for it: the microphone stays open
                # (he would never hear anything), and the module tells the captain ("x")
                nokey = ptt == "0" and not hw_down and not hw.any_binding(now)
                state = "1" if hw_down else ("x" if nokey else "0")
                if state != hw_prev:
                    if hw_down or hw_prev == "1":
                        gate._log("push-to-talk key %s (keyboard)" % ("pressed" if hw_down else "released"))
                    elif nokey:
                        gate._log("push-to-talk only, but no key / button bound in X-Plane: microphone open")
                    hw_prev = state
                    write(P_PTT_HW, state)
                if hw_down:
                    ptt = "1"
                elif nokey:
                    ptt = "open"
                # push-to-talk key released (also in "always listening" mode): the phrase is
                # finished and sent at once, no waiting for the recognizer's end of speech
                if prev_ptt == "1" and ptt == "open":
                    out = gate.judge(json.loads(rec.FinalResult()), ptt_held=True)
                    heard(out, utt.take(gate.floor))
                # (no sound on the push-to-talk key: the bar's light shows it is held)
                prev_ptt = ptt
                # Whisper's reading of the last phrase: sent as "+<Vosk>\t<Whisper>" (the module decides)
                while not second.out.empty():
                    vosk_text, wtext, wraw, dt = second.out.get_nowait()
                    gate._log("  second opinion %.1f s: %r -> %s" % (dt, wraw, wtext or "-"))
                    if wtext and wtext != vosk_text:
                        send("+%s\t%s" % (vosk_text, wtext))
                # the copilot speaks (queue written by the module), in order, nothing lost
                for n, text in read_say_queue():
                    if n > say_seq:
                        say_seq = n
                        if text.strip() and tts.speak(text.strip()):
                            mute_until = max(mute_until, now) + 0.6 + 0.36 * len(text.split())
                            # the captain may be in the middle of a phrase: it is FINISHED and sent
                            # (his words, said before ours), never thrown away (the recognizer restarts)
                            if ptt != "1":                 # key held: he keeps talking, nothing cut
                                out = gate.judge(json.loads(rec.FinalResult()), ptt_held=False)
                                heard(out, utt.take(gate.floor))
                talking = tts.speaking() if hasattr(tts, "speaking") else now < mute_until
                # microphone check: the copilot asks each phrase, then listens (see Calibration)
                if calib.active or calib_say:
                    msg = calib.tick(now, talking, gate) if calib.active else None
                    for text in ([msg] if msg else []) + calib_say:
                        if tts.speak(text):
                            mute_until = max(mute_until, now) + 0.6 + 0.36 * len(text.split())
                        rec.Reset()
                        gate.reset()
                        utt.clear()
                    if calib_say or (msg and not calib.active):
                        gate.load_mic()                 # the new levels, at once
                    del calib_say[:]
                if talking != speaking_flag:            # live "he is talking" signal (lip-sync, checklist)
                    speaking_flag = talking
                    write(P_SPEAK, "1" if talking else "0")
                listening = (ptt == "open" or ptt == "1") and (not talking or ptt == "1")
                if calib.active and calib.state == "listen":   # (push-to-talk-only mode too)
                    listening = True
                try:
                    data = audio.get(timeout=0.1)
                except queue.Empty:
                    data = None
                if not listening:
                    if talking:                        # his own voice: drop it, never a command
                        rec.Reset()
                        gate.reset()
                        utt.clear()
                        was_open = False
                    elif was_open:                     # key released: finish the sentence now
                        out = gate.judge(json.loads(rec.FinalResult()), ptt_held=True)
                        was_open = False
                        heard(out, utt.take(gate.floor))
                    pending = [data] if data else []
                    while not audio.empty():
                        pending.append(audio.get_nowait())
                    if not talking:                    # the background between presses (never his voice)
                        for d in pending:
                            gate.feed(d, learn_only=True)
                    continue
                was_open = True
                if data:
                    level = gate.feed(data)             # the gate measures the real microphone level
                    data = agc.apply(data, gate)        # the recognizer gets a comfortable level
                    utt.add(data, level)
                if data and rec.AcceptWaveform(data):
                    out = gate.judge(json.loads(rec.Result()), ptt_held=(ptt == "1"))
                    heard(out, utt.take(gate.floor))
    except Exception as e:  # noqa: BLE001
        write(P_STATUS, "error: " + str(e)[:200])
        try:
            gate._log("engine stops: error %s" % e)
        except Exception:  # noqa: BLE001
            pass
        return
    tts.close()
    write(P_PTT_HW, "0")
    write(P_STATUS, "stopped")


if __name__ == "__main__":
    main()
