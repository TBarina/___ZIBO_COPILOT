--[[
  XAnimCopilot+  -  a Boeing first officer for the Level Up 737NG (X-Plane 12)
  ---------------------------------------------------------------------------
  Drives the 3D copilot (XAnimCopilot's model, used with its author's permission):
    * FO / PM normal procedures in FCOM order, done by hand on the real switches:
      preflight, before start, engine start, before taxi, before takeoff, line up,
      after takeoff, 10 000 ft, descent, approach, landing, after landing,
      shutdown, secure.
    * The Boeing Normal Checklist, read aloud with the real values, answered by
      voice or from the copilot bar.
    * Pilot Monitoring callouts and deviation calls, ATC clearances, briefings,
      fuel and top-of-descent calls, a flight report at the end.
    * Voice: Vosk + Whisper speech recognition, Piper "Ryan" voice. The engine
      lives in X-Plane 12\XAnimCopilot_Voice and is started by this script.
  Copilot bar at the bottom left; settings: bar > INFO > SETTINGS.

  Callouts the aircraft already plays with its recorded FO voice (80 kt, V1, rotate,
  positive rate, 1000 to go, approaching minimums) are skipped automatically while
  that voice is active.

  Bindable commands (Settings > Keyboard / Joystick, search "XAC+"):
    XAnimCopilotPlus/push_to_talk       XAnimCopilotPlus/copilot_bar
    XAnimCopilotPlus/flow/cockpit_prep  (preflight)   .../flow/before_start
    .../flow/engine_start   .../flow/before_taxi    .../flow/before_takeoff
    .../flow/lineup         .../flow/after_takeoff  .../flow/descent
    .../flow/approach       .../flow/landing        .../flow/after_landing
    .../flow/shutdown       .../flow/secure
    XAnimCopilotPlus/toggle_callouts    XAnimCopilotPlus/settings_window
]]

local XACP_VERSION = "1.1 beta 3"
XACP_VERSION_STR = XACP_VERSION                    -- (the updater, the bar)

-- Only run on the Zibo / Level Up 737 family.
-- The 737's own plugin may create its datarefs a moment AFTER the scripts are loaded: the module
-- then waited for a manual "reload scripts" (it looked switched off). It now looks again every
-- second for 2 minutes and reloads the scripts by itself as soon as the 737 is there.
if XPLMFindDataRef("laminar/B738/FMS/v1_set") == nil then
  logMsg("[XAnimCopilot+] Zibo/LevelUp 737 not detected yet - waiting for it")
  XACP_WAIT_N = 0
  function XACP_wait_for_zibo()
    if XACP_WAIT_N == nil then return end
    XACP_WAIT_N = XACP_WAIT_N + 1
    if XPLMFindDataRef("laminar/B738/FMS/v1_set") ~= nil then
      XACP_WAIT_N = nil
      if XPLMFindCommand("FlyWithLua/debugging/reload_scripts") then
        logMsg("[XAnimCopilot+] Zibo/LevelUp 737 detected - reloading the scripts to start the copilot")
        command_once("FlyWithLua/debugging/reload_scripts")
      else
        logMsg("[XAnimCopilot+] Zibo/LevelUp 737 detected late - use FlyWithLua > Reload all Lua script files")
      end
    elseif XACP_WAIT_N > 120 then
      XACP_WAIT_N = nil
      logMsg("[XAnimCopilot+] Zibo/LevelUp 737 not detected - module inactive")
    end
  end
  do_often("XACP_wait_for_zibo()")
  return
end

-- Every entry point from X-Plane (frame loop, commands, menu, window) runs protected: in
-- FlyWithLua an error that escapes stops ALL scripts until a manual reload
function XACP_safe(code, ...)
  local f = code
  if type(code) == "string" then
    local e
    f, e = loadstring(code)
    if not f then logMsg("[XAnimCopilot+] error: " .. tostring(e)) return end
  end
  local ok, err = pcall(f, ...)
  if not ok then
    XACP_ERR_N = (XACP_ERR_N or 0) + 1
    if XACP_ERR_N <= 50 then logMsg("[XAnimCopilot+] error (copilot kept running): " .. tostring(err)) end
  end
end

---------------------------------------------------------------------------
-- Preferences
---------------------------------------------------------------------------
local P = {
  enabled                 = true,
  skip_dup_fmod           = true,
  co_takeoff              = true,
  co_engine_fail          = true,
  co_10000                = true,
  co_1000_to_go           = true,
  co_nav_alive            = true,
  co_stabilized           = true,
  co_minimums             = true,
  co_minimums_final       = false,
  co_deviation            = true,
  co_rollout              = true,
  co_taxi_speed           = true,
  flow_after_landing_auto = true,
  xpdr_stby_after_landing = false,
  voice_cmds              = true,
  voice_confirm_flows     = true,
  voice_echo_filter       = true,
  lights_smart_toggle     = true,
  animate                 = true,
  auto_app_arm            = false,
  handle_xanim_phrases    = true,
  ma_alt_auto             = true,
  voice_autorecover       = true,
  gesture_recorder        = false,
  auto_flaps_up           = true,
  auto_altimeter          = true,
  -- push-to-talk: with a key / button bound in X-Plane, the copilot listens ONLY while it is held
  -- (it used to be "voice_ptt", off by default: the user had a key and was heard all the time)
  ptt_only                = true,
  voice_zira              = true,
  auto_flows              = true,
  apu_after_landing       = true,
  co_warnings             = true,
  cabin_calls             = true,
  co_jokes                = true,
  co_monitor              = true,
  co_tod                  = true,
  co_fuel_check           = true,
  auto_briefing           = true,
  vary_answers            = true,
  stream_mode             = false,
  ui_english              = true,                 -- interface in English (false: French)
  update_check            = true,                 -- a newer version on GitHub: shown on the bar, installed on a click
}

-- { option, French label, English label } (the interface language: option ui_english)
local PREF_ORDER = {
  { "ui_english",              "Interface en anglais (English interface)", "English interface (interface en anglais)" },
  { "enabled",                 "Copilote+ actif", "Copilot+ enabled" },
  { "skip_dup_fmod",           "Eviter les doublons avec la voix FO de l'avion", "Avoid duplicates with the aircraft's own FO voice" },
  { "co_takeoff",              "Decollage : thrust set / 80 kt / V1 / rotate / positive rate", "Takeoff: thrust set / 80 kt / V1 / rotate / positive rate" },
  { "co_engine_fail",          "Decollage : detection panne moteur", "Takeoff: engine failure detection" },
  { "co_10000",                "Passage 10 000 ft", "Ten thousand feet" },
  { "co_1000_to_go",           "1000 to go", "1000 to go" },
  { "co_nav_alive",            "Localizer / glideslope alive", "Localizer / glideslope alive" },
  { "co_stabilized",           "1000 ft : stabilized / not stabilized", "1000 ft: stabilized / not stabilized" },
  { "co_minimums",             "Approaching minimums", "Approaching minimums" },
  { "co_minimums_final",       "Minimums (souvent deja annonce par le GPWS)", "Minimums (often already called by the GPWS)" },
  { "co_deviation",            "Ecarts en finale : speed, sink rate, glideslope, localizer", "Final approach deviations: speed, sink rate, glideslope, localizer" },
  { "co_rollout",              "Roulement : speedbrakes, reversers, 60 kt, autobrake", "Rollout: speedbrakes, reversers, 60 kt, autobrake" },
  { "co_taxi_speed",           "Alerte vitesse de roulage > 30 kt", "Taxi speed warning above 30 kt" },
  { "flow_after_landing_auto", "Flow apres atterrissage automatique", "After landing flow, automatic" },
  { "xpdr_stby_after_landing", "Transpondeur STBY apres atterrissage", "Transponder STBY after landing" },
  { "voice_cmds",              "Commandes vocales (XSpeechRecog)", "Voice commands" },
  { "voice_confirm_flows",     "Flows a la voix : repeter la phrase pour confirmer", "Flows by voice: repeat the phrase to confirm" },
  { "voice_echo_filter",       "Ignorer ce qui est entendu pendant que le copilote parle", "Ignore what is heard while the copilot speaks" },
  { "lights_smart_toggle",     "Feux : si deja dans l'etat demande, inverser (ON/OFF mal entendu)", "Lights: already as asked -> toggle (ON/OFF misheard)" },
  { "animate",                 "Animer le copilote 3D (gestes XAnimCopilot)", "Animate the 3D copilot (gestures)" },
  { "auto_app_arm",            "Armer APP automatiquement a 'localizer alive'", "Arm APP automatically at 'localizer alive'" },
  { "handle_xanim_phrases",    "Moteur vocal unique : gerer aussi les phrases XAnimCopilot", "Single voice engine: also handle the XAnimCopilot phrases" },
  { "ma_alt_auto",             "Capture glide : afficher l'altitude de remise des gaz du FMC", "Glideslope capture: set the FMC missed approach altitude" },
  { "voice_autorecover",       "Relancer XSpeechRecog tout seul s'il perd le micro", "Restart XSpeechRecog by itself if it loses the microphone" },
  { "gesture_recorder",        "Enregistrer les gestes du copilote 3D (fichier _gestures.txt)", "Record the 3D copilot's gestures (_gestures.txt)" },
  { "auto_flaps_up",           "Copilote natif : rentree des volets sur les reperes de vitesse", "Native copilot: flaps retraction on the speed bugs" },
  { "auto_altimeter",          "Copilote natif : altimetres STD / QNH a la transition", "Native copilot: altimeters STD / QNH at the transition" },
  { "ptt_only",                "Push-to-talk : n'ecouter QUE touche tenue (si une touche / un bouton est regle dans X-Plane)",
                               "Push-to-talk: listen ONLY while the key is held (if a key / button is bound in X-Plane)" },
  { "voice_zira",              "Voix du copilote : Ryan (Piper), secours Zira", "Copilot voice: Ryan (Piper), Zira as fallback" },
  { "auto_flows",              "Procedures Boeing auto : after takeoff, 10 000 ft, approach, landing (gear down)", "Automatic Boeing procedures: after takeoff, 10 000 ft, approach, landing (gear down)" },
  { "apu_after_landing",       "After landing : demarrer l'APU", "After landing: start the APU" },
  { "co_warnings",             "Annonce des alarmes : master caution (systemes), feu, takeoff config, cabin altitude", "Warnings called: master caution (systems), fire, takeoff config, cabin altitude" },
  { "cabin_calls",             "Annonces cabine (seats for takeoff, prepare for landing, disarm doors)", "Cabin calls (seats for takeoff, prepare for landing, disarm doors)" },
  { "co_jokes",                "Croisiere : le copilote raconte une blague (anglais) quand tout est calme", "Cruise: the copilot tells a joke when all is quiet" },
  { "co_monitor",              "PM : surveille le captain (vitesse volets, train, autobrake, speedbrake, QNH)", "PM watches the captain (flap speed, gear, autobrake, speedbrake, QNH)" },
  { "co_tod",                  "Annonce 'approaching top of descent' (FMC)", "'Approaching top of descent' callout (FMC)" },
  { "co_fuel_check",           "Fuel check automatique toutes les 30 min (carburant a destination FMC)", "Fuel check every 30 min (FMC fuel at destination)" },
  { "auto_briefing",           "Briefings automatiques : depart (fin du before start), approche (fin du descent)", "Automatic briefings: departure (end of before start), approach (end of descent)" },
  { "vary_answers",            "Reponses variees (set / checked), plus naturel", "Varied answers (set / checked), more natural" },
  { "stream_mode",             "Mode stream : grands sous-titres (ordre compris + reponse du copilote)", "Stream mode: big subtitles (order understood + copilot's answer)" },
  { "update_check",            "Mises a jour : verifier sur internet au lancement (installation sur un clic)", "Updates: check online at start (installed on a click)" },
}
-- the interface text in the chosen language (the copilot's voice is always English, like a real cockpit)
function XACP_T(fr, en) if P.ui_english then return en or fr end return fr end

local PREF_FILE = SCRIPT_DIRECTORY .. "XAnimCopilot_Plus.ini"

local function load_prefs()
  local f = io.open(PREF_FILE, "r")
  if not f then return end
  for line in f:lines() do
    local k, v = line:match("^%s*([%w_]+)%s*=%s*(%w+)")
    if k and P[k] ~= nil then P[k] = (v == "true" or v == "1") end
  end
  f:close()
end

local function save_prefs()
  local f = io.open(PREF_FILE, "w")
  if not f then return end
  f:write("# XAnimCopilot+ preferences\n")
  for _, e in ipairs(PREF_ORDER) do
    f:write(e[1] .. "=" .. tostring(P[e[1]]) .. "\n")
  end
  f:close()
end

load_prefs()

---------------------------------------------------------------------------
-- Datarefs / commands helpers (everything is optional and checked)
---------------------------------------------------------------------------
local ref_cache, cmd_cache = {}, {}

local function ref(name)
  local t = ref_cache[name]
  if t == nil then
    if XPLMFindDataRef(name) ~= nil then t = dataref_table(name) else t = false end
    ref_cache[name] = t
  end
  return t or nil
end

local function g(name, idx)
  local t = ref(name)
  if t == nil then return nil end
  return t[idx or 0]
end

local function set_ref(name, value)
  local t = ref(name)
  if t == nil then return false end
  t[0] = value
  XACP_ACTIONS = (XACP_ACTIONS or 0) + 1
  return true
end

local function cmd_ok(name)
  local c = cmd_cache[name]
  if c == nil then
    c = XPLMFindCommand(name) ~= nil
    cmd_cache[name] = c
  end
  return c
end

XACP_ACTIONS = 0                 -- commands pressed / values written (a flow step that did something)
local function press(name)
  if cmd_ok(name) then command_once(name) XACP_ACTIONS = XACP_ACTIONS + 1 return true end
  return false
end

-- every line is also kept (with its time) for the end-of-flight report
XACP_LOGBUF = {}
local function log(msg)
  logMsg("[XAnimCopilot+] " .. msg)
  local b = XACP_LOGBUF
  b[#b + 1] = os.date("%H:%M:%S ") .. msg
  if #b > 4000 then table.remove(b, 1) end
end

---------------------------------------------------------------------------
-- Speech queue (avoids callouts talking over each other)
---------------------------------------------------------------------------
local queue, next_free = {}, 0
local spoken_hist = {}   -- { time, text } of what our copilot said (echo filter)
local xanim_talk_t = -1e9 -- last time XAnimCopilot's copilot was seen talking (lip-sync)
local ptt_active_t = -1e9 -- last time the push-to-talk key was held (the captain was speaking)

local function say(text)
  if text == nil or text == "" then return end
  if #queue >= 8 then table.remove(queue, 1) end
  queue[#queue + 1] = text
end

-- live state of the copilot's voice when the voice engine speaks (set by the Vosk section)
XACP_TTS_ACTIVE, XACP_SPEAKING, XACP_SPEAK_END, XACP_LAST_SENT = false, false, 0, -1e9

-- true while the copilot is speaking or about to (lip-sync, checklist answers)
local function copilot_busy(now)
  if XACP_TTS_ACTIVE then
    return #queue > 0 or XACP_SPEAKING or now - XACP_SPEAK_END < 0.3 or now - XACP_LAST_SENT < 1.0
  end
  return #queue > 0 or now < next_free + 0.2
end

-- What the voice really says. The Piper voice garbles a phrase that is too short when it starts
-- with these words (measured: synthesised, then read back by Whisper: "flaps" -> "But...", "fuel"
-- -> "Hill off", "gear up" -> "You're a..."): they get the few words a real crew would use.
-- Only the voice changes: the checklists, the logic and the logs keep the original words.
do                                                              -- (own block: the main chunk's 200 locals limit)
local SPOKEN_ALONE = { flaps = "flaps position", fuel = "fuel quantity", packs = "air conditioning packs" }
function XACP_spoken_form(t)
  local low = t:lower():gsub("^%s+", ""):gsub("[%.%s]+$", "")
  local nw = select(2, low:gsub("%S+", ""))
  if SPOKEN_ALONE[low] then return SPOKEN_ALONE[low] end
  local first, rest = low:match("^(%a+),%s*(.+)$")                       -- a checklist answer "flaps, up"
  if first and SPOKEN_ALONE[first] and nw <= 3 then return SPOKEN_ALONE[first] .. ", " .. rest end
  if nw == 2 and (low:match("^flaps %a+$") or low == "gear up" or low == "gear down") then
    return low .. ", selected"                                            -- the PM's lever callouts
  end
  return t
end
end

local function speech_tick(now)
  if #queue > 0 and now >= next_free then
    local t = XACP_spoken_form(table.remove(queue, 1))
    -- voice engine running: it speaks (Piper "Ryan") and mutes the mic meanwhile
    local handled = XACP_tts_out and XACP_tts_out(t)
    if handled == "wait" then                         -- engine restarting: keep the phrase, try again
      table.insert(queue, 1, t)
      next_free = now + 0.5
      return
    end
    if not handled then XPLMSpeakString(t) end
    XACP_LAST_SAID = { t = now, text = t }                -- (stream subtitles: what the F/O says)
    spoken_hist[#spoken_hist + 1] = { now, t:upper() }
    if #spoken_hist > 6 then table.remove(spoken_hist, 1) end
    local _, words = t:gsub("%S+", "")
    next_free = now + 0.7 + words * 0.38
    if handled then next_free, XACP_LAST_SENT = now + 0.05, now end   -- the engine queues and paces itself
  end
end

---------------------------------------------------------------------------
-- NATIVE COPILOT BODY (v2): when the XAnimCopilot plugin is not installed,
-- this module drives the copilot 3D model (objects/jdcopilot.obj, used with
-- the author's permission) itself: gestures, idle life, lip-sync, eyes, blink.
-- The timeline portions below were measured by the gesture survey (18/11/2026).
---------------------------------------------------------------------------
local XANIM_REF = "xanimcopilot/actions/"
-- native when the XAnimCopilot PLUGIN is absent (its commands do not exist).
-- The model datarefs are created at aircraft load by the xlua script
-- plugins/xlua/scripts/XAnimCopilot_Body (X-Plane binds an OBJ to its
-- datarefs while loading it: datarefs created later by FlyWithLua are ignored).
NATIVE = (XPLMFindCommand("XAnimCopilot/Actions/Checklist_Proc") == nil)
local XB = {}
if NATIVE then
  local missing = false
  for _, n in ipairs({ "xanim_counter", "xanim_eyeturn", "xanim_eyelid", "xanim_lipcount", "xanim_jawcount",
                       "xanim_glasses1", "xanim_glasses2", "xanim_copilotctrl", "xanim_nextflap" }) do
    if XPLMFindDataRef(XANIM_REF .. n) ~= nil then
      XB[n] = dataref_table(XANIM_REF .. n)
    else
      XB[n] = create_dataref_table(XANIM_REF .. n, "Float")   -- fallback: the model will not move
      missing = true
    end
    XB[n][0] = 0
  end
  if missing then
    log("native copilot: xlua script XAnimCopilot_Body missing - the 3D copilot cannot be animated")
  else
    log("native copilot: driving the 3D copilot through the aircraft datarefs")
  end
end

-- name = { start, hand-on-switch, end, duration s (0 = hold type) }
local GEST = {
  LANDING_ON = { 2285, 2305, 2324, 2.3 }, LANDING_OFF = { 2325, 2345, 2364, 2.1 },
  TAXI = { 2365, 2385, 2404, 3.0 },        SEATBELT = { 2405, 2425, 2444, 3.4 },
  ATAP = { 2445, 2465, 2484, 3.0 },        APU_START = { 2485, 2522, 2559, 4.5 },
  APU_BLEED = { 2560, 2585, 2609, 3.0 },   PACKS = { 2740, 2772, 2804, 3.2 },
  ALT_STD = { 2805, 2822, 2839, 2.2 },     BEACON = { 2840, 2860, 2879, 3.0 },
  POSITION = { 2880, 2897, 2914, 2.5 },    ENG_BLEEDS = { 2955, 2987, 3019, 3.0 },
  FO_FD = { 3130, 3145, 3159, 2.5 },       WING_AI = { 3160, 3180, 3199, 2.1 },
  ENG_AI = { 3200, 3220, 3239, 2.1 },      RECALL = { 3345, 3360, 3374, 2.3 },
  ISO = { 3375, 3400, 3424, 3.7 },         WIN_HEAT = { 3425, 3457, 3489, 4.6 },
  PROBE = { 3490, 3515, 3539, 3.7 },       HYD = { 3540, 3565, 3589, 3.8 },
  STARTERS = { 2240, 2262, 2284, 3.3 },    AUTOBRAKE = { 2050, 2072, 2094, 2.5 },
  CMD_A = { 2000, 2020, 2039, 2.2 },       FLAPS = { 4000, 4077, 4154, 2.7 },
  GLASSES = { 1210, 1250, 1289, 3.9 },
  -- not in the survey: placed from the model's timeline (XAnimCopilot action order + hand pauses)
  GEAR_UP = { 2095, 2124, 2164, 2.6 },     GEAR_DOWN = { 2165, 2224, 2239, 2.6 },
  ENG_LEVERS = { 2610, 2637, 2669, 3.0 },  ENG1_START = { 2670, 2689, 2704, 2.5 },
  ENG2_START = { 2705, 2724, 2739, 2.5 },  APU_OFF = { 2915, 2935, 2954, 2.5 },
  GENS = { 3020, 3047, 3074, 2.8 },        APU_GENS = { 3075, 3102, 3129, 2.8 },
  TOGA = { 3240, 3270, 3304, 3.0 },        FUEL = { 3305, 3325, 3344, 2.6 },
  PEDESTAL = { 3590, 3620, 3649, 3.0 },
  CHECKLIST = { 1090, 1150, 1209, 0, 1.3, 1.0 },  HDG = { 1030, 1045, 1059, 0 },   -- checklist: reach 1.3 s, back 1.0 s
  SPD = { 1060, 1075, 1089, 0 },           CRS = { 1430, 1445, 1459, 0 },
  ALT = { 1000, 1015, 1029, 0 },
  -- pressurization knobs (measured on the models): hand on the knob while it turns, back the same way
  LAND_ALT = { 1400, 1415, 1400, 0, 0.9, 0.9 },   FLT_ALT = { 2565, 2578, 2565, 0, 0.8, 0.8 },
}
-- Hand-on-control frames measured on the 3D models themselves (forward kinematics
-- of the copilot against the cockpit's click zones): the switch moves exactly when
-- the fingertip is on it.
-- BEGIN TOUCH (generated by dev_tools/add_clips_737.py - the author's gestures kept from gen_touch.py: do not edit by hand)
-- id = { clip start, frame where the fingertip is on the control, clip end }; "ID@G" a control in panel G's
-- sequence (the finger goes straight to the next one), "ID#G" / "ID" the same control alone, "ID~turn" a knob turned
local TOUCH = {
  FLT_ALT = { 2565, 2593, 2610 }, LAND_ALT = { 1400, 1415, 1430 }, LAND_L_ON = { 2285, 2305, 2325 },
  LAND_R_ON = { 2285, 2306, 2325 }, RET_L_ON = { 2285, 2303, 2325 }, RET_R_ON = { 2285, 2304, 2325 },
  LAND_L_OFF = { 2325, 2346, 2365 }, LAND_R_OFF = { 2325, 2347, 2365 }, RET_L_OFF = { 2325, 2340, 2365 },
  RET_R_OFF = { 2325, 2341, 2365 }, RWY_L = { 2365, 2381, 2405 }, RWY_R = { 2365, 2383, 2405 },
  TAXI = { 2365, 2384, 2405 }, GEAR_UP = { 2095, 2120, 2139 }, GEAR_DN = { 2196, 2225, 2240 },
  LEVER1 = { 2610, 2633, 2670 }, LEVER2 = { 2610, 2634, 2670 }, TOGA = { 3240, 3260, 3305 },
  MCP_SPD = { 2285, 2295, 2285 }, MCP_HDG = { 2915, 2926, 2915 }, MCP_ALT = { 1000, 1015, 1000 },
  MCP_CRS = { 1090, 1098, 1090 }, BARO_FO = { 2840, 2849, 2840 }, MINS_FO = { 3590, 3582, 3590 },
  RADIO = { 3591, 3609, 3649 }, ALT_HLD = { 11056, 11077, 11100 }, ["ALT_HLD#ALTHLD"] = { 11056, 11077, 11100 },
  APP = { 11002, 11023, 11046 }, ["APP#APP"] = { 11002, 11023, 11046 }, APU_BLEED = { 7276, 7299, 7322 },
  ["APU_BLEED#APUBLEED"] = { 7276, 7299, 7322 }, APU_GEN1 = { 8940, 8963, 8986 }, ["APU_GEN1#APUGENS"] = { 8940, 8963, 8986 },
  ["APU_GEN1@APUGENS"] = { 8869, 8892, 8930 }, APU_GEN2 = { 8996, 9019, 9042 }, ["APU_GEN2#APUGENS"] = { 8996, 9019, 9042 },
  ["APU_GEN2@APUGENS"] = { 8869, 8907, 8930 }, APU_REL = { 8550, 8581, 8608 }, APU_START = { 8550, 8577, 8608 },
  APU_SW = { 8550, 8573, 8608 }, ["APU_SW#APU"] = { 8550, 8573, 8608 }, APU_SW_OFF = { 8618, 8641, 8676 },
  ["APU_SW_OFF#APUOFF"] = { 8618, 8641, 8676 }, ["APU_SW_OFF~turn"] = { 8618, 8645, 8676 }, ["APU_SW_OFF~turn#APUOFF"] = { 8618, 8645, 8676 },
  ATTEND = { 10380, 10401, 10424 }, ["ATTEND#CHIME"] = { 10380, 10401, 10424 }, ATTEND2 = { 10434, 10455, 10478 },
  ["ATTEND2#CHIME"] = { 10434, 10455, 10478 }, ["ATTEND2@CHIME"] = { 10319, 10350, 10370 }, ["ATTEND@CHIME"] = { 10319, 10339, 10370 },
  AUTOBRAKE = { 10488, 10511, 10546 }, ["AUTOBRAKE#AB"] = { 10488, 10511, 10546 }, ["AUTOBRAKE~turn"] = { 10488, 10515, 10546 },
  ["AUTOBRAKE~turn#AB"] = { 10488, 10515, 10546 }, BEACON = { 7896, 7919, 7942 }, ["BEACON#BEACON"] = { 7896, 7919, 7942 },
  BLEED1 = { 7164, 7187, 7210 }, ["BLEED1#BLEEDS"] = { 7164, 7187, 7210 }, ["BLEED1@BLEEDS"] = { 7093, 7116, 7154 },
  BLEED2 = { 7220, 7243, 7266 }, ["BLEED2#BLEEDS"] = { 7220, 7243, 7266 }, ["BLEED2@BLEEDS"] = { 7093, 7131, 7154 },
  CMD_A = { 10624, 10645, 10668 }, ["CMD_A#CMDA"] = { 10624, 10645, 10668 }, DSPL_SRC = { 5407, 5430, 5453 },
  ["DSPL_SRC#SRC"] = { 5407, 5430, 5453 }, ["DSPL_SRC@SRC"] = { 5223, 5265, 5285 }, EMER_EXIT = { 5519, 5542, 5565 },
  ["EMER_EXIT#EMER"] = { 5519, 5542, 5565 }, ENG1_AI = { 6192, 6215, 6238 }, ["ENG1_AI#EAI"] = { 6192, 6215, 6238 },
  ["ENG1_AI@EAI"] = { 6121, 6144, 6182 }, ENG2_AI = { 6248, 6271, 6294 }, ["ENG2_AI#EAI"] = { 6248, 6271, 6294 },
  ["ENG2_AI@EAI"] = { 6121, 6159, 6182 }, ENG_HYD1 = { 6375, 6398, 6421 }, ["ENG_HYD1#HYDENG"] = { 6375, 6398, 6421 },
  ["ENG_HYD1@HYDENG"] = { 6304, 6327, 6365 }, ENG_HYD2 = { 6431, 6454, 6477 }, ["ENG_HYD2#HYDENG"] = { 6431, 6454, 6477 },
  ["ENG_HYD2@HYDENG"] = { 6304, 6342, 6365 }, FD_FO = { 10151, 10174, 10197 }, ["FD_FO#FD"] = { 10151, 10174, 10197 },
  FUEL_CTR1 = { 9269, 9292, 9315 }, ["FUEL_CTR1#FUEL6"] = { 9269, 9292, 9315 }, ["FUEL_CTR1#FUELCTR"] = { 9871, 9894, 9917 },
  ["FUEL_CTR1@FUEL6"] = { 9052, 9094, 9147 }, ["FUEL_CTR1@FUELCTR"] = { 9800, 9823, 9861 }, FUEL_CTR2 = { 9325, 9348, 9371 },
  ["FUEL_CTR2#FUEL6"] = { 9325, 9348, 9371 }, ["FUEL_CTR2#FUELCTR"] = { 9927, 9950, 9973 }, ["FUEL_CTR2@FUEL6"] = { 9052, 9105, 9147 },
  ["FUEL_CTR2@FUELCTR"] = { 9800, 9838, 9861 }, FUEL_LFT1 = { 9157, 9180, 9203 }, ["FUEL_LFT1#FUEL4"] = { 9576, 9599, 9622 },
  ["FUEL_LFT1#FUEL6"] = { 9157, 9180, 9203 }, ["FUEL_LFT1@FUEL4"] = { 9493, 9513, 9566 }, ["FUEL_LFT1@FUEL6"] = { 9052, 9072, 9147 },
  FUEL_LFT2 = { 9213, 9236, 9259 }, ["FUEL_LFT2#FUEL4"] = { 9632, 9655, 9678 }, ["FUEL_LFT2#FUEL6"] = { 9213, 9236, 9259 },
  ["FUEL_LFT2@FUEL4"] = { 9493, 9524, 9566 }, ["FUEL_LFT2@FUEL6"] = { 9052, 9083, 9147 }, FUEL_RGT1 = { 9437, 9460, 9483 },
  ["FUEL_RGT1#FUEL4"] = { 9744, 9767, 9790 }, ["FUEL_RGT1#FUEL6"] = { 9437, 9460, 9483 }, ["FUEL_RGT1@FUEL4"] = { 9493, 9546, 9566 },
  ["FUEL_RGT1@FUEL6"] = { 9052, 9127, 9147 }, FUEL_RGT2 = { 9381, 9404, 9427 }, ["FUEL_RGT2#FUEL4"] = { 9688, 9711, 9734 },
  ["FUEL_RGT2#FUEL6"] = { 9381, 9404, 9427 }, ["FUEL_RGT2@FUEL4"] = { 9493, 9535, 9566 }, ["FUEL_RGT2@FUEL6"] = { 9052, 9116, 9147 },
  GEN1 = { 8757, 8780, 8803 }, ["GEN1#GENS"] = { 8757, 8780, 8803 }, ["GEN1@GENS"] = { 8686, 8709, 8747 },
  GEN2 = { 8813, 8836, 8859 }, ["GEN2#GENS"] = { 8813, 8836, 8859 }, ["GEN2@GENS"] = { 8686, 8724, 8747 },
  HDG_SEL = { 10948, 10969, 10992 }, ["HDG_SEL#HDGSEL"] = { 10948, 10969, 10992 }, HYD1 = { 6558, 6581, 6604 },
  ["HYD1#HYDEL"] = { 6558, 6581, 6604 }, ["HYD1@HYDEL"] = { 6487, 6510, 6548 }, HYD2 = { 6614, 6637, 6660 },
  ["HYD2#HYDEL"] = { 6614, 6637, 6660 }, ["HYD2@HYDEL"] = { 6487, 6525, 6548 }, IRS_L = { 5087, 5110, 5145 },
  ["IRS_L#IRS"] = { 5087, 5110, 5145 }, ["IRS_L@IRS"] = { 5000, 5023, 5077 }, ["IRS_L~turn"] = { 5087, 5114, 5145 },
  ["IRS_L~turn#IRS"] = { 5087, 5114, 5145 }, ["IRS_L~turn@IRS"] = { 5000, 5027, 5077 }, IRS_R = { 5155, 5178, 5213 },
  ["IRS_R#IRS"] = { 5155, 5178, 5213 }, ["IRS_R@IRS"] = { 5000, 5046, 5077 }, ["IRS_R~turn"] = { 5155, 5182, 5213 },
  ["IRS_R~turn#IRS"] = { 5155, 5182, 5213 }, ["IRS_R~turn@IRS"] = { 5000, 5050, 5077 }, IRS_SRC = { 5351, 5374, 5397 },
  ["IRS_SRC#SRC"] = { 5351, 5374, 5397 }, ["IRS_SRC@SRC"] = { 5223, 5254, 5285 }, ISO = { 6798, 6821, 6844 },
  ["ISO#AIR"] = { 6798, 6821, 6844 }, ["ISO@AIR"] = { 6670, 6701, 6732 }, LNAV = { 10678, 10699, 10722 },
  ["LNAV#LNAV"] = { 10678, 10699, 10722 }, LOGO = { 7952, 7975, 7998 }, ["LOGO#LOGO"] = { 7952, 7975, 7998 },
  LT_LAND_L = { 7560, 7583, 7606 }, ["LT_LAND_L#LIGHTS"] = { 7560, 7583, 7606 }, ["LT_LAND_L@LIGHTS"] = { 7332, 7374, 7438 },
  LT_LAND_R = { 7616, 7639, 7662 }, ["LT_LAND_R#LIGHTS"] = { 7616, 7639, 7662 }, ["LT_LAND_R@LIGHTS"] = { 7332, 7385, 7438 },
  LT_RET_L = { 7448, 7471, 7494 }, ["LT_RET_L#LIGHTS"] = { 7448, 7471, 7494 }, ["LT_RET_L@LIGHTS"] = { 7332, 7352, 7438 },
  LT_RET_R = { 7504, 7527, 7550 }, ["LT_RET_R#LIGHTS"] = { 7504, 7527, 7550 }, ["LT_RET_R@LIGHTS"] = { 7332, 7363, 7438 },
  LT_RWY_L = { 7672, 7695, 7718 }, ["LT_RWY_L#LIGHTS"] = { 7672, 7695, 7718 }, ["LT_RWY_L@LIGHTS"] = { 7332, 7396, 7438 },
  LT_RWY_R = { 7728, 7751, 7774 }, ["LT_RWY_R#LIGHTS"] = { 7728, 7751, 7774 }, ["LT_RWY_R@LIGHTS"] = { 7332, 7407, 7438 },
  LT_TAXI = { 7784, 7807, 7830 }, ["LT_TAXI#LIGHTS"] = { 7784, 7807, 7830 }, ["LT_TAXI@LIGHTS"] = { 7332, 7418, 7438 },
  LVL_CHG = { 10894, 10915, 10938 }, ["LVL_CHG#LVLCHG"] = { 10894, 10915, 10938 }, NAV_SRC = { 5295, 5318, 5341 },
  ["NAV_SRC#SRC"] = { 5295, 5318, 5341 }, ["NAV_SRC@SRC"] = { 5223, 5243, 5285 }, NO_SMOKING = { 10039, 10062, 10085 },
  ["NO_SMOKING#NOSMOKE"] = { 10039, 10062, 10085 }, PACK_L = { 6742, 6765, 6788 }, ["PACK_L#AIR"] = { 6742, 6765, 6788 },
  ["PACK_L#PACKS"] = { 6981, 7004, 7027 }, ["PACK_L@AIR"] = { 6670, 6690, 6732 }, ["PACK_L@PACKS"] = { 6910, 6933, 6971 },
  PACK_R = { 6854, 6877, 6900 }, ["PACK_R#AIR"] = { 6854, 6877, 6900 }, ["PACK_R#PACKS"] = { 7037, 7060, 7083 },
  ["PACK_R@AIR"] = { 6670, 6712, 6732 }, ["PACK_R@PACKS"] = { 6910, 6948, 6971 }, POSITION = { 7840, 7863, 7886 },
  ["POSITION#POS"] = { 7840, 7863, 7886 }, PROBE_CAPT = { 5953, 5976, 5999 }, ["PROBE_CAPT#PROBE"] = { 5953, 5976, 5999 },
  ["PROBE_CAPT@PROBE"] = { 5882, 5905, 5943 }, PROBE_FO = { 6009, 6032, 6055 }, ["PROBE_FO#PROBE"] = { 6009, 6032, 6055 },
  ["PROBE_FO@PROBE"] = { 5882, 5920, 5943 }, RECALL = { 10095, 10118, 10141 }, ["RECALL#RECALL"] = { 10095, 10118, 10141 },
  SEATBELT = { 9983, 10006, 10029 }, ["SEATBELT#SEAT"] = { 9983, 10006, 10029 }, SPD_INTV = { 10786, 10807, 10830 },
  ["SPD_INTV#SPDINTV"] = { 10786, 10807, 10830 }, SPEEDBRAKE = { 11164, 11187, 11210 }, ["SPEEDBRAKE#SPDBRK"] = { 11164, 11187, 11210 },
  START1 = { 8278, 8301, 8336 }, ["START1#START"] = { 8278, 8301, 8336 }, ["START1@START"] = { 8191, 8214, 8268 },
  START1_GRD = { 8414, 8437, 8472 }, ["START1_GRD#GRD1"] = { 8414, 8437, 8472 }, ["START1_GRD~turn"] = { 8414, 8441, 8472 },
  ["START1_GRD~turn#GRD1"] = { 8414, 8441, 8472 }, ["START1~turn"] = { 8278, 8305, 8336 }, ["START1~turn#START"] = { 8278, 8305, 8336 },
  ["START1~turn@START"] = { 8191, 8218, 8268 }, START2 = { 8346, 8369, 8404 }, ["START2#START"] = { 8346, 8369, 8404 },
  ["START2@START"] = { 8191, 8237, 8268 }, START2_GRD = { 8482, 8505, 8540 }, ["START2_GRD#GRD2"] = { 8482, 8505, 8540 },
  ["START2_GRD~turn"] = { 8482, 8509, 8540 }, ["START2_GRD~turn#GRD2"] = { 8482, 8509, 8540 }, ["START2~turn"] = { 8346, 8373, 8404 },
  ["START2~turn#START"] = { 8346, 8373, 8404 }, ["START2~turn@START"] = { 8191, 8241, 8268 }, STD_FO = { 10263, 10286, 10309 },
  ["STD_FO#STD"] = { 10263, 10286, 10309 }, VNAV = { 10840, 10861, 10884 }, ["VNAV#VNAV"] = { 10840, 10861, 10884 },
  VORLOC = { 10732, 10753, 10776 }, ["VORLOC#VORLOC"] = { 10732, 10753, 10776 }, VS = { 11110, 11131, 11154 },
  ["VS#VS"] = { 11110, 11131, 11154 }, WHEAT_L_FWD = { 5714, 5737, 5760 }, ["WHEAT_L_FWD#WHEAT"] = { 5714, 5737, 5760 },
  ["WHEAT_L_FWD@WHEAT"] = { 5575, 5606, 5648 }, WHEAT_L_SIDE = { 5658, 5681, 5704 }, ["WHEAT_L_SIDE#WHEAT"] = { 5658, 5681, 5704 },
  ["WHEAT_L_SIDE@WHEAT"] = { 5575, 5595, 5648 }, WHEAT_R_FWD = { 5770, 5793, 5816 }, ["WHEAT_R_FWD#WHEAT"] = { 5770, 5793, 5816 },
  ["WHEAT_R_FWD@WHEAT"] = { 5575, 5617, 5648 }, WHEAT_R_SIDE = { 5826, 5849, 5872 }, ["WHEAT_R_SIDE#WHEAT"] = { 5826, 5849, 5872 },
  ["WHEAT_R_SIDE@WHEAT"] = { 5575, 5628, 5648 }, WHEEL_LT = { 8135, 8158, 8181 }, ["WHEEL_LT#WINGWHEEL"] = { 8135, 8158, 8181 },
  ["WHEEL_LT@WINGWHEEL"] = { 8008, 8046, 8069 }, WING_AI = { 6065, 6088, 6111 }, ["WING_AI#WAI"] = { 6065, 6088, 6111 },
  WING_LT = { 8079, 8102, 8125 }, ["WING_LT#WINGWHEEL"] = { 8079, 8102, 8125 }, ["WING_LT@WINGWHEEL"] = { 8008, 8031, 8069 },
  WXR_FO = { 10207, 10230, 10253 }, ["WXR_FO#WXR"] = { 10207, 10230, 10253 }, XPDR = { 10556, 10579, 10614 },
  ["XPDR#XPDR"] = { 10556, 10579, 10614 }, ["XPDR~turn"] = { 10556, 10583, 10614 }, ["XPDR~turn#XPDR"] = { 10556, 10583, 10614 },
  YAW_DAMPER = { 5463, 5486, 5509 }, ["YAW_DAMPER#YAW"] = { 5463, 5486, 5509 },
}
-- END TOUCH

local IDLE = { { 50, 60, 74 }, { 75, 90, 99 }, { 100, 115, 124 }, { 125, 135, 144 }, { 336, 350, 359 },
               { 375, 395, 419 }, { 420, 447, 469 }, { 470, 480, 489 }, { 490, 515, 539 }, { 540, 560, 579 },
               { 581, 595, 604 } }

local body = { cur = nil, queue = {}, idle_at = 0, blink_at = 0, blink_t = nil, lip_t = 0 }

-- play a gesture; returns a handle { mid = true at hand-on-switch, done = true at the end }
function gesture_play(name, hold_fn)
  local g0 = GEST[name]
  local t = (g0 == nil) and TOUCH[name]
  if t then   -- measured reach: hand on the control while hold_fn() is true (knobs), then back
    g0 = { t[1], t[2], t[3], 0, math.max(0.35, math.abs(t[2] - t[1]) / 20), math.max(0.35, math.abs(t[3] - t[2]) / 20) }
  end
  local h = { mid = false, done = false, p = 0 }
  if not NATIVE or not g0 or not P.animate then h.mid, h.done, h.p = true, true, 1 return h end
  body.queue[#body.queue + 1] = { g = g0, h = h, hold_fn = hold_fn, name = name }
  return h
end

-- play a custom path on the timeline: segs = { { from, to, seconds }, ... };
-- "mid" (the moment to act) is raised when segment mid_i starts
function gesture_play_path(segs, mid_i)
  local h = { mid = false, done = false, p = 0 }
  if not NATIVE or not P.animate then h.mid, h.done, h.p = true, true, 1 return h end
  body.queue[#body.queue + 1] = { segs = segs, mid_i = mid_i or 1, h = h }
  return h
end

-- The panels (add_clips_737.py): "ID@G" a control inside panel G's sequence - the finger goes straight
-- from one control to the NEXT one along the panel -, "ID#G" / "ID" the same control alone (the very same
-- poses: the hand passes from one to the other without a visible change), "ID~turn" a knob turned. So
-- the hand never goes over the other switches of a panel with the whole flat hand any more.
-- (the animation engine's names live in ANIM, and the helpers no flow uses today in LIB: the main chunk
-- is close to LuaJIT's limit of 200 local variables)
local ANIM = { seq = {} }
local LIB = {}
do
  local tmp = {}
  for k, t in pairs(TOUCH) do
    local id, gname = k:match("^([%w_]+)@(%w+)$")
    if id then tmp[gname] = tmp[gname] or {} tmp[gname][#tmp[gname] + 1] = { id = id, f = t[2] } end
  end
  for gname, list in pairs(tmp) do
    table.sort(list, function(a, b) return a.f < b.f end)
    local ids = {}
    for i, e in ipairs(list) do ids[i] = e.id end
    ANIM.seq[gname] = ids
  end
end
function ANIM.index(gname, id)
  for i, x in ipairs(ANIM.seq[gname] or {}) do if x == id then return i end end
end
-- the panel a list of controls is on: the shortest sequence holding them all (its order is the hand's)
function ANIM.panel(ids)
  local best
  for gname, seq in pairs(ANIM.seq) do
    local all = #ids > 0
    for _, id in ipairs(ids) do if not ANIM.index(gname, id) then all = false break end end
    if all and (not best or #seq < #ANIM.seq[best] or (#seq == #ANIM.seq[best] and gname < best)) then best = gname end
  end
  return best
end

-- path that puts the fingertip on each control in turn: { touch ids } (panel order)
-- returns segs and, for each id, the index of its "hand on the control" segment
ANIM.FPS, ANIM.HOLD = 20, 0.3
function ANIM.touch_path(ids, keep_fns, n)
  local segs, holds = {}, {}
  -- each gesture a little faster or slower than the last (a person never repeats one exactly)
  local speed = 0.88 + math.random() * 0.27
  local function go(a, b) segs[#segs + 1] = { a, b, math.min(1.1, math.max(0.18, math.abs(b - a) / ANIM.FPS * speed)) } end
  local function jump(a) segs[#segs + 1] = { a, a, 0 } end
  local cur = nil                         -- where the hand is: { mode = "seq" / "solo", grp, id, pos, clip, clip_end }
  local function leave()                  -- back to rest from where it is, never over another control
    if not cur then return end
    local s = cur.mode == "seq" and TOUCH[cur.id .. "#" .. cur.grp]
    if s then                             -- (the same pose in the control's own clip, then its way back)
      local tw = TOUCH[cur.id .. "~turn#" .. cur.grp]
      local from = (cur.turned and tw) and (tw[2] + 4) or s[2]
      jump(from) go(from, s[3])
    else
      go(cur.pos, cur.clip_end)
    end
    cur = nil
  end
  local list = {}
  for i = 1, n or #ids do if ids[i] and TOUCH[ids[i]] then list[#list + 1] = i end end   -- (holes: no gesture)
  for li, i in ipairs(list) do
    local id = ids[i]
    local t, tw
    if cur and cur.mode == "seq" and TOUCH[id .. "@" .. cur.grp]
       and ANIM.seq[cur.grp][(ANIM.index(cur.grp, cur.id) or -1) + 1] == id then
      t = TOUCH[id .. "@" .. cur.grp]                                  -- the next control of the panel: straight there
      go(cur.pos, t[2])
      cur.id, cur.turned = id, nil
      tw = TOUCH[id .. "~turn@" .. cur.grp]
    elseif cur and cur.mode == "solo" and TOUCH[id][1] == cur.clip and TOUCH[id][2] >= cur.pos then
      t = TOUCH[id]                                                    -- further on in the same clip (APU: OFF, START, ON)
      go(cur.pos, t[2])
      cur.id = id
    else
      leave()
      -- the panel whose sequence goes on FURTHEST with the next controls (the 4 fuel pumps: the 4-pump
      -- sequence, not the 6-pump one that would pass over the centre pumps); a tie: the shorter panel
      local grp, best = nil, 1
      for gname, seq in pairs(ANIM.seq) do
        local k = ANIM.index(gname, id)
        if k and TOUCH[id .. "#" .. gname] then
          local run = 1
          while list[li + run] and seq[k + run] == ids[list[li + run]] do run = run + 1 end
          if run > best or (run == best and grp and (#seq < #ANIM.seq[grp] or (#seq == #ANIM.seq[grp] and gname < grp))) then
            grp, best = gname, run
          end
        end
      end
      if grp then
        local s, q = TOUCH[id .. "#" .. grp], TOUCH[id .. "@" .. grp]
        jump(s[1]) go(s[1], s[2]) jump(q[2])                           -- in alone, on into the sequence
        cur, t = { mode = "seq", grp = grp, id = id }, q
        tw = TOUCH[id .. "~turn@" .. grp]
      else
        t = TOUCH[id]
        jump(t[1]) go(t[1], t[2])
        cur = { mode = "solo", id = id, clip = t[1], clip_end = t[3] }
        tw = TOUCH[id .. "~turn"]
        if tw and tw[1] ~= t[1] then tw = nil end
      end
    end
    cur.pos = t[2]
    if tw then                                                         -- a knob: the hand rolls on it
      go(t[2], tw[2]) go(tw[2], tw[2] + 4)
      cur.pos, cur.turned = tw[2] + 4, true
    end
    segs[#segs + 1] = { cur.pos, cur.pos, ANIM.HOLD, keep_fns and keep_fns[i], hold = true }
    holds[i] = #segs
  end
  leave()
  return segs, holds
end

function ANIM.body_set(v, eye)
  XB.xanim_counter[0] = v
  XB.xanim_eyeturn[0] = eye or v   -- the eyes: the same timeline as the hands
  body.pos = v
end
-- a person's movement starts and stops softly, never at constant speed
function ANIM.ease(p) return p * p * (3 - 2 * p) end

function ANIM.body_tick(now)
  if not NATIVE then return end
  local talking = XACP_TTS_ACTIVE and XACP_SPEAKING or (not XACP_TTS_ACTIVE and (#queue > 0 or now < next_free - 0.3))
  if talking then body.talk_t = now end
  local c = body.cur
  -- a real gesture interrupts an idle movement (or his look at the captain): his head and hand come back
  -- first, quickly, instead of jumping to rest; the checklist sheet held in hand is put down first (the
  -- gesture done, he takes it again)
  if c and c.idle and not c.back_to and #body.queue > 0 then
    c = { segs = { { body.pos or 0, c.g[3], 0.35 }, { 0, 0, 0 } }, si = 1, ts = now, mid_i = 99, back_to = true,
          h = { mid = false, done = false } }
    body.cur = c
  end
  if c and c.name == "CHECKLIST" and c.phase == "hold" and #body.queue > 0 and body.queue[1].name ~= "CHECKLIST" then
    body.queue[#body.queue + 1] = { g = c.g, h = c.h, hold_fn = c.hold_fn, name = c.name }
    c.h.mid = false
    c = { segs = { { c.g[2], c.g[3], 0.6 }, { 0, 0, 0 } }, si = 1, ts = now, mid_i = 99, back_to = true,
          h = { mid = false, done = false } }
    body.cur = c
  end
  if c == nil and #body.queue > 0 then
    local q = table.remove(body.queue, 1)
    c = { g = q.g, h = q.h, hold_fn = q.hold_fn, t0 = now, phase = "reach", name = q.name,
          segs = q.segs, mid_i = q.mid_i, si = 1, ts = now, speed = 0.9 + math.random() * 0.22 }
    body.cur = c
  end
  -- while he speaks he looks at the captain (the author's own head turn to the left, 75-90-99), and back
  -- when he is done - not on the takeoff / landing roll nor low on the approach (eyes on the instruments)
  if c == nil and talking and P.animate then
    local gs = (g("sim/flightmodel/position/groundspeed") or 0) * 1.943844
    local agl = (g("sim/flightmodel/position/y_agl") or 0) * 3.28084
    if (agl < 10 and gs < 30) or agl > 1500 then
      c = { g = { 75, 90, 99, 0, 0.45, 0.6 }, h = { mid = false, done = false }, t0 = now, phase = "reach",
            idle = true, talk = true }
      body.cur = c
    end
  end
  if c == nil and now > body.idle_at and P.animate then
    local i = IDLE[math.random(#IDLE)]
    c = { g = { i[1], i[2], i[3], 0 }, h = { mid = false, done = false }, t0 = now, phase = "reach", idle = true,
          hold_until = now + 0.6 + math.random() * 2.5 }
    body.cur = c
  end
  if c and c.segs then                                      -- custom path (flap lever, hand on a switch...)
    local sg = c.segs[c.si]
    local p = (sg[3] > 0) and math.min(1, (now - c.ts) / sg[3]) or 1
    -- the eyes lead the hand: on the control it goes to as soon as it starts for it (a saccade), the
    -- hand follows; going back to rest, they come with it
    local eye
    for k = c.si, #c.segs do
      if c.segs[k].hold then eye = c.segs[k][1] break end
    end
    ANIM.body_set(sg[1] + (sg[2] - sg[1]) * ANIM.ease(p), eye)
    c.h.p = (c.si - 1 + p) / #c.segs
    c.h.si = c.si                                           -- which segment the hand is on
    if c.si >= c.mid_i then c.h.mid = true end
    -- a segment can keep the hand on the control while it is being set (knob, several detents)
    local keep = p >= 1 and sg[4] and sg[4]() and (now - c.ts) < sg[3] + 6
    if p >= 1 and not keep then
      if c.si < #c.segs then c.si, c.ts = c.si + 1, now
      else c.h.done, c.h.p = true, 1 body.cur = nil ANIM.body_set(0) body.idle_at = now + 4 + math.random() * 8 end
    end
  elseif c then
    local S, H, E, dur = c.g[1], c.g[2], c.g[3], c.g[4]
    local sp = c.speed or 1
    if dur > 0 and not c.hold_fn then                       -- one-shot gesture
      local p = math.min(1, (now - c.t0) / (dur * sp))
      ANIM.body_set(S + (E - S) * ANIM.ease(p))
      c.h.p = p
      if p >= 0.5 then c.h.mid = true end
      if p >= 1 then c.h.done = true body.cur = nil ANIM.body_set(0) body.idle_at = now + 4 + math.random() * 8 end
    else                                                    -- reach / hold / return
      local reach = (c.g[5] or ((dur > 0) and dur * 0.5 or 0.7)) * sp
      local back = (c.g[6] or ((dur > 0) and dur * 0.5 or 0.7)) * sp
      if c.phase == "reach" then
        local p = math.min(1, (now - c.t0) / reach)
        ANIM.body_set(S + (H - S) * ANIM.ease(p), (not c.idle) and H or nil)        -- (his eyes there first)
        c.h.p = p * 0.5
        if p >= 1 then c.phase, c.t1 = "hold", now c.h.mid = true end
      elseif c.phase == "hold" then
        ANIM.body_set(H)
        c.h.p = 0.5
        local keep = (c.hold_fn and c.hold_fn()) or (c.hold_until and now < c.hold_until) or (now - c.t1 < 0.3)
                     or (c.talk and now - (body.talk_t or -99) < 0.8)
        if not keep or now - c.t1 > 900 then c.phase, c.t2 = "back", now end   -- checklist: held to the end
      else
        local p = math.min(1, (now - c.t2) / back)
        ANIM.body_set(H + (E - H) * ANIM.ease(p))
        c.h.p = 0.5 + p * 0.5
        if p >= 1 then c.h.done = true body.cur = nil ANIM.body_set(0)
          body.idle_at = now + (c.idle and (6 + math.random() * 10) or (4 + math.random() * 8)) end
      end
    end
  end
  -- blink every 3-7 s
  if now > body.blink_at then body.blink_t, body.blink_at = now, now + 3 + math.random() * 4 end
  if body.blink_t then
    local p = (now - body.blink_t) / 0.18
    if p >= 1 then XB.xanim_eyelid[0], body.blink_t = 0, nil else XB.xanim_eyelid[0] = 30 + 4 * p end
  end
  -- lip-sync while the copilot speaks (our text-to-speech)
  if talking then
    if now > body.lip_t then
      body.lip_t = now + 0.07 + math.random() * 0.08
      XB.xanim_jawcount[0] = 900 + math.random(0, 15)
      XB.xanim_lipcount[0] = 920 + math.random(0, 10)
    end
  else
    XB.xanim_jawcount[0], XB.xanim_lipcount[0] = 0, 0
  end
end

-- Aircraft FO voice (FMOD pack) active ?
local function fmod_fo_active()
  return P.skip_dup_fmod and g("laminar/b738/fmodpack/disable_fo_callout") == 0
end

---------------------------------------------------------------------------
-- Callout bookkeeping
---------------------------------------------------------------------------
local fired, last_said = {}, {}

local function once(key, text)
  if fired[key] then return false end
  fired[key] = true
  say(text)
  return true
end

local function every(key, now, cooldown, text)
  if last_said[key] and now - last_said[key] < cooldown then return end
  last_said[key] = now
  say(text)
end

local function reset_prefix(prefix)
  for k in pairs(fired) do
    if k:sub(1, #prefix) == prefix then fired[k] = nil end
  end
end

---------------------------------------------------------------------------
-- Flow engine
---------------------------------------------------------------------------
local flow = nil
local STEP_DELAY, RETRY_DELAY = 0.35, 0.5        -- pause after a step that did something

-- step: announce
-- a procedure's words wait while a checklist is being read (one voice at a time)
XACP_DEFER = {}
local function flow_say(text)
  if XACP_cl_active and XACP_cl_active() then XACP_DEFER[#XACP_DEFER + 1] = text else say(text) end
end
local function s_say(text)
  return function() flow_say(text) return true end
end

-- step: toggle switch "cmd" until dataref == target
local function s_toggle(refname, target, cmd)
  return function(F)
    local v = g(refname)
    if v == nil or not cmd_ok(cmd) then return true end
    if math.abs(v - target) < 0.01 then return true end
    F.tries = F.tries + 1
    if F.tries > 3 then log("could not set " .. refname) return true end
    press(cmd)
    return false
  end
end

-- step: absolute command, fired only if dataref differs from target
local function s_cmd_if(refname, target, cmd)
  return function(F)
    local v = g(refname)
    if v == nil or math.abs(v - target) < 0.01 then return true end
    F.tries = F.tries + 1
    if F.tries > 3 then return true end
    press(cmd)
    return false
  end
end

-- step: multi-position switch, learns which command moves it the right way
local function s_rotate(refname, target, cmd_inc, cmd_dec, max_tries)
  return function(F)
    local v = g(refname)
    if v == nil or (not cmd_ok(cmd_inc) and not cmd_ok(cmd_dec)) then return true end
    if math.abs(v - target) < 0.01 then return true end
    F.tries = F.tries + 1
    if F.tries > (max_tries or 8) then log("could not set " .. refname) return true end
    if F.last_v ~= nil and math.abs(v - target) >= math.abs(F.last_v - target) then
      F.swap = not F.swap
    end
    local want_inc = (v < target)
    if F.swap then want_inc = not want_inc end
    local cmd = want_inc and cmd_inc or cmd_dec
    if not cmd_ok(cmd) then cmd = want_inc and cmd_dec or cmd_inc end
    F.last_v = v
    press(cmd)
    return false
  end
end

-- step: press cmd until cond() is true
function LIB.s_until(cond, cmd, max_tries)
  return function(F)
    if not cmd_ok(cmd) then return true end
    local ok = cond()
    if ok == nil or ok then return true end
    F.tries = F.tries + 1
    if F.tries > (max_tries or 3) then return true end
    press(cmd)
    return false
  end
end

-- step: fire the first existing command of a list (idempotent "off" commands)
local function s_any(cmds)
  return function()
    for _, c in ipairs(cmds) do press(c) end
    return true
  end
end

-- step: abort flow when check() returns a message
local function s_guard(check)
  return function(F)
    local msg = check()
    if msg then say(msg) F.abort = true end
    return true
  end
end

-- step: press cmd until the dataref stops moving (switch at its end stop)
function LIB.s_saturate(refname, cmd, max_tries)
  return function(F)
    local v = g(refname)
    if v == nil or not cmd_ok(cmd) then return true end
    if F.last_v ~= nil and math.abs(v - F.last_v) < 0.01 then return true end
    F.tries = F.tries + 1
    if F.tries > (max_tries or 3) then return true end
    F.last_v = v
    press(cmd)
    return false
  end
end

function LIB.strobes_off_nav_on()
  local s, n = g("sim/cockpit2/switches/strobe_lights_on"), g("sim/cockpit2/switches/navigation_lights_on")
  if s == nil or n == nil then return nil end
  return s == 0 and n == 1
end

local pending = {}

local function start_flow(name, steps, queue_if_busy)
  if flow then
    if queue_if_busy and name ~= "voice" and name ~= "flaps" then
      if flow.name == name then return end                       -- the same procedure is already running
      for _, p in ipairs(pending) do if p[1] == name then return end end
    end
    if queue_if_busy then pending[#pending + 1] = { name, steps }
    else say("flow in progress, captain") end
    return
  end
  flow = { name = name, steps = steps, i = 1, t_next = 0, tries = 0 }
  log("flow start: " .. name)
end

function XACP_flow_busy() return flow ~= nil or #pending > 0 end
-- a real procedure is running (not a short voice task / flap or altimeter duty)
local QUICK = { voice = true, flaps = true, altimeters = true }
function XACP_flow_busy_main()
  if flow and not QUICK[flow.name] then return true end
  for _, p in ipairs(pending) do if not QUICK[p[1]] then return true end end
  return false
end

local function flow_tick(now)
 -- steps with nothing to do (switch already set, a callout) are passed at once: the copilot
 -- goes straight from one real action to the next
 for _ = 1, 25 do
  if flow == nil or now < flow.t_next then return end
  local st = flow.steps[flow.i]
  if st == nil or flow.abort then
    log("flow end: " .. flow.name)
    if not flow.abort then XACP_FLOWS_DONE = XACP_FLOWS_DONE or {} XACP_FLOWS_DONE[flow.name] = true end   -- (menu)
    flow = nil
    local nx = table.remove(pending, 1)
    if nx then flow = { name = nx[1], steps = nx[2], i = 1, t_next = now, tries = 0 } end
    return
  end
  local p0 = XACP_ACTIONS
  local done = st(flow)
  if done then
    local acted = (XACP_ACTIONS ~= p0) or flow.h ~= nil or (flow.extra or 0) > 0
    flow.i = flow.i + 1
    flow.t_next = now + (acted and (STEP_DELAY + (flow.extra or 0)) or 0)
    flow.tries, flow.last_v, flow.swap = 0, nil, false
    flow.t0, flow.v0, flow.presses, flow.fb, flow.seq_i, flow.extra = nil, nil, nil, nil, nil, nil
    flow.h, flow.fbdone, flow.clicks, flow.pressed, flow.v_before, flow.fl_t = nil, nil, nil, nil, nil, nil
    flow.todo, flow.ti, flow.fcur, flow.fast, flow.wait = nil, nil, nil, nil, nil
    flow.fn, flow.fdir, flow.fdone, flow.fsegs = nil, nil, nil, nil
    flow.dl, flow.w0, flow.tt, flow.apu, flow.apu_ok, flow.cover_open = nil, nil, nil, nil, nil, nil
    flow.apu_speed_t, flow.cover_shut = nil, nil
    if acted then return end
  else
    flow.t_next = now + (flow.fast and 0.05 or RETRY_DELAY)   -- panel gestures follow the hand closely
    return
  end
 end
end

---------------------------------------------------------------------------
-- Flow definitions (Boeing 737NG FO procedures, simplified)
---------------------------------------------------------------------------
local TS = "laminar/B738/toggle_switch/"

local function window_heat(target)
  local t = {}
  for _, w in ipairs({ "l_side", "l_fwd", "r_side", "r_fwd" }) do
    t[#t + 1] = s_toggle("laminar/B738/ice/window_heat_" .. w .. "_pos", target, TS .. "window_heat_" .. w)
  end
  return t
end

local function fuel_pumps(target, with_center)
  local t = {}
  local list = { "lft1", "lft2", "rgt1", "rgt2" }
  if with_center then list[#list + 1] = "ctr1" list[#list + 1] = "ctr2" end
  for _, p in ipairs(list) do
    t[#t + 1] = s_toggle("laminar/B738/fuel/fuel_tank_pos_" .. p, target, TS .. "fuel_pump_" .. p)
  end
  return t
end

local function concat(...)
  local out = {}
  for _, part in ipairs({ ... }) do
    if type(part) == "function" then out[#out + 1] = part
    else for _, s in ipairs(part) do out[#out + 1] = s end end
  end
  return out
end

-- Is the aircraft powered? The Level Up runs its own electrical system: X-Plane's bus_volts stays
-- up with the battery OFF (seen: a whole preflight flow done in a cold and dark cockpit). Its
-- battery bus and DC buses tell the truth (the aircraft uses batbus_status itself for "cold and
-- dark"; DC buses: ground power with the battery off). X-Plane's volts only for another aircraft.
local function need_power()
  local msg = "no electrical power, captain"
  local bb = g("laminar/B738/electric/batbus_status")
  if bb ~= nil then
    local d1 = g("laminar/B738/electric/dc_bus1_status") or 0
    local d2 = g("laminar/B738/electric/dc_bus2_status") or 0
    if bb <= 0 and d1 <= 0 and d2 <= 0 then return msg end
    return nil
  end
  local v = g("sim/cockpit2/electrical/bus_volts", 0)
  if v ~= nil and v < 20 then return msg end
  return nil
end

---------------------------------------------------------------------------
-- 3D copilot animation: use XAnimCopilot's own action commands (they move the
-- copilot's arm AND the switch). If the switch has not reached the wanted state
-- once the gesture is over, the step finishes with the direct aircraft command.
---------------------------------------------------------------------------
local XA = "XAnimCopilot/Actions/"
local ANIM_WAIT, ANIM_SETTLE = 8, 2.5

-- run several steps one after the other inside a single step
local function s_seq(steps)
  return function(F)
    F.seq_i = F.seq_i or 1
    while steps[F.seq_i] do
      if steps[F.seq_i](F) then
        F.seq_i = F.seq_i + 1
        F.tries, F.last_v, F.swap = 0, nil, false
      else
        return false
      end
    end
    return true
  end
end

-- XAnimCopilot action name -> native gesture (borrowed when the model has no exact one)
local XA_GEST = {
  Landing_Light_Toggle = "LANDING_ON", Taxi_Lights_Toggle = "TAXI", Position_Light_Toggle = "POSITION",
  AntiCollision_Light_Toggle = "BEACON", SeatBelt_Sign_Toggle = "SEATBELT", Probe_Heat_Toggle = "PROBE",
  Win_Heat_Toggle = "WIN_HEAT", Elec_Hyd_Pumps_Toggle = "HYD", Wings_AI_Toggle = "WING_AI",
  Engs_AI_Toggle = "ENG_AI", FO_FD_Toggle = "FO_FD", TCAS_Toggle = "PEDESTAL", Starters_Toggle = "STARTERS",
  Packs_Toggle = "PACKS", Ctrl_Pumps_Off = "FUEL", Landing_Gear_Toggle = "GEAR_DOWN",
}

-- native step: gesture, the switch is moved when the hand reaches it
local function s_gest(gkey, step, done_fn)
  return function(F)
    if not F.h then
      if done_fn and done_fn() then return true end
      F.h = gesture_play(gkey)
    end
    if F.h.mid and step and not F.fbdone then F.fbdone = step(F) end
    if F.h.done then
      if step and not F.fbdone then F.fbdone = step(F) return F.fbdone end
      return true
    end
    return false
  end
end

-- native copilot: give a gesture to a direct step (nearest gesture of the model)
local function nat(gkey, step, done_fn)
  if NATIVE then return s_gest(gkey, step, done_fn) end
  return step
end

-- native: ONE gesture for a whole panel (fuel pumps, window heat...): the switches
-- move one after the other while the hand sweeps them (30 % -> 75 % of the motion).
--   items = { { done_fn, step }, ... } ; switches already set are skipped
local function s_gest_multi(gkey, items)
  return function(F)
    if not F.h then
      local todo = {}
      for _, it in ipairs(items) do
        if not (it[1] and it[1]()) then todo[#todo + 1] = it end
      end
      if #todo == 0 then return true end
      F.todo, F.ti = todo, 1
      F.h = gesture_play(gkey)
      F.fast = true
    end
    local n = #F.todo
    local now = g("sim/time/total_running_time_sec") or 0
    while F.ti <= n and now >= (F.wait or 0) do
      local at = (n == 1) and 0.5 or (0.3 + 0.45 * (F.ti - 1) / (n - 1))
      if not F.h.done and (F.h.p or 0) < at then break end
      if F.todo[F.ti][2](F) then
        F.ti = F.ti + 1
        F.tries, F.last_v, F.swap = 0, nil, false
      else
        F.wait = now + 0.35          -- a knob / multi-position switch: one detent at a time
        break
      end
    end
    return F.h.done and F.ti > n
  end
end

-- native: the hand goes ON each control (frames measured on the models, TOUCH table) and
-- the control moves exactly then; it stays on a knob until all its detents are done.
--   items = { { done_fn, step, touch id }, ... } ; controls already set are skipped
local function s_touch(items)
  return function(F)
    local now = g("sim/time/total_running_time_sec") or 0
    if not F.tt then
      local todo = {}
      for _, it in ipairs(items) do
        if not (it[1] and it[1]()) then todo[#todo + 1] = it end
      end
      if #todo == 0 then return true end
      -- the order along their panel (add_clips_737.py's sequences: left to right), controls without a
      -- gesture first; not all on one panel: the order given
      local ids = {}
      for _, it in ipairs(todo) do if it[3] and TOUCH[it[3]] then ids[#ids + 1] = it[3] end end
      local pg = ANIM.panel(ids)
      local rank = {}
      for i, it in ipairs(todo) do
        rank[it] = (not (it[3] and TOUCH[it[3]])) and (i - 1000) or (pg and ANIM.index(pg, it[3])) or (1000 + i)
      end
      table.sort(todo, function(a, b) return rank[a] < rank[b] end)
      local T = { todo = todo, k = 1 }
      F.tt = T
      if NATIVE and P.animate then
        local ids, keeps = {}, {}
        for i, it in ipairs(todo) do
          ids[i] = it[3]
          keeps[i] = function() return T.k <= i end            -- hand stays until this control is set
        end
        local segs, holds = ANIM.touch_path(ids, keeps, #todo)
        if #segs > 0 then
          T.holds = holds
          F.h = gesture_play_path(segs, 1)
        end
      end
      F.fast = true
    end
    local T = F.tt
    while T.k <= #T.todo do
      local hold = T.holds and T.holds[T.k]
      if hold and F.h and not F.h.done and (F.h.si or 0) < hold then return false end   -- hand not there yet
      if now < (F.wait or 0) then return false end
      if T.todo[T.k][2](F) then
        T.k = T.k + 1
        F.tries, F.last_v, F.swap = 0, nil, false
      else
        F.wait = now + 0.35          -- a knob / multi-position switch: one detent at a time
        return false
      end
    end
    return F.h == nil or F.h.done
  end
end

function LIB.per_switch(gkey, items)
  return { s_gest_multi(gkey, items) }
end

-- native: multi-position switch, ONE gesture PER DETENT (OFF -> AUTO -> ON = 2 gestures)
function LIB.s_gest_rotary(gkey, refname, target, cmd_inc, cmd_dec, max_clicks)
  return function(F)
    F.clicks = F.clicks or 0
    if not F.h then
      local v = g(refname)
      if v == nil or math.abs(v - target) < 0.01 or F.clicks >= (max_clicks or 4) then return true end
      F.h, F.pressed, F.v_before = gesture_play(gkey), false, v
    end
    if F.h.mid and not F.pressed then
      local inc = (g(refname) or 0) < target
      if F.swap then inc = not inc end
      press(inc and cmd_inc or cmd_dec)
      F.pressed, F.clicks = true, F.clicks + 1
    end
    if F.h.done then
      local v = g(refname) or 0
      if math.abs(v - target) >= math.abs(F.v_before - target) then F.swap = not F.swap end   -- learn the direction
      F.h = nil
    end
    return false
  end
end

-- flaps: the number of detents is counted ONCE, then the lever is left to travel
-- (correcting it while it moves made it shake)
local function s_flaps(idx)
  return function(F)
    local lever = "laminar/B738/flt_ctrls/flap_lever"
    local v = g(lever)
    if v == nil then return true end
    local now = g("sim/time/total_running_time_sec") or 0
    if not F.fl_t then
      local n = idx - math.floor(v * 8 + 0.5)
      for _ = 1, math.abs(n) do press(n > 0 and "sim/flight_controls/flaps_down" or "sim/flight_controls/flaps_up") end
      F.fl_t = now
      return n == 0
    end
    return math.abs(v - idx / 8) < 0.02 or now - F.fl_t > 8
  end
end

-- BEGIN FLAPCLIP (generated by dev_tools/add_clips.py: do not edit by hand)
-- hand on the flap lever: app[k] = { rest frame, frame on the lever at detent k }, sweep[k] = same pose
local FLAPCLIP = { app = { { 3660, 3675 }, { 3676, 3691 }, { 3692, 3707 }, { 3708, 3723 }, { 3724, 3739 }, { 3740, 3755 }, { 3756, 3771 }, { 3772, 3787 }, { 3788, 3803 } },
                   sweep = { 3810, 3817, 3824, 3831, 3838, 3845, 3852, 3859, 3866 } }
-- END FLAPCLIP

-- native flaps: the hand follows the lever ONLY from the current detent to the new one
-- (the model's flap clip sweeps every detent: playing it whole made the hand shake).
-- Hand position on the lever path: 4010 + 5 x detent index (UP = 0 ... 40 = 8)
local function s_flaps_hand(idx)
  return function(F)
    local v = g("laminar/B738/flt_ctrls/flap_lever")
    if v == nil then return true end
    if not F.h then
      local cur = math.floor(v * 8 + 0.5)
      if cur == idx then return true end
      local dir = (idx > cur) and 1 or -1
      -- clips made for this lever (FLAPCLIP, add_clips.py): the hand goes straight to the lever at
      -- the current detent, follows it detent by detent, and comes back from the new detent
      local A, SW = FLAPCLIP.app, FLAPCLIP.sweep
      local segs = { { A[cur + 1][1], A[cur + 1][2], 0.8 },               -- hand to the lever (current detent)
                     { SW[cur + 1], SW[cur + 1], 0.2 } }                    -- grips it (same pose)
      for k = cur, idx - dir, dir do segs[#segs + 1] = { SW[k + 1], SW[k + 1 + dir], 0.45 } end   -- one detent at a time
      segs[#segs + 1] = { SW[idx + 1], SW[idx + 1], 0.25 }                  -- in the detent
      segs[#segs + 1] = { A[idx + 1][2], A[idx + 1][1], 0.8 }               -- hand back (same pose -> rest)
      F.fn, F.fdir, F.fdone, F.fsegs = math.abs(idx - cur), dir, 0, #segs
      F.h = gesture_play_path(segs, 2)
    end
    -- the lever is moved one detent at a time, when the hand starts that detent (segment 3, 4...)
    while F.fdone < F.fn and (F.h.done or (F.h.si or 0) >= 3 + F.fdone) do
      press(F.fdir > 0 and "sim/flight_controls/flaps_down" or "sim/flight_controls/flaps_up")
      F.fdone = F.fdone + 1
    end
    if F.fdone < F.fn then F.fast = true end
    return F.h.done and F.fdone >= F.fn
  end
end
local function s_anim(xcmd, done_fn, fallback, max_presses, val_fn)
  if NATIVE then return s_gest(XA_GEST[xcmd] or "PROBE", fallback, done_fn) end
  return function(F)
    if F.fb then return F.fb(F) end
    local ok = done_fn()
    if ok then return true end
    local now = g("sim/time/total_running_time_sec") or 0
    local can_anim = ok ~= nil and P.animate and cmd_ok(XA .. xcmd)
    if can_anim and F.t0 ~= nil and now - F.t0 < ANIM_WAIT and (val_fn == nil or val_fn() == F.v0) then
      return false                         -- gesture in progress
    end
    F.presses = (F.presses or 0) + 1
    if not can_anim or F.presses > (max_presses or 1) then
      if fallback == nil then return true end
      if can_anim then log("gesture did not complete (" .. xcmd .. "), direct command") end
      F.fb, F.tries = fallback, 0
      return fallback(F)
    end
    F.t0, F.v0 = now, val_fn and val_fn() or nil
    F.extra = ANIM_SETTLE                  -- let the arm come back before the next step
    press(XA .. xcmd)
    return false
  end
end

local function is_val(ref, target)
  return function() local v = g(ref) if v == nil then return nil end return math.abs(v - target) < 0.01 end
end
local function is_on(ref, want)
  return function() local v = g(ref) if v == nil then return nil end return (v > 0.5) == want end
end
local function all_of(list)
  return function()
    for _, f in ipairs(list) do
      local r = f()
      if r == nil then return nil end
      if not r then return false end
    end
    return true
  end
end

local SW = "laminar/B738/switch/"

-- a 2-position switch set to t: its command if it has one, else the switch value written
-- (the runway turnoff switches of this cockpit only take a written value)
local function sw_set(ref_, t, cmd)
  return function(F)
    local v = g(ref_)
    if v == nil or math.abs(v - t) < 0.01 then return true end
    if cmd and cmd_ok(cmd) and F.tries < 2 then F.tries = F.tries + 1 press(cmd) return false end
    set_ref(ref_, t)
    return true
  end
end

-- landing light panel, left to right: belly (retractable: RETRACT / EXTEND / ON, only without the
-- LED lights option), wingroot, runway turnoff. The finger on each switch in turn.
local function A_landing(on, with_rwy, without_land)
  local t, st = on and 1 or 0, on and "on" or "off"
  local items = {}
  if not without_land then
    if (g("laminar/B738/led_lights") or 0) < 0.5 then          -- 4 landing light switches
      for _, sd in ipairs({ "left", "right" }) do
        local r = SW .. "land_lights_ret_" .. sd .. "_pos"
        items[#items + 1] = { is_val(r, on and 2 or 0), s_rotate(r, on and 2 or 0, SW .. "land_lights_ret_" .. sd .. "_dn",
          SW .. "land_lights_ret_" .. sd .. "_up", 4), "LT_RET_" .. sd:sub(1, 1):upper() }
      end
    end
    items[#items + 1] = { is_val(SW .. "land_lights_left_pos", t), sw_set(SW .. "land_lights_left_pos", t, SW .. "land_lights_left_" .. st), "LT_LAND_L" }
    items[#items + 1] = { is_val(SW .. "land_lights_right_pos", t), sw_set(SW .. "land_lights_right_pos", t, SW .. "land_lights_right_" .. st), "LT_LAND_R" }
  end
  if with_rwy then
    items[#items + 1] = { is_val(TS .. "rwy_light_left", t), sw_set(TS .. "rwy_light_left", t), "LT_RWY_L" }
    items[#items + 1] = { is_val(TS .. "rwy_light_right", t), sw_set(TS .. "rwy_light_right", t), "LT_RWY_R" }
  end
  return { s_touch(items) }
end

-- taxi light: OFF (0) / ON (2) with its toggle command, else the value written
local function A_taxi(on)
  local r, t = TS .. "taxi_light_brightness_pos", on and 2 or 0
  local st = function(F)
    local v = g(r)
    if v == nil or math.abs(v - t) < 0.01 then return true end
    if F.tries < 3 and cmd_ok(TS .. "taxi_light_brigh_toggle") then F.tries = F.tries + 1 press(TS .. "taxi_light_brigh_toggle") return false end
    set_ref(r, t)
    return true
  end
  return s_touch({ { is_val(r, t), st, "LT_TAXI" } })
end

local function A_strobe(on)
  local done = function()
    local s, n = g("sim/cockpit2/switches/strobe_lights_on"), g("sim/cockpit2/switches/navigation_lights_on")
    if s == nil or n == nil then return nil end
    if on then return s == 1 end
    return s == 0 and n == 1
  end
  if NATIVE then return s_touch({ { done, s_any({ TS .. (on and "position_light_strobe" or "position_light_steady") }), "POSITION" } }) end
  return s_anim("Position_Light_Toggle", done, s_any({ TS .. (on and "position_light_strobe" or "position_light_steady") }),
    2, function() return g(TS .. "position_light_pos") end)
end

local function A_beacon(on)
  if NATIVE then return s_touch({ { is_on("sim/cockpit2/switches/beacon_on", on),
    s_toggle("sim/cockpit2/switches/beacon_on", on and 1 or 0, "sim/lights/beacon_lights_toggle"), "BEACON" } }) end
  return s_anim("AntiCollision_Light_Toggle", is_on("sim/cockpit2/switches/beacon_on", on),
    s_toggle("sim/cockpit2/switches/beacon_on", on and 1 or 0, "sim/lights/beacon_lights_toggle"))
end

local function A_seatbelt(target)
  if NATIVE then   -- one flick per position (OFF -> AUTO -> ON), the finger stays on the switch
    return s_touch({ { is_val(TS .. "seatbelt_sign_pos", target),
      s_rotate(TS .. "seatbelt_sign_pos", target, TS .. "seatbelt_sign_up", TS .. "seatbelt_sign_dn", 4), "SEATBELT" } })
  end
  local direct = s_rotate(TS .. "seatbelt_sign_pos", target, TS .. "seatbelt_sign_up", TS .. "seatbelt_sign_dn", 4)
  if target == 0 then return nat("SEATBELT", direct) end   -- XAnimCopilot's toggle never goes back to OFF
  return s_anim("SeatBelt_Sign_Toggle", is_val(TS .. "seatbelt_sign_pos", target), direct, 2,
    function() return g(TS .. "seatbelt_sign_pos") end)
end

local function A_probes(on)
  local t = on and 1 or 0
  if NATIVE then return { s_touch({
    { is_on(TS .. "capt_probes_pos", on), s_toggle(TS .. "capt_probes_pos", t, TS .. "capt_probes_pos"), "PROBE_CAPT" },
    { is_on(TS .. "fo_probes_pos", on), s_toggle(TS .. "fo_probes_pos", t, TS .. "fo_probes_pos"), "PROBE_FO" } }) } end
  return s_anim("Probe_Heat_Toggle", all_of({ is_on(TS .. "capt_probes_pos", on), is_on(TS .. "fo_probes_pos", on) }),
    s_seq({ s_toggle(TS .. "capt_probes_pos", t, TS .. "capt_probes_pos"), s_toggle(TS .. "fo_probes_pos", t, TS .. "fo_probes_pos") }))
end

local function A_window(on)
  if NATIVE then
    local items = {}
    for _, w in ipairs({ "l_side", "l_fwd", "r_fwd", "r_side" }) do         -- (left to right on the panel)
      local r = "laminar/B738/ice/window_heat_" .. w .. "_pos"
      items[#items + 1] = { is_on(r, on), s_toggle(r, on and 1 or 0, TS .. "window_heat_" .. w), "WHEAT_" .. w:upper() }
    end
    return { s_touch(items) }
  end
  local checks = {}
  for _, w in ipairs({ "l_side", "l_fwd", "r_side", "r_fwd" }) do checks[#checks + 1] = is_on("laminar/B738/ice/window_heat_" .. w .. "_pos", on) end
  return s_anim("Win_Heat_Toggle", all_of(checks), s_seq(window_heat(on and 1 or 0)))
end

local function A_hyd(on)
  local t = on and 1 or 0
  if NATIVE then return { s_touch({
    { is_on(TS .. "electric_hydro_pumps1_pos", on), s_toggle(TS .. "electric_hydro_pumps1_pos", t, TS .. "electric_hydro_pumps1"), "HYD1" },
    { is_on(TS .. "electric_hydro_pumps2_pos", on), s_toggle(TS .. "electric_hydro_pumps2_pos", t, TS .. "electric_hydro_pumps2"), "HYD2" } }) } end
  return s_anim("Elec_Hyd_Pumps_Toggle",
    all_of({ is_on(TS .. "electric_hydro_pumps1_pos", on), is_on(TS .. "electric_hydro_pumps2_pos", on) }),
    s_seq({ s_toggle(TS .. "electric_hydro_pumps1_pos", t, TS .. "electric_hydro_pumps1"),
            s_toggle(TS .. "electric_hydro_pumps2_pos", t, TS .. "electric_hydro_pumps2") }))
end

local function A_wing_ai(on)
  if NATIVE then return s_touch({ { is_on("laminar/B738/ice/wing_heat_pos", on),
    s_toggle("laminar/B738/ice/wing_heat_pos", on and 1 or 0, TS .. "wing_heat"), "WING_AI" } }) end
  return s_anim("Wings_AI_Toggle", is_on("laminar/B738/ice/wing_heat_pos", on),
    s_toggle("laminar/B738/ice/wing_heat_pos", on and 1 or 0, TS .. "wing_heat"))
end

local function A_eng_ai(on)
  local t = on and 1 or 0
  if NATIVE then return { s_touch({
    { is_on("laminar/B738/ice/eng1_heat_pos", on), s_toggle("laminar/B738/ice/eng1_heat_pos", t, TS .. "eng1_heat"), "ENG1_AI" },
    { is_on("laminar/B738/ice/eng2_heat_pos", on), s_toggle("laminar/B738/ice/eng2_heat_pos", t, TS .. "eng2_heat"), "ENG2_AI" } }) } end
  return s_anim("Engs_AI_Toggle", all_of({ is_on("laminar/B738/ice/eng1_heat_pos", on), is_on("laminar/B738/ice/eng2_heat_pos", on) }),
    s_seq({ s_toggle("laminar/B738/ice/eng1_heat_pos", t, TS .. "eng1_heat"), s_toggle("laminar/B738/ice/eng2_heat_pos", t, TS .. "eng2_heat") }))
end

local function A_fd(on)
  local t = on and 1 or 0
  -- switch positions live in laminar/B738/autopilot/flight_director(_fo)_pos on this aircraft
  if NATIVE then return { s_touch({
    { is_on("laminar/B738/autopilot/flight_director_pos", on), s_toggle("laminar/B738/autopilot/flight_director_pos", t, "laminar/B738/autopilot/flight_director_toggle") },
    { is_on("laminar/B738/autopilot/flight_director_fo_pos", on), s_toggle("laminar/B738/autopilot/flight_director_fo_pos", t, "laminar/B738/autopilot/flight_director_fo_toggle"), "FD_FO" } }) } end
  return {
    s_toggle("laminar/B738/autopilot/flight_director_pos", t, "laminar/B738/autopilot/flight_director_toggle"),   -- captain side
    s_anim("FO_FD_Toggle", is_on("laminar/B738/autopilot/flight_director_fo_pos", on),
      s_toggle("laminar/B738/autopilot/flight_director_fo_pos", t, "laminar/B738/autopilot/flight_director_fo_toggle")),
  }
end

local function A_tcas(target)   -- 1 = STBY, 5 = TA/RA
  if NATIVE then return s_touch({ { is_val("laminar/B738/knob/transponder_pos", target),
    s_rotate("laminar/B738/knob/transponder_pos", target, "laminar/B738/knob/transponder_mode_up", "laminar/B738/knob/transponder_mode_dn", 7), "XPDR" } }) end
  return s_anim("TCAS_Toggle", is_val("laminar/B738/knob/transponder_pos", target),
    s_rotate("laminar/B738/knob/transponder_pos", target, "laminar/B738/knob/transponder_mode_up", "laminar/B738/knob/transponder_mode_dn", 7))
end

function LIB.A_starters_off()
  if NATIVE then return { s_touch({
    { is_val("laminar/B738/engine/starter1_pos", 1), s_cmd_if("laminar/B738/engine/starter1_pos", 1, "laminar/B738/rotary/eng1_start_off"), "START1" },
    { is_val("laminar/B738/engine/starter2_pos", 1), s_cmd_if("laminar/B738/engine/starter2_pos", 1, "laminar/B738/rotary/eng2_start_off"), "START2" } }) } end
  return s_anim("Starters_Toggle", all_of({ is_val("laminar/B738/engine/starter1_pos", 1), is_val("laminar/B738/engine/starter2_pos", 1) }),
    s_seq({ s_cmd_if("laminar/B738/engine/starter1_pos", 1, "laminar/B738/rotary/eng1_start_off"),
            s_cmd_if("laminar/B738/engine/starter2_pos", 1, "laminar/B738/rotary/eng2_start_off") }))
end

local function A_packs(target)
  if NATIVE then return { s_touch({
    { is_val("laminar/B738/air/l_pack_pos", target), s_rotate("laminar/B738/air/l_pack_pos", target, TS .. "l_pack_up", TS .. "l_pack_dn", 4), "PACK_L" },
    { is_val("laminar/B738/air/r_pack_pos", target), s_rotate("laminar/B738/air/r_pack_pos", target, TS .. "r_pack_up", TS .. "r_pack_dn", 4), "PACK_R" } }) } end
  return s_anim("Packs_Toggle", all_of({ is_val("laminar/B738/air/l_pack_pos", target), is_val("laminar/B738/air/r_pack_pos", target) }),
    s_seq({ s_rotate("laminar/B738/air/l_pack_pos", target, TS .. "l_pack_up", TS .. "l_pack_dn", 4),
            s_rotate("laminar/B738/air/r_pack_pos", target, TS .. "r_pack_up", TS .. "r_pack_dn", 4) }))
end

local function A_center_pumps_off()
  if NATIVE then return { s_touch({
    { is_val("laminar/B738/fuel/fuel_tank_pos_ctr1", 0), s_toggle("laminar/B738/fuel/fuel_tank_pos_ctr1", 0, TS .. "fuel_pump_ctr1"), "FUEL_CTR1" },
    { is_val("laminar/B738/fuel/fuel_tank_pos_ctr2", 0), s_toggle("laminar/B738/fuel/fuel_tank_pos_ctr2", 0, TS .. "fuel_pump_ctr2"), "FUEL_CTR2" } }) } end
  return s_anim("Ctrl_Pumps_Off", all_of({ is_val("laminar/B738/fuel/fuel_tank_pos_ctr1", 0), is_val("laminar/B738/fuel/fuel_tank_pos_ctr2", 0) }),
    s_seq({ s_toggle("laminar/B738/fuel/fuel_tank_pos_ctr1", 0, TS .. "fuel_pump_ctr1"),
            s_toggle("laminar/B738/fuel/fuel_tank_pos_ctr2", 0, TS .. "fuel_pump_ctr2") }))
end

-- APU switch: OFF -> ON, then held on START (spring loaded) ~1.6 s and released, finger on it
local function A_apu(start)
  local r = "laminar/B738/spring_toggle_switch/APU_start_pos"
  local dn, up = r .. "_dn", r .. "_up"
  if not start then
    local st = function(F)
      if (g(r) or 0) > 0.5 and F.tries < 4 then F.tries = F.tries + 1 press(up) return false end
      return true
    end
    if NATIVE then return s_touch({ { function() return (g(r) or 0) < 0.5 end, st, "APU_SW_OFF" } }) end
    return st
  end
  -- the original motion: finger on the switch at OFF, pushed down to START, then the switch
  -- springs back to ON under the finger -> three steps on those three frames
  local function now_t() return g("sim/time/total_running_time_sec") or 0 end
  local to_on = function(F)                                                -- OFF -> ON
    if g(r) == nil then press(dn) press(dn) return true end
    if g(r) < 0.5 and F.tries < 4 then F.tries = F.tries + 1 press(dn) return false end
    return true
  end
  local to_start = function(F)                                             -- ON -> START, held
    if g(r) == nil or not cmd_ok(dn) then return true end
    if not F.apu then
      command_begin(dn)
      XACP_HELD_CMD = dn                                                   -- released even if the flow dies
      F.apu = { t = now_t() }
    end
    if now_t() - F.apu.t < 1.0 then return false end
    -- released while the finger is still there: the switch springs back to ON under the finger
    if XACP_HELD_CMD == dn then command_end(dn) XACP_HELD_CMD = nil end
    return true
  end
  local release = function()                                               -- back to ON
    if XACP_HELD_CMD == dn then command_end(dn) XACP_HELD_CMD = nil end
    return true
  end
  -- (already at ON: no stop at OFF for nothing, his hand goes straight on to turn it to START)
  local at_on = function() return (g(r) or 0) >= 0.5 end
  if NATIVE then return s_touch({ { at_on, to_on, "APU_SW" }, { nil, to_start, "APU_START" }, { nil, release, "APU_REL" } }) end
  return s_seq({ to_on, to_start, release })
end

local function wx_off()
  local st = s_toggle("laminar/B738/EFIS/EFIS_wx_on", 0, "laminar/B738/EFIS_control/capt/push_button/wxr_press")
  local done = function() return g("laminar/B738/EFIS/EFIS_wx_on") == 0 end
  if NATIVE then return s_touch({ { done, st, "WXR_FO" } }) end
  return st
end

-- fuel pumps / IRS: per switch gestures in native mode, direct otherwise
local function fuel_pumps_g(target, with_center)
  if not NATIVE then return s_seq(fuel_pumps(target, with_center)) end
  local items = {}
  -- along the fuel panel: the left pumps, the centre ones (above), the right ones
  local list = with_center and { "lft1", "lft2", "ctr1", "ctr2", "rgt2", "rgt1" } or { "lft1", "lft2", "rgt2", "rgt1" }
  for _, p in ipairs(list) do
    local r = "laminar/B738/fuel/fuel_tank_pos_" .. p
    items[#items + 1] = { is_on(r, target == 1), s_toggle(r, target, TS .. "fuel_pump_" .. p), "FUEL_" .. p:upper() }
  end
  return { s_touch(items) }
end

function LIB.irs_step(side, target)      -- side "L" / "R"
  local r = TS .. ((side == "L") and "irs_left" or "irs_right")
  if NATIVE then return s_touch({ { is_val(r, target),
    s_rotate(r, target, TS .. "irs_" .. side .. "_right", TS .. "irs_" .. side .. "_left"), "IRS_" .. side } }) end
  return s_rotate(r, target, TS .. "irs_" .. side .. "_right", TS .. "irs_" .. side .. "_left")
end

-- The procedures themselves (Boeing 737NG FCOM order) are built further down,
-- in the "BOEING NORMAL PROCEDURES" block: FLOWS / FLOW_GUARD are filled there.
local FLOWS, FLOW_GUARD = {}, {}

-- Safety guards: a flow is refused outside its phase, whatever triggered it
-- (voice misrecognition, key, button).
local function on_ground() return g("sim/flightmodel/failures/onground_any") == 1 end
local function engines_off()
  local a = g("sim/cockpit2/engine/indicators/N1_percent", 0) or 0
  local b = g("sim/cockpit2/engine/indicators/N1_percent", 1) or 0
  return math.max(a, b) < 15
end
local function pbrake_set() return (g("sim/flightmodel/controls/parkbrake") or g("sim/cockpit2/controls/parking_brake_ratio") or 0) > 0.5 end

local function guard_ground()
  if not on_ground() then return "unable, we are airborne" end
end

-- auto = started by the copilot himself (queued behind a running flow, silent refusal)
function XACP_flow(name, auto)
  local builder = FLOWS[name]
  if not builder then return end
  local guard = FLOW_GUARD[name]
  local msg = guard and guard()
  if msg then
    if not auto then say(msg) end
    log("flow refused: " .. name .. " (" .. msg .. ")")
    return
  end
  start_flow(name, builder(), auto)
end

---------------------------------------------------------------------------
-- Flight monitoring / callouts
---------------------------------------------------------------------------
local S = {
  ground = nil, t_td = -1e9, t_liftoff = -1e9, flown = false, roll = false,
  prev_alt = nil, prev_ra = nil, prev_ias = nil, prev_h_mins = nil,
  togo_armed = false, loc_was_alive = true, gs_was_alive = true,
  rev_seen_t = nil, prev_ab_disarm = nil,
}

local function evaluate(now)
  local ground = g("sim/flightmodel/failures/onground_any") == 1
  local ias    = g("sim/cockpit2/gauges/indicators/airspeed_kts_pilot") or 0
  local gs_kt  = (g("sim/flightmodel/position/groundspeed") or 0) * 1.943844
  local ra     = g("sim/cockpit2/gauges/indicators/radio_altimeter_height_ft_pilot") or 99999
  local alt    = g("sim/cockpit2/gauges/indicators/altitude_ft_pilot") or 0
  local vs     = g("sim/cockpit2/gauges/indicators/vvi_fpm_pilot") or 0
  local n1a    = g("sim/cockpit2/engine/indicators/N1_percent", 0) or 0
  local n1b    = g("sim/cockpit2/engine/indicators/N1_percent", 1) or 0
  local gear_dn = (g("sim/flightmodel2/gear/deploy_ratio", 0) or 0) > 0.99
  local flaps  = g("sim/cockpit2/controls/flap_ratio") or 0
  local vref   = g("laminar/B738/FMS/vref") or 0
  local dup    = fmod_fo_active()

  -- ground / air transitions
  if S.ground == nil then
    S.ground = ground
    if not ground then S.flown = true end   -- script (re)loaded in flight: landing logic stays armed
  end
  if ground ~= S.ground then
    if ground then
      S.t_td = now
      S.rev_seen_t = nil
    else
      S.t_liftoff = now
      S.flown = true
      S.roll = false
      reset_prefix("app_")
      reset_prefix("ldg_")
      reset_prefix("flapret_")
    end
    S.ground = ground
  end

  ---------------- takeoff ----------------
  if ground then
    if ias < 30 and math.max(n1a, n1b) < 50 then
      S.roll = false
      reset_prefix("to_")
    end
    if (now - S.t_td) > 30 and math.min(n1a, n1b) > 70 then S.roll = true end

    if S.roll and P.co_takeoff then
      if ias >= 60 and math.min(n1a, n1b) > 80 then once("to_thrust", "thrust set") end
      if not dup then
        if ias >= 80 then once("to_80", "eighty knots") end
        local v1 = g("laminar/B738/FMS/v1") or 0
        local vr = g("laminar/B738/FMS/vr") or 0
        if v1 > 40 and ias >= v1 then once("to_v1", "V one") end
        if vr > 40 and ias >= vr then once("to_vr", "rotate") end
      end
    end
  else
    if P.co_takeoff and not dup and (now - S.t_liftoff) < 30 and vs > 300 and ra > 30 and gear_dn then
      once("to_posrate", "positive rate")
    end
  end

  if P.co_engine_fail and ((S.roll and ias > 40) or (not ground and (now - S.t_liftoff) < 180)) then
    if math.abs(n1a - n1b) > 25 and math.min(n1a, n1b) < 45 then
      local eng = (n1a < n1b) and "one" or "two"
      once("to_engfail", "engine failure, engine " .. eng)
    end
  end

  ---------------- climb / cruise / descent ----------------
  if not ground and S.prev_alt then
    -- 10 000 ft, armed again only 300 ft away (level at FL100 = no repeated calls / lights)
    if alt < 9700 then S.a10u = true end
    if alt > 10300 then S.a10d = true end
    S.x10 = nil
    if S.a10u and alt >= 10000 and vs > 300 then S.a10u, S.x10 = false, "up"
    elseif S.a10d and alt <= 10000 and vs < -300 then S.a10d, S.x10 = false, "down" end
    if P.co_10000 and S.x10 then say("ten thousand") end
    -- cruise: level above FL150 for 3 minutes and a quiet moment -> a joke (see XACP_tell_joke)
    if P.co_jokes and alt > 15000 and math.abs(vs) < 300 then
      S.level_t = S.level_t or now
      if now - S.level_t > 180 and now >= (S.joke_next or 0) and (S.joke_n or 0) < 3
         and XACP_joke_quiet and XACP_joke_quiet(now) then
        S.joke_next, S.joke_n = now + 1500, (S.joke_n or 0) + 1
        XACP_tell_joke(false)
      end
    else
      S.level_t = nil
    end
    local mcp = g("laminar/B738/autopilot/mcp_alt_dial") or 0
    if P.co_1000_to_go and not dup and mcp > 0 then
      local d = math.abs(mcp - alt)
      if d > 1300 then S.togo_armed = true end
      if S.togo_armed and d <= 1000 and d > 500 and ((mcp > alt and vs > 400) or (mcp < alt and vs < -400)) then
        S.togo_armed = false
        say("one thousand to go")
      end
    end
  end

  ---------------- approach ----------------
  local approach = (not ground) and (gear_dn or flaps > 0.2) and (now - S.t_liftoff) > 120

  if P.co_nav_alive and not ground and (now - S.t_liftoff) > 300 and alt < 15000 then
    local hs, hd = g("sim/cockpit2/radios/indicators/hsi_display_horizontal_pilot"), math.abs(g("sim/cockpit2/radios/indicators/hsi_hdef_dots_pilot") or 9)
    local vsh, vd = g("sim/cockpit2/radios/indicators/hsi_display_vertical_pilot"), math.abs(g("sim/cockpit2/radios/indicators/hsi_vdef_dots_pilot") or 9)
    local loc_alive = (hs == 1 and hd < 2.3)
    local gs_alive  = (vsh == 1 and vd < 2.3)
    if loc_alive and not S.loc_was_alive then once("app_loc", "localizer alive") end
    if gs_alive and not S.gs_was_alive then once("app_gs", "glideslope alive") end
    S.loc_was_alive, S.gs_was_alive = loc_alive, gs_alive
  else
    S.loc_was_alive, S.gs_was_alive = true, true
  end

  -- APP auto-arm (option) and glideslope capture reminder
  if not ground and (now - S.t_liftoff) > 300 and alt < 15000 then
    local app = g("laminar/B738/autopilot/app_status") or 0
    local hs = g("sim/cockpit2/radios/indicators/hsi_display_horizontal_pilot")
    local hd = math.abs(g("sim/cockpit2/radios/indicators/hsi_hdef_dots_pilot") or 9)
    if P.auto_app_arm and app == 0 and hs == 1 and hd < 2.3 and vs < 300 and not fired["app_auto"] then
      fired["app_auto"] = true
      if press("laminar/B738/autopilot/app_press") then say("approach armed") end
    end
    local vsh = g("sim/cockpit2/radios/indicators/hsi_display_vertical_pilot")
    local vd = math.abs(g("sim/cockpit2/radios/indicators/hsi_vdef_dots_pilot") or 9)
    if P.co_nav_alive and app > 0 and vsh == 1 and vd < 0.3 and vs < -300 and not fired["app_gscap"] then
      fired["app_gscap"] = true
      -- PM duty at G/S capture: missed approach altitude from the FMC on the MCP
      local ma = g("laminar/B738/fms/missed_app_alt") or 0
      if P.ma_alt_auto and ma >= 1000 and ma <= 20000 and XACP_set_mcp_alt then
        ma = math.floor(ma / 100 + 0.5) * 100
        XACP_set_mcp_alt(ma)
        say("glideslope captured, missed approach altitude " .. ma .. " set")
      else
        say("glideslope captured, set missed approach altitude")
      end
    end
  end

  if approach and S.prev_ra and vs < -100 then
    -- 1000 ft stabilized check
    if P.co_stabilized and S.prev_ra > 1000 and ra <= 1000 then
      local r = {}
      if not gear_dn then r[#r + 1] = "gear" end
      if flaps < 0.6 then r[#r + 1] = "flaps" end
      if vs < -1100 then r[#r + 1] = "sink rate" end
      if vref > 0 and (ias < vref - 5 or ias > vref + 20) then r[#r + 1] = "speed" end
      if #r == 0 then once("app_stab", "stabilized")
      else once("app_stab", "not stabilized, " .. table.concat(r, ", ")) end
    end

    -- minimums
    local dh = g("laminar/B738/pfd/dh_pilot") or -1
    if dh > 0 then
      local h = (g("laminar/B738/EFIS_control/cpt/minimums") == 1) and alt or ra
      if S.prev_h_mins then
        if P.co_minimums and not dup and S.prev_h_mins > dh + 100 and h <= dh + 100 then
          once("app_appmins", "approaching minimums")
        end
        if P.co_minimums_final and S.prev_h_mins > dh and h <= dh then
          once("app_mins", "minimums")
        end
      end
      S.prev_h_mins = h
    end

    -- deviation callouts below 1000 ft
    if P.co_deviation and ra < 1000 and ra > 50 then
      if vs < -1000 then every("dev_sink", now, 8, "sink rate") end
      if vref > 0 and (ias < vref - 5 or ias > vref + 20) then every("dev_speed", now, 8, "speed") end
      if ra > 200 and g("sim/cockpit2/radios/indicators/hsi_display_vertical_pilot") == 1
         and math.abs(g("sim/cockpit2/radios/indicators/hsi_vdef_dots_pilot") or 0) > 1 then
        every("dev_gs", now, 8, "glideslope")
      end
      if g("sim/cockpit2/radios/indicators/hsi_display_horizontal_pilot") == 1
         and math.abs(g("sim/cockpit2/radios/indicators/hsi_hdef_dots_pilot") or 0) > 1 then
        every("dev_loc", now, 8, "localizer")
      end
    end
  else
    S.prev_h_mins = nil
  end

  ---------------- rollout ----------------
  if ground and S.flown and (now - S.t_td) < 90 then
    if P.co_rollout then
      local sb = g("sim/cockpit2/controls/speedbrake_ratio") or 0
      if (now - S.t_td) > 1.5 and (now - S.t_td) < 4 and sb > 0.8 then once("ldg_sb", "speedbrakes up") end

      local r1 = g("sim/flightmodel2/engines/thrust_reverser_deploy_ratio", 0) or 0
      local r2 = g("sim/flightmodel2/engines/thrust_reverser_deploy_ratio", 1) or 0
      if (now - S.t_td) < 15 and (r1 > 0.9 or r2 > 0.9) and S.rev_seen_t == nil then S.rev_seen_t = now end
      if S.rev_seen_t and now - S.rev_seen_t > 1.5 then
        if r1 > 0.9 and r2 > 0.9 then once("ldg_rev", "reversers normal")
        elseif r1 < 0.5 then once("ldg_rev", "no reverser engine one")
        elseif r2 < 0.5 then once("ldg_rev", "no reverser engine two") end
      end

      if S.prev_ias and S.prev_ias > 60 and ias <= 60 then once("ldg_60", "sixty knots") end

      local abd = g("laminar/B738/annunciator/auto_brake_disarm")
      if abd and S.prev_ab_disarm == 0 and abd >= 0.5 and (now - S.t_td) > 2 then once("ldg_abd", "autobrake disarm") end
      S.prev_ab_disarm = abd and ((abd >= 0.5) and 1 or 0) or nil
    end

  end

  ---------------- after landing flow (automatic) ----------------
  -- starts when the speedbrake lever is stowed below 45 kt, or anyway once
  -- below 25 kt for 40 s (no time limit: it waits as long as needed)
  if P.flow_after_landing_auto and ground and S.flown and not fired["ldg_flow"] and (now - S.t_td) > 8 and gs_kt < 45 then
    local lever = g("laminar/B738/flt_ctrls/speedbrake_lever")
    local ratio = g("sim/cockpit2/controls/speedbrake_ratio")
    local stowed = (lever ~= nil and lever < 0.05) or (lever == nil and ratio ~= nil and math.abs(ratio) < 0.05)
    if stowed or (gs_kt < 25 and (now - S.t_td) > 40) then
      fired["ldg_flow"] = true
      XACP_flow("after_landing", true)
    end
  end

  ---------------- Boeing procedures started by the FO himself ----------------
  if P.auto_flows and not ground and S.flown and S.prev_alt then
    -- AFTER TAKEOFF procedure once the flaps are up (gear lever OFF, start switches OFF...)
    local lever = g("laminar/B738/flt_ctrls/flap_lever") or 1
    local gh = g("laminar/B738/controls/gear_handle_down") or 1
    if (now - S.t_liftoff) > 20 and (now - S.t_liftoff) < 1500 and lever < 0.01 and gh < 0.6
       and not gear_dn and not fired["flapret_ato"] then
      fired["flapret_ato"] = true                 -- "flapret_" prefix: re-armed at each takeoff
      XACP_flow("after_takeoff", true)
    end
    -- 10 000 ft: landing lights OFF in the climb, ON in the descent
    if S.x10 == "up" then XACP_flow("climb_10000", true)
    elseif S.x10 == "down" then XACP_flow("descent_10000", true) end
  end

  ---------------- native FO automatic duties ----------------
  if NATIVE then
    -- flaps retraction on the PFD flap manoeuvre speed bugs (after takeoff)
    if P.auto_flaps_up and not ground and S.flown and (now - S.t_liftoff) < 900 and vs > 0 and ra > 800 then
      local idx = math.floor((g("laminar/B738/flt_ctrls/flap_lever") or 0) * 8 + 0.5)
      local BUG = { [1] = "1", [2] = "2", [3] = "5", [4] = "10", [5] = "15", [6] = "25" }
      local NEXT = { [1] = 0, [2] = 1, [3] = 1, [4] = 3, [5] = 3, [6] = 3 }
      local b = BUG[idx] and g("laminar/B738/pfd/flaps_" .. BUG[idx])
      if b and b > 80 and ias >= b and not fired["flapret_" .. idx] then
        fired["flapret_" .. idx] = true
        local nx = NEXT[idx]
        start_flow("flaps", { s_flaps_hand(nx) }, true)
        say(nx == 0 and "flaps up" or ("flaps " .. (nx == 1 and "one" or "five")))
      end
    end
    -- altimeters: standard at the transition altitude, QNH at the transition level
    if P.auto_altimeter and not ground and S.prev_alt then
      local ta = g("laminar/B738/FMS/fmc_trans_alt") or 0
      local tl = g("laminar/B738/FMS/fmc_trans_lvl") or 0
      if tl > 0 and tl < 1000 then tl = tl * 100 end
      local std = g("laminar/B738/EFIS/baro_set_std_pilot")
      -- each side pressed only if it is not already where it should be (the step may run late)
      local function std_set(want)
        return function()
          if g("laminar/B738/EFIS/baro_set_std_pilot") ~= want then press("laminar/B738/EFIS_control/capt/push_button/std_press") end
          if g("laminar/B738/EFIS/baro_set_std_copilot") ~= want then press("laminar/B738/EFIS_control/fo/push_button/std_press") end
          return true
        end
      end
      local function std_done(want) return function() return g("laminar/B738/EFIS/baro_set_std_pilot") == want and g("laminar/B738/EFIS/baro_set_std_copilot") == want end end
      if ta > 1000 and S.prev_alt < ta and alt >= ta and vs > 0 and std == 0 then
        start_flow("altimeters", { s_touch({ { std_done(1), std_set(1), "STD_FO" } }) }, true)
        say("transition altitude, altimeters standard")
      elseif tl > 1000 and S.prev_alt > tl and alt <= tl and vs < 0 and std == 1 then
        if P.auto_flows then
          XACP_flow("approach", true)               -- Boeing approach procedure: altimeters, signs
        else
          start_flow("altimeters", { s_touch({ { std_done(0), std_set(0), "STD_FO" } }) }, true)
          say("transition level, altimeters set")
        end
      end
    end
  end

  ---------------- taxi ----------------
  if P.co_taxi_speed and ground and not S.roll and gs_kt > 30 and math.max(n1a, n1b) < 60 and (now - S.t_td) > 45 then
    every("taxi_spd", now, 30, "check taxi speed, captain")
  end

  ---------------- the PM watches the captain, cruise callouts ----------------
  if XACP_monitor then XACP_monitor(now, ground, ias, ra, alt, vs, gear_dn) end
  if XACP_cruise_calls then XACP_cruise_calls(now, ground, alt, vs) end

  S.prev_alt, S.prev_ra, S.prev_ias = alt, ra, ias
end
XACP_S = S                                                      -- (v2.19 features, report)

-- Go-around (Boeing, PM duties): the captain presses TO/GA and calls "GO AROUND, FLAPS 15".
-- The copilot sets flaps 15, checks the thrust, then everything of a takeoff is armed again:
-- "positive rate", flaps retraction on the speed bugs, after takeoff procedure and checklist,
-- then the approach and landing checklists for the next approach.
function XACP_go_around(now)
  local gear_dn = (g("sim/flightmodel2/gear/deploy_ratio", 0) or 0) > 0.5
  local flaps = g("laminar/B738/flt_ctrls/flap_lever") or 0
  if not gear_dn and flaps < 0.1 then say("unable, not on approach") return end
  S.t_liftoff = now
  reset_prefix("flapret_")
  reset_prefix("app_")
  reset_prefix("ldg_")
  fired["to_posrate"], fired["ldg_flow"] = nil, nil
  if XACP_cl_redo then XACP_cl_redo() end
  local steps = {}
  if flaps > 5 / 8 + 0.01 then                         -- flaps 25 / 30 / 40 -> 15
    steps[#steps + 1] = NATIVE and s_flaps_hand(5) or s_flaps(5)
    steps[#steps + 1] = s_say("flaps fifteen")
  end
  steps[#steps + 1] = function(F)                       -- thrust must increase (TO/GA pressed)
    F.w0 = F.w0 or now
    local t = g("sim/time/total_running_time_sec") or now
    local n1 = math.min(g("sim/cockpit2/engine/indicators/N1_percent", 0) or 0, g("sim/cockpit2/engine/indicators/N1_percent", 1) or 0)
    if n1 > 80 then say("go around thrust") return true end
    if t - F.w0 > 4 then say("check thrust, captain") return true end
    return false
  end
  steps[#steps + 1] = function()                        -- missed approach altitude on the MCP
    local ma = g("laminar/B738/fms/missed_app_alt") or 0
    local mcp = g("laminar/B738/autopilot/mcp_alt_dial") or 0
    if ma >= 1000 and ma <= 20000 and math.abs(mcp - ma) > 50 and XACP_set_mcp_alt then
      ma = math.floor(ma / 100 + 0.5) * 100
      XACP_set_mcp_alt(ma)
      say("missed approach altitude " .. ma .. " set")
    end
    return true
  end
  start_flow("go_around", steps, true)
  log("go-around")
end

---------------------------------------------------------------------------
-- Voice commands (XSpeechRecog plugin, installed in the aircraft folder)
---------------------------------------------------------------------------
local SR_REF   = "xspeechrecog/output/xspeechrecog_recognized"
local SR_RESET = "XSpeechRecog/Actions/SpeechRecog_Reset"
local sr_ok    = XPLMFindDataRef(SR_REF) ~= nil
local sr_last, sr_heard, sr_next = "", "", 0

if sr_ok then
  dataref("XACP_sr_text", SR_REF, "readonly")
  log("XSpeechRecog detected - voice commands available")
else
  log("XSpeechRecog not found - voice commands disabled")
end

-- MCP dials (course, heading, speed, altitude): turned with the aircraft's own
-- up/down commands, the same ones XAnimCopilot uses. The size of one click is
-- measured on the fly, so 100 ft or 1000 ft altitude steps both work.
local dials = {}

local function add_dial(key, refname, up, dn, target, wrap, step, timeout)
  dials[key] = { ref = refname, up = up, dn = dn, target = target, wrap = wrap, step = step,
                 t_end = (g("sim/time/total_running_time_sec") or 0) + (timeout or 8) }
end

-- used by the approach monitoring (defined earlier in the file)
-- turn a dial with the copilot's hand on it: starts when the hand reaches the knob
function XACP_dial_with_hand(key, gkey, rate)
  local d = dials[key]
  if not d then return end
  d.rate = rate
  -- the hand stays while THIS dial turns (a new value replaces the dial: this gesture ends)
  d.gate = gesture_play(gkey, function() return dials[key] == d end)
end

function XACP_set_mcp_alt(v)
  add_dial("alt", "laminar/B738/autopilot/mcp_alt_dial", "laminar/B738/autopilot/altitude_up", "laminar/B738/autopilot/altitude_dn", v, false, 100, 15)
  XACP_dial_with_hand("alt", "MCP_ALT", 6)
end

local function set_course(target)
  add_dial("crs1", "laminar/B738/autopilot/course_pilot", "laminar/B738/autopilot/course_pilot_up", "laminar/B738/autopilot/course_pilot_dn", target, true, 1)
  add_dial("crs2", "laminar/B738/autopilot/course_copilot", "laminar/B738/autopilot/course_copilot_up", "laminar/B738/autopilot/course_copilot_dn", target, true, 1)
end

local function dial_tick(now)
  for key, d in pairs(dials) do
    local v = g(d.ref)
    if d.gate and not d.gate.mid then
      d.t_end = now + 15                 -- waits for the copilot's hand to reach the knob
    elseif v == nil or not cmd_ok(d.up) or not cmd_ok(d.dn) or now > d.t_end then
      dials[key] = nil
    elseif now >= (d.t_next or 0) then
      d.t_next = now + 0.1               -- let the aircraft update the dial between bursts
      if d.last_v ~= nil and (d.last_n or 0) > 0 then
        local moved = math.abs(v - d.last_v)
        if d.wrap and moved > 180 then moved = 360 - moved end
        if moved > 0 then d.step, d.stuck = moved / d.last_n, 0
        else d.stuck = (d.stuck or 0) + 1 end
      end
      if (d.stuck or 0) >= 4 then d.target = v end   -- the knob does not move this dataref (end stop): stop
      local diff
      if d.wrap then
        diff = (d.target - math.floor(v + 0.5)) % 360
        if diff > 180 then diff = diff - 360 end
      else
        diff = d.target - v
      end
      local n = math.floor(math.abs(diff) / d.step + 0.5)
      if n == 0 then
        dials[key] = nil
      else
        n = math.min(n, d.rate or 15)   -- turned at a human pace, while the hand is on the knob
        for _ = 1, n do press(diff > 0 and d.up or d.dn) end
        d.last_v, d.last_n = v, n
      end
    end
  end
end

-- Level Up / Zibo radios go through the MMR (multi-mode receiver): write the
-- standby digits + mode, then press the MMR transfer button (same as the keypad).
local function tune_mmr(side, mmr, hz10)
  local base = "laminar/B738/mmr/" .. side .. "/"
  local sv, sm = ref(base .. "stby_value"), ref(base .. "stby_mode")
  local swap = "laminar/B738/push_button/" .. mmr .. "_act_stby"
  if sv == nil or sm == nil or not cmd_ok(swap) then return false end
  local txt = string.format("%05d", hz10)
  local tenth = tonumber(txt:sub(4, 4))
  sm[0] = (hz10 <= 11195 and tenth % 2 == 1) and 1 or 0     -- 1 = ILS, 0 = VOR (aircraft rule)
  for i = 0, 4 do sv[i] = tonumber(txt:sub(5 - i, 5 - i)) end
  local cur = ref(base .. "stby_cursor")
  if cur then cur[0] = 0 end
  press(swap)
  return true
end

local function voice_task(name, steps, ack)
  local list = concat(steps)
  if ack then list[#list + 1] = s_say(XACP_vary and XACP_vary(ack) or ack) end
  start_flow(name, list, true)
end

local VOICE_FLOWS = {
  ["COCKPIT PREPARATION FLOW"] = "prep",
  ["BEFORE START FLOW"]        = "before_start",
  ["AFTER LANDING FLOW"]       = "after_landing",
  ["SHUTDOWN FLOW"]            = "shutdown",
  ["SECURE FLOW"]              = "secure",
}

local VOICE_MODES = {
  ["L.NAV MODE"]         = { "laminar/B738/autopilot/lnav_press",    "L NAV", "LNAV" },
  ["V.NAV MODE"]         = { "laminar/B738/autopilot/vnav_press",    "V NAV", "VNAV" },
  ["APPROACH MODE"]      = { "laminar/B738/autopilot/app_press",     "approach mode", "APP" },
  ["LOCALIZER MODE"]     = { "laminar/B738/autopilot/vorloc_press",  "V O R L O C", "VORLOC" },
  ["ALTITUDE HOLD MODE"] = { "laminar/B738/autopilot/alt_hld_press", "altitude hold", "ALT_HLD" },
  ["LEVEL CHANGE MODE"]  = { "laminar/B738/autopilot/lvl_chg_press", "level change", "LVL_CHG" },
  ["HEADING SELECT MODE"] = { "laminar/B738/autopilot/hdg_sel_press", "heading select", "HDG_SEL" },
  ["VERTICAL SPEED MODE"] = { "laminar/B738/autopilot/vs_press",      "vertical speed", "VS" },
  ["SPEED MODE"]         = { "laminar/B738/autopilot/speed_press",   "speed mode", "SPD_INTV" },
}

local AUTOBRAKE_POS = { ["R.T.O."] = 0, OFF = 1, ["1"] = 2, ["2"] = 3, ["3"] = 4, MAX = 5 }
local AUTOBRAKE_SAY = { ["R.T.O."] = "R T O", OFF = "off", ["1"] = "one", ["2"] = "two", ["3"] = "three", MAX = "max" }

-- current state of each light (nil = unknown)
local LIGHT_REF = {
  LANDING            = "laminar/B738/switch/land_lights_left_pos",
  TAXI               = "laminar/B738/toggle_switch/taxi_light_brightness_pos",
  STROBE             = "sim/cockpit2/switches/strobe_lights_on",
  LOGO               = "laminar/B738/toggle_switch/logo_light",
  WING               = "laminar/B738/toggle_switch/wing_light",
  WHEEL              = "laminar/B738/toggle_switch/wheel_light",
  ["RUNWAY TURNOFF"] = "laminar/B738/toggle_switch/rwy_light_left",
  BEACON             = "sim/cockpit2/switches/beacon_on",
}

local function light_is_on(what)
  local r = LIGHT_REF[what]
  local v = r and g(r)
  if v == nil then return nil end
  return v > 0.5
end

local function light_steps(what, on)
  local SW = "laminar/B738/switch/"
  if what == "LANDING" then
    return A_landing(on)
  elseif what == "TAXI" then
    return A_taxi(on)
  elseif what == "STROBE" then
    return A_strobe(on)
  elseif what == "BEACON" then
    return A_beacon(on)
  elseif what == "LOGO" or what == "WING" or what == "WHEEL" then
    -- same overhead light panel as the taxi light: the native copilot reuses that gesture
    local st = s_any({ SW .. what:lower() .. "_light_" .. (on and "on" or "off") })
    local id = ({ LOGO = "LOGO", WING = "WING_LT", WHEEL = "WHEEL_LT" })[what]
    return NATIVE and s_touch({ { is_on(LIGHT_REF[what], on), st, id } }) or st
  elseif what == "RUNWAY TURNOFF" then
    return A_landing(on, true, true)                -- runway turnoff switches only (value written: no command)
  end
  return nil
end

local function system_steps(what, on)
  local t = on and 1 or 0
  if what == "SEAT-BELTS" then
    return A_seatbelt(on and 2 or 0)
  elseif what == "PROBE HEAT" then
    return A_probes(on)
  elseif what == "WINDOWS HEAT" then
    return A_window(on)
  elseif what == "ENGINE ANTI-ICE" then
    return A_eng_ai(on)
  elseif what == "WING ANTI-ICE" then
    return A_wing_ai(on)
  elseif what == "YAW DUMPER" then
    local st = s_toggle(TS .. "yaw_dumper_pos", t, TS .. "yaw_dumper")
    return NATIVE and s_touch({ { is_val(TS .. "yaw_dumper_pos", t), st, "YAW_DAMPER" } }) or st
  elseif what == "FLIGHT DIRECTORS" then
    return A_fd(on)
  elseif what == "WEATHER RADAR" then
    local st = s_toggle("laminar/B738/EFIS/EFIS_wx_on", t, "laminar/B738/EFIS_control/capt/push_button/wxr_press")
    return NATIVE and s_touch({ { is_val("laminar/B738/EFIS/EFIS_wx_on", t), st, "WXR_FO" } }) or st
  end
  return nil
end

-- voice commands done through an XAnimCopilot gesture (it announces them itself)
local ANIMATED = {
  LANDING = true, TAXI = true, STROBE = true, BEACON = true,
  ["SEAT-BELTS"] = true, ["PROBE HEAT"] = true, ["WINDOWS HEAT"] = true,
  ["ENGINE ANTI-ICE"] = true, ["WING ANTI-ICE"] = true, ["FLIGHT DIRECTORS"] = true,
}

-- { state dataref, value meaning ON }
local SYS_REF = {
  ["SEAT-BELTS"]       = { "laminar/B738/toggle_switch/seatbelt_sign_pos", 2 },
  ["PROBE HEAT"]       = { "laminar/B738/toggle_switch/capt_probes_pos", 1 },
  ["WINDOWS HEAT"]     = { "laminar/B738/ice/window_heat_l_side_pos", 1 },
  ["ENGINE ANTI-ICE"]  = { "laminar/B738/ice/eng1_heat_pos", 1 },
  ["WING ANTI-ICE"]    = { "laminar/B738/ice/wing_heat_pos", 1 },
  ["YAW DUMPER"]       = { "laminar/B738/toggle_switch/yaw_dumper_pos", 1 },
  ["FLIGHT DIRECTORS"] = { "laminar/B738/autopilot/flight_director_pos", 1 },
  ["WEATHER RADAR"]    = { "laminar/B738/EFIS/EFIS_wx_on", 1 },
}

local SPOKEN = { ["SEAT-BELTS"] = "seatbelts", ["YAW DUMPER"] = "yaw damper", ["ENGINE ANTI-ICE"] = "engine anti ice", ["WING ANTI-ICE"] = "wing anti ice" }

local function digits(s) return (s:gsub("%D", "")) end

-- Commands refused while airborne (a misrecognition there could be dangerous)
local AIR_BLOCKED = {
  ["TRANSPONDER STANDBY"] = true, ["YAW DUMPER OFF"] = true, ["PROBE HEAT OFF"] = true,
  ["WINDOWS HEAT OFF"] = true, ["FLIGHT DIRECTORS OFF"] = true, ["SEAT-BELTS OFF"] = true,
}

local confirm_req = nil      -- { phrase, t } : flow waiting for the captain to repeat it
local takeoff_req = nil      -- (unused since v1.5: TAKEOFF is handled directly)

---------------------------------------------------------------------------
-- XAnimCopilot's voice phrases, now executed through XAnimCopilot's own
-- commands (gestures + its callouts) since only XSpeechRecog listens.
---------------------------------------------------------------------------
local chk_active, chk_last = false, -1e9
local CHK_WORDS = { CHECK = true, ON = true, OFF = true, ["CUT OFF"] = true, ARM = true, CLOSE = true, SET = true,
                    DOWN = true, AUTO = true, CONTINUOUS = true, IDLE = true, CONNECT = true, LOCKED = true }

-- block: its locals stay inside (LuaJIT allows 200 locals in the main chunk)
local checklist_tick, sr_handle
do
-- flap detents: lever ratio = index / 8 ; xanim_nextflap uses the same index
local FLAP_IDX   = { [0] = 0, [1] = 1, [2] = 2, [5] = 3, [10] = 4, [15] = 5, [25] = 6, [30] = 7, [40] = 8 }
local FLAP_LIMIT = { [1] = 250, [2] = 250, [5] = 250, [10] = 210, [15] = 200, [25] = 190, [30] = 175, [40] = 162 }

local function spell(n) return (tostring(n):gsub("(%d)", "%1 "):gsub("%s+$", "")) end

local function alt_from_tokens(str)
  local acc, cur = 0, 0
  for tok in str:gmatch("%S+") do
    if tok == "000" then acc, cur = acc + cur * 1000, 0
    elseif tok == "00" then acc, cur = acc + cur * 100, 0
    else cur = cur + (tonumber(tok) or 0) end
  end
  return acc + cur
end

local function set_flaps(det)
  local idx = FLAP_IDX[det]
  if idx == nil then return end
  local ias = g("sim/cockpit2/gauges/indicators/airspeed_kts_pilot") or 0
  if det > 0 and not on_ground() and FLAP_LIMIT[det] and ias > FLAP_LIMIT[det] + 5 then
    say("speed too high for flaps " .. spell(det) .. ", captain")
    return
  end
  -- retracting in flight: not below the manoeuvre speed bug of the new setting (PFD)
  local cur = math.floor((g("laminar/B738/flt_ctrls/flap_lever") or 0) * 8 + 0.5)
  if not on_ground() and idx < cur then
    local bug = g("laminar/B738/pfd/flaps_" .. ((det == 0) and "up" or tostring(det)))
    if bug and bug > 80 and ias < bug - 10 then
      say("speed too low for flaps " .. ((det == 0) and "up" or spell(det)) .. ", captain")
      return
    end
    -- retracting on the approach (descending, gear down) is almost always a misheard number
    -- ("flaps thirty" heard "flaps two"): a real first officer asks before doing it
    local vs = g("sim/cockpit2/gauges/indicators/vvi_fpm_pilot") or 0
    if vs < -300 and (g("laminar/B738/controls/gear_handle_down") or 0) > 0.95 then
      local now = g("sim/time/total_running_time_sec") or 0
      if not (XACP_FLAP_CONFIRM and XACP_FLAP_CONFIRM[1] == det and now - XACP_FLAP_CONFIRM[2] < 20) then
        XACP_FLAP_CONFIRM = { det, now }
        say("confirm flaps " .. ((det == 0) and "up" or spell(det)) .. "?")
        return
      end
      XACP_FLAP_CONFIRM = nil
    end
  end
  local lever = "laminar/B738/flt_ctrls/flap_lever"
  local done = function() local v = g(lever) if v == nil then return nil end return math.abs(v - idx / 8) < 0.02 end
  local anim = function(F)
    if F.fb then return F.fb(F) end
    if done() then return true end
    local now = g("sim/time/total_running_time_sec") or 0
    local nf = ref("xanimcopilot/actions/xanim_nextflap")
    if F.t0 == nil and P.animate and nf and cmd_ok(XA .. "Next_Flap") then
      nf[0] = idx                                   -- XAnimCopilot moves the lever to this detent (gesture)
      press(XA .. "Next_Flap")
      F.t0, F.extra = now, 1.5
      return false
    end
    if F.t0 ~= nil and now - F.t0 < 6 + math.abs((g(lever) or 0) * 8 - idx) * 1.5 then return false end
    F.fb, F.tries = s_rotate(lever, idx / 8, "sim/flight_controls/flaps_down", "sim/flight_controls/flaps_up", 10), 0
    if F.t0 ~= nil then log("flaps gesture did not complete, direct command") end
    return F.fb(F)
  end
  if NATIVE then
    -- own gesture on the flap lever; the lever is moved when the hand is on it
    anim = s_flaps_hand(idx)
    say((det == 0) and "flaps up" or ("flaps " .. det))                -- read back at once ("flaps fifteen")
    voice_task("voice", anim, nil)
    return
  end
  voice_task("voice", anim, nil)
end

local function set_gear(down)
  local handle = "laminar/B738/controls/gear_handle_down"       -- 0 up, 0.5 off, 1 down
  if not down and on_ground() then say("unable, we are on the ground") return end
  local target = down and 1 or 0
  if NATIVE then
    voice_task("voice", s_touch({ { is_val(handle, target),
      s_any({ "laminar/B738/push_button/" .. (down and "gear_down" or "gear_up") }), down and "GEAR_DN" or "GEAR_UP" } }),
      down and "gear down" or "gear up")
    -- Boeing landing procedure: with the gear down the PM sets the start switches CONT, arms the speedbrake
    if down and P.auto_flows then XACP_flow("landing", true) end
    return
  end
  voice_task("voice", s_anim("Landing_Gear_Toggle", is_val(handle, target),
    s_any({ "laminar/B738/push_button/" .. (down and "gear_down" or "gear_up") })), NATIVE and (down and "gear down" or "gear up") or nil)
end

local function wind_report()
  local dir = g("sim/weather/wind_direction_degt") or g("sim/cockpit2/gauges/indicators/wind_heading_deg_mag")
  local spd = g("sim/cockpit2/gauges/indicators/wind_speed_kts")
  if dir == nil or spd == nil then return end
  local d = math.floor((dir + 5) / 10) * 10 % 360
  if d == 0 then d = 360 end
  say(string.format("wind %s degrees, %d knots", spell(string.format("%03d", d)), math.floor(spd + 0.5)))
end

local function altimeter_report()
  local inhg = g("sim/weather/barometer_sealevel_inhg")
  if inhg == nil then return end
  local hpa = math.floor(inhg * 33.8639 + 0.5)
  local std = g("laminar/B738/EFIS/baro_set_std_pilot") == 1
  say("Q N H " .. spell(hpa) .. (std and ", altimeters standard" or ""))
end

local function speed_report()
  local ias = math.floor((g("sim/cockpit2/gauges/indicators/airspeed_kts_pilot") or 0) + 0.5)
  local vref = g("laminar/B738/FMS/vref") or 0
  if vref > 0 and not on_ground() then
    local d = ias - math.floor(vref + 0.5)
    say(string.format("speed %s, V ref %s %d", spell(ias), d >= 0 and "plus" or "minus", math.abs(d)))
  else
    say("speed " .. spell(ias))
  end
end

local function status_report()
  local fl = g("laminar/B738/flt_ctrls/flap_lever") or 0
  local det = { [0] = "up", "1", "2", "5", "10", "15", "25", "30", "40" }
  local gear = g("laminar/B738/controls/gear_handle_down")
  local ab = g("laminar/B738/autobrake/autobrake_pos")
  local abn = { [0] = "R T O", [1] = "off", [2] = "1", [3] = "2", [4] = "3", [5] = "max" }
  say("flaps " .. (det[math.floor(fl * 8 + 0.5)] or "?") ..
      ", gear " .. (((gear or 0) > 0.95) and "down" or ((gear or 0) < 0.05) and "up" or "off") ..
      ", autobrake " .. (abn[ab or -1] or "?"))
end

---------------------------------------------------------------------------
-- NATIVE COPILOT BRAIN: flight phase, checklists that CHECK the switches,
-- engine start and after start flow (used when XAnimCopilot is absent)
---------------------------------------------------------------------------
local function flight_phase()
  local cold = need_power() ~= nil                              -- (Level Up's own buses, see need_power)
  local n2a = g("laminar/B738/engine/indicators/N2_percent_1") or 0
  local n2b = g("laminar/B738/engine/indicators/N2_percent_2") or 0
  local running = n2a > 50 and n2b > 50
  local gs = (g("sim/flightmodel/position/groundspeed") or 0) * 1.943844
  local vs = g("sim/cockpit2/gauges/indicators/vvi_fpm_pilot") or 0
  local flaps = g("laminar/B738/flt_ctrls/flap_lever") or 0
  if on_ground() then
    if cold then return 0 end
    if S.flown then
      if gs > 40 then return 10 end
      if running then return 11 end
      return 12
    end
    if not running then return (math.max(n2a, n2b) > 5) and 2 or 1 end
    if gs > 40 then return 5 end
    if gs > 3 then return 4 end
    return 3
  end
  if flaps > 0.05 and vs < 300 then return 9 end
  if vs > 500 then return 6 end
  if vs < -500 then return 8 end
  return 7
end
XACP_phase = flight_phase                                       -- (copilot menu)

local CHK_DIR = (AIRCRAFT_PATH or "") .. "plugins/XAnimCopilot/checklists/"
local function load_checklist(phase, n)
  local f = io.open(CHK_DIR .. "checklist_" .. phase .. "_" .. n .. ".txt", "r")
  if not f then return nil end
  local lines = {}
  for l in f:lines() do lines[#lines + 1] = (l:gsub("\r", "")) end
  f:close()
  local blocks, i = {}, 1
  while i <= #lines do
    if lines[i]:match("^%-%-") then
      blocks[#blocks + 1] = { ch = lines[i + 1] or "", resp = lines[i + 2] or "" }
      i = i + 4
    else i = i + 1 end
  end
  if #blocks < 2 then return nil end
  local items = {}
  for k = 2, #blocks - 1 do items[#items + 1] = blocks[k] end
  return { title = blocks[1].ch, items = items, complete = blocks[#blocks].ch, phase = phase, n = n }
end

local function v_all(list, want)            -- every dataref in list on (want=true) / off
  for _, r in ipairs(list) do
    local v = g(r)
    if v == nil then return nil end
    if (v > 0.5) ~= want then return false end
  end
  return true
end
local TSW = "laminar/B738/toggle_switch/"
-- challenge -> function(expected response) returning ok (nil = cannot check), "what is wrong"
local VERIFY = {
  ["window heat"] = function(r) local w = not r:find("off")
    return v_all({ "laminar/B738/ice/window_heat_l_side_pos", "laminar/B738/ice/window_heat_l_fwd_pos", "laminar/B738/ice/window_heat_r_side_pos", "laminar/B738/ice/window_heat_r_fwd_pos" }, w), w and "not on" or "not off" end,
  ["probe heat"] = function(r) local w = not r:find("off")
    return v_all({ TSW .. "capt_probes_pos", TSW .. "fo_probes_pos" }, w), w and "not on" or "not off" end,
  ["parking brake"] = function() return pbrake_set(), "not set" end,
  ["engine start levers"] = function(r)
    local a, b = g("laminar/B738/engine/mixture_ratio1"), g("laminar/B738/engine/mixture_ratio2")
    if a == nil or b == nil then return nil end
    if r:find("cutoff") then return a < 0.5 and b < 0.5, "not cutoff" end
    return a > 0.5 and b > 0.5, "not idle" end,
  ["passenger signs"] = function() local v = g(TSW .. "seatbelt_sign_pos") if v == nil then return nil end return v >= 1.5, "not on" end,
  ["anti collision light"] = function() return v_all({ "sim/cockpit2/switches/beacon_on" }, true), "not on" end,
  ["engine start switches"] = function(r)
    local a, b = g("laminar/B738/engine/starter1_pos"), g("laminar/B738/engine/starter2_pos")
    if a == nil or b == nil then return nil end
    if r:find("continuous") then return a == 2 and b == 2, "not continuous" end
    return a == 1 and b == 1, "not off" end,
  ["autobrake"] = function(r)
    local v = g("laminar/B738/autobrake/autobrake_pos")
    if v == nil then return nil end
    if r:find("r t o") then return v == 0, "not R T O" end
    if r:find("off") then return v == 1, "not off" end
    return v >= 2, "not set" end,
  ["flaps"] = function(r)
    local v = g("laminar/B738/flt_ctrls/flap_lever")
    if v == nil then return nil end
    if r:find("up") then return v < 0.01, "not up" end
    return v > 0.01, "not set" end,
  ["landing flaps"] = function() local v = g("laminar/B738/flt_ctrls/flap_lever") if v == nil then return nil end return v > 0.6, "not set" end,
  ["speedbrake"] = function(r)
    local v = g("laminar/B738/flt_ctrls/speedbrake_lever")
    if v == nil then return nil end
    if r:find("armed") then return v > 0.04 and v < 0.25, "not armed" end
    return v < 0.04, "not down" end,
  ["landing gear"] = function(r)
    local v = g("laminar/B738/controls/gear_handle_down")       -- 0 up, 0.5 off, 1 down
    if v == nil then return nil end
    if r:find("down") then return v > 0.95, "not down" end
    return math.abs(v - 0.5) < 0.1, "not up and off" end,
  ["engine bleeds"] = function() return v_all({ TSW .. "bleed_air_1_pos", TSW .. "bleed_air_2_pos" }, true), "not on" end,
  ["packs"] = function(r)
    local a, b = g("laminar/B738/air/l_pack_pos"), g("laminar/B738/air/r_pack_pos")
    if a == nil or b == nil then return nil end
    if r:find("off") then return a == 0 and b == 0, "not off" end
    return a >= 1 and b >= 1, "not auto" end,
  ["transponder"] = function(r) if not r:find("t a r a") then return true end
    local v = g("laminar/B738/knob/transponder_pos") if v == nil then return nil end return v == 5, "not T A R A" end,
  ["fuel"] = function() return v_all({ "laminar/B738/fuel/fuel_tank_pos_lft1", "laminar/B738/fuel/fuel_tank_pos_lft2", "laminar/B738/fuel/fuel_tank_pos_rgt1", "laminar/B738/fuel/fuel_tank_pos_rgt2" }, true), "pumps not on" end,
  ["fuel pumps"] = function() return v_all({ "laminar/B738/fuel/fuel_tank_pos_lft1", "laminar/B738/fuel/fuel_tank_pos_lft2", "laminar/B738/fuel/fuel_tank_pos_rgt1", "laminar/B738/fuel/fuel_tank_pos_rgt2", "laminar/B738/fuel/fuel_tank_pos_ctr1", "laminar/B738/fuel/fuel_tank_pos_ctr2" }, false), "not off" end,
  ["landing lights"] = function() return v_all({ "laminar/B738/switch/land_lights_left_pos", "laminar/B738/switch/land_lights_right_pos" }, false), "not off" end,
  ["strobe lights"] = function() return v_all({ "sim/cockpit2/switches/strobe_lights_on" }, false), "not off" end,
  ["weather radar"] = function() return v_all({ "laminar/B738/EFIS/EFIS_wx_on" }, false), "not off" end,
  ["i r s"] = function() local a, b = g(TSW .. "irs_left"), g(TSW .. "irs_right") if a == nil then return nil end return a == 0 and b == 0, "not off" end,
  ["a p u"] = function() local v = g("laminar/B738/switches/apu_start") if v == nil then return nil end return v >= 1, "not started" end,
  ["isolation valve"] = function() local v = g("laminar/B738/air/isolation_valve_pos") if v == nil then return nil end return v == 1, "not auto" end,
  ["emergency exit lights"] = function(r) local v = g(TSW .. "emer_exit_lights") if v == nil then return nil end
    if r:find("off") then return v == 0, "not off" end
    return v == 1, "not armed" end,
  ["hydraulic panel"] = function() return v_all({ TSW .. "electric_hydro_pumps1_pos", TSW .. "electric_hydro_pumps2_pos" }, false), "electric pumps still on" end,
  ["stabilizer trim"] = function()
    local t, c = g("laminar/B738/flight_model/stab_trim_units"), g("laminar/B738/FMS/trim_calc")
    if t == nil or c == nil or c <= 0 then return nil end
    return math.abs(t - c) <= 0.5, string.format("%.1f units, F M C shows %.1f", t, c) end,
  ["landing data"] = function() local v = g("laminar/B738/FMS/vref") if v == nil then return nil end return v > 80, "V ref not set" end,
  ["altimeters"] = function() local v = g("laminar/B738/EFIS/baro_set_std_pilot") if v == nil then return nil end return v == 0, "still on standard" end,
  ["pressurization"] = function()
    local la, de = g("laminar/B738/pressurization/knobs/landing_alt"), XACP_dest_elev and XACP_dest_elev()
    if la == nil or de == nil then return nil end
    return math.abs(la - de) <= 100, "land altitude not set" end,
}

local CHK_NAMES = {
  ["PRE-FLIGHT"] = "preflight", ["BEFORE START"] = "before start", ["BEFORE TAXI"] = "before taxi",
  ["BEFORE TAKEOFF"] = "before takeoff", ["AFTER TAKEOFF"] = "after takeoff", ["CLIMB"] = "after takeoff",
  ["DESCEND"] = "descent", ["APPROACH"] = "approach", ["LANDING"] = "landing",
  ["PARKING"] = "shutdown", ["SHUTDOWN"] = "shutdown", ["SECURE"] = "secure", ["TAXI"] = "before takeoff",
}

-- Boeing 737NG Normal Checklist, in flight order, with the flight phases where
-- each one can be read (see flight_phase): "CHECKLIST" alone = the next one due.
local CL_SEQ = { "preflight", "before start", "before taxi", "before takeoff", "after takeoff",
                 "descent", "approach", "landing", "shutdown", "secure" }
local CL_WHEN = {
  preflight = { [1] = true }, ["before start"] = { [1] = true, [2] = true },
  ["before taxi"] = { [3] = true, [4] = true }, ["before takeoff"] = { [3] = true, [4] = true },
  ["after takeoff"] = { [6] = true, [7] = true, [8] = true }, descent = { [6] = true, [7] = true, [8] = true },
  approach = { [7] = true, [8] = true, [9] = true }, landing = { [8] = true, [9] = true },
  shutdown = { [11] = true, [12] = true }, secure = { [12] = true },
}
local CL_DONE = {}
local CL = nil
-- a new flight (preflight procedure / checklist): the flight phases start again from the gate
function XACP_cl_reset()
  CL_DONE, XACP_NEXT_CL = {}, nil
  if on_ground() then S.flown, S.t_td = false, -1e9 end
end
local function cl_flush()                 -- the procedure's words that waited for the checklist
  for _, t in ipairs(XACP_DEFER or {}) do say(t) end
  XACP_DEFER = {}
end
function XACP_cl_abort() CL = nil cl_flush() end
function XACP_cl_active() return CL ~= nil end
local CL_PENDING = nil                    -- checklist asked while a procedure runs: read after it
-- go-around: the after takeoff, approach and landing checklists are due again
function XACP_cl_redo()
  for _, k in ipairs({ "after takeoff", "approach", "landing" }) do CL_DONE[k] = nil end
  XACP_NEXT_CL = nil
end

-- answers with the real values read in the cockpit (the file text is used when unknown)
local function num(r, i) local v = g(r, i) if v == nil then return nil end return math.floor(v + 0.5) end
local DET_NAME = { [0] = "up", "1", "2", "5", "10", "15", "25", "30", "40" }
local AB_NAME = { [0] = "R T O", [1] = "off", [2] = "1", [3] = "2", [4] = "3", [5] = "max" }
local function qnh_text()
  if g("laminar/B738/EFIS/baro_set_std_pilot") == 1 then return "standard" end
  local inhg = g("laminar/B738/EFIS/baro_sel_in_hg_pilot")
  if inhg == nil or inhg < 25 then return nil end
  if g("laminar/B738/EFIS_control/capt/baro_in_hpa") == 1 then return "Q N H " .. spell(math.floor(inhg * 33.8639 + 0.5)) end
  return spell(math.floor(inhg * 100 + 0.5))
end
local DYN = {
  ["fuel"] = function()
    local kg = g("laminar/B738/fuel/total_tank_kgs") or g("sim/flightmodel/weight/m_fuel_total")
    if kg == nil or kg <= 0 then return nil end
    return (math.floor(kg / 100 + 0.5) * 100) .. " kilos, pumps on"
  end,
  ["m c p"] = function()
    local s, h, a = num("laminar/B738/autopilot/mcp_speed_dial_kts"), num("laminar/B738/autopilot/mcp_hdg_dial"), num("laminar/B738/autopilot/mcp_alt_dial")
    if not (s and h and a) then return nil end
    return "V two " .. s .. ", heading " .. spell(string.format("%03d", h % 360)) .. ", altitude " .. a
  end,
  ["takeoff speeds"] = function()
    local v1, vr, v2 = num("laminar/B738/FMS/v1_set"), num("laminar/B738/FMS/vr_set"), num("laminar/B738/FMS/v2_set")
    if not (v1 and vr and v2) or v1 < 80 then return nil end
    return "V one " .. v1 .. ", V R " .. vr .. ", V two " .. v2
  end,
  ["flight instruments"] = function()
    local h, q = num("sim/cockpit2/gauges/indicators/heading_AHARS_deg_mag_pilot"), qnh_text()
    if not (h and q) then return nil end
    return "heading " .. spell(string.format("%03d", h % 360)) .. ", altimeter " .. q
  end,
  ["flaps"] = function(r)
    local v = g("laminar/B738/flt_ctrls/flap_lever")
    if v == nil then return nil end
    local d = math.floor(v * 8 + 0.5)
    if d == 0 then return "up, no lights" end
    return (DET_NAME[d] or "?") .. ", green light"
  end,
  ["stabilizer trim"] = function()
    local t = g("laminar/B738/flight_model/stab_trim_units")
    if t == nil then return nil end
    return string.format("%.1f units", t)
  end,
  ["pressurization"] = function()
    local la = g("laminar/B738/pressurization/knobs/landing_alt")
    if la == nil then return nil end
    return "land altitude " .. math.floor(la + 0.5)
  end,
  ["autobrake"] = function() local v = g("laminar/B738/autobrake/autobrake_pos") return v and AB_NAME[v] end,
  ["landing data"] = function()
    local vr, dh = num("laminar/B738/FMS/vref"), num("laminar/B738/pfd/dh_pilot")
    if not vr or vr < 80 then return nil end
    return "V ref " .. vr .. ", minimums " .. ((dh and dh > 0) and dh or "set")
  end,
  ["altimeters"] = function() local q = qnh_text() return q and (q .. ", set and cross checked") end,
  ["anti ice"] = function()
    local e = (g("laminar/B738/ice/eng1_heat_pos") or 0) > 0.5
    local w = (g("laminar/B738/ice/wing_heat_pos") or 0) > 0.5
    if e and w then return "engine and wing on" elseif e then return "engine on" elseif w then return "wing on" end
    return "off"
  end,
}

local function cl_find(key)
  for ph = 0, 12 do
    for n = 1, 9 do
      local c = load_checklist(ph, n)
      if not c then break end
      local t = c.title:lower():gsub("^%s+", ""):gsub("%s+$", "")
      if t == key .. " checklist" then c.key = key return c end
    end
  end
  return nil
end

local function cl_read(now)
  local it = CL.items[CL.i]
  if not it then
    say(CL.complete)
    if CL.key then
      CL_DONE[CL.key] = true
      if XACP_NEXT_CL == CL.key then XACP_NEXT_CL = nil end
      if CL.key == "secure" then CL_DONE = {} S.flown = false end   -- aircraft secured: next flight starts again
    end
    CL = nil
    cl_flush()
    return
  end
  say(it.ch)
  CL.t, CL.reads = now, (CL.reads or 0) + 1
  CL.waiting = true          -- the captain's answer is accepted only from now on
  CL.reading_i = CL.i        -- (an answer given while he says it is kept for this item)
end

local function cl_start(list, now)
  CL = list
  CL.i, CL.fail, CL.reads = 1, {}, 0
  gesture_play("CHECKLIST", function() return CL ~= nil end)
  say(list.title)
  CL.t = now + 2.5
  CL.pending_first = true
end

function native_checklist_call(s, now)
  if CL then log("checklist already running: '" .. s .. "' ignored") return end
  -- Boeing: the procedure first, then its checklist (never two voices at the same time)
  if XACP_flow_busy_main and XACP_flow_busy_main() then
    CL_PENDING = s
    log("checklist '" .. s .. "' will be read once the procedure is finished")
    return
  end
  -- asked while he is still talking ("... ready for the preflight checklist"): once he has finished
  if copilot_busy(now) then
    CL_PENDING = s
    log("checklist '" .. s .. "' will be read once the copilot has finished speaking")
    return
  end
  local name = s:gsub(" ?CHECKLIST$", "")
  local key
  local ph = flight_phase()
  -- the next one due: the one the last procedure asked for, else the first not done in the flight order
  local due
  if XACP_NEXT_CL and CL_WHEN[XACP_NEXT_CL] and CL_WHEN[XACP_NEXT_CL][ph] and not CL_DONE[XACP_NEXT_CL] then
    due = XACP_NEXT_CL
  else
    for _, k in ipairs(CL_SEQ) do
      if CL_WHEN[k][ph] and not CL_DONE[k] then due = k break end
    end
  end
  if name ~= "" and CHK_NAMES[name] then
    key = CHK_NAMES[name]                                   -- asked by name: read
    -- ... unless it is already done while another one is due now and the names sound alike
    -- ("before takeoff" heard "before taxi" once the before taxi checklist is complete)
    if CL_DONE[key] and due and due ~= key then
      local alike = (key:match("^(%a+)") == due:match("^(%a+)")) or not CL_WHEN[key][ph]
      if alike then
        log("checklist: '" .. key .. "' already complete, '" .. due .. "' is due: read instead")
        key = due
      end
    end
  else
    key = due
    if not key then say("no checklist due now, captain") return end
  end
  if key == "preflight" then XACP_cl_reset() end            -- a new flight starts
  local list = cl_find(key)
  if not list then say("no " .. key .. " checklist, captain") return end
  log("checklist: " .. key)
  cl_start(list, now)
end

-- an item is waiting for the captain's answer (anything he says is taken as the answer)
function XACP_cl_waiting(now) return CL ~= nil and CL.waiting and not copilot_busy(now) end

-- (copilot menu) the checklist due now, the one being read and its current item
function XACP_cl_due()
  local ph = flight_phase()
  if XACP_NEXT_CL and CL_WHEN[XACP_NEXT_CL] and CL_WHEN[XACP_NEXT_CL][ph] and not CL_DONE[XACP_NEXT_CL] then
    return XACP_NEXT_CL
  end
  for _, k in ipairs(CL_SEQ) do
    if CL_WHEN[k][ph] and not CL_DONE[k] then return k end
  end
  return nil
end
function XACP_cl_done(k) return CL_DONE[k] == true end
function XACP_cl_current()
  if not CL then return nil end
  local it = CL.items[CL.i]
  return CL.key, it and it.ch or nil, CL.i, #CL.items
end

-- the phrase talks about the checklist item being read (shares one of its words)
function XACP_cl_concerns(s)
  local it = CL and CL.items[CL.i]
  if not it then return false end
  local words = {}
  for wd in it.ch:upper():gmatch("%a+") do if #wd > 2 then words[wd] = true end end
  for wd in s:gmatch("%a+") do if words[wd] or words[wd .. "S"] or words[wd:gsub("S$", "")] then return true end end
  return false
end

-- force = no answer heard: the copilot checks the item himself and goes on
function native_checklist_answer(word, now, force)
  -- only once the item has been read and the copilot has finished speaking. Answered WHILE he
  -- says the item (seen in flight: CHECK clicked 15 times, each one dropped): the answer is
  -- kept and taken the moment he has finished - like a real captain answering on the go
  if not CL or not CL.waiting or copilot_busy(now) then
    if CL and not force and CL.waiting and CL.reading_i == CL.i then
      if not CL.early then log("checklist answer '" .. word .. "' kept until the item is read") end
      CL.early = word
      XACP_TOAST = { text = XACP_T("CHECK  (apres l'item)", "CHECK  (after the item)"), t = now, kind = "ok" }
      return
    end
    log("checklist answer '" .. word .. "' ignored (item not read yet)")
    return
  end
  CL.waiting, CL.early = false, nil
  local it = CL.items[CL.i]
  local chk = VERIFY[it.ch:lower()]
  local ok, why = true, nil
  if chk then ok, why = chk(it.resp:lower()) end
  if ok == false and not CL.fail[CL.i] and not force then
    CL.fail[CL.i] = true
    say(it.ch .. ", " .. why .. ", captain")
    CL.t = now + 3
    CL.waiting = true          -- waits for the captain to fix it (or to answer again)
    return
  end
  local dyn = DYN[it.ch:lower()]
  local resp = dyn and dyn(it.resp:lower()) or nil
  if resp == nil or resp == "" then resp = (it.resp ~= "" and it.resp or "checked") end
  -- a one / two word answer alone ("on", "set") is too short for the voice: the item is said with it
  local nw = select(2, resp:gsub("%S+", ""))
  if nw <= 2 then resp = it.ch .. ", " .. resp end
  say(resp .. ((ok == false) and ", noted" or ""))
  if force then log("checklist: no answer to '" .. it.ch .. "', item checked by the copilot") end
  CL.i, CL.reads = CL.i + 1, 0
  CL.t = now + 2
  CL.next_read = true
end

checklist_tick = function(now)
  if not CL and CL_PENDING and not (XACP_flow_busy_main and XACP_flow_busy_main()) and not copilot_busy(now) then
    local s = CL_PENDING
    CL_PENDING = nil
    native_checklist_call(s, now)                -- the procedure is finished: its checklist now
  end
  if not CL or now < (CL.t or 0) then return end
  if CL.pending_first or CL.next_read then
    -- the next item only once the copilot has FINISHED saying the previous answer, with a
    -- natural pause: otherwise the voice runs "window heat, on" and "probe heat" together
    if copilot_busy(now) or (XACP_TTS_ACTIVE and now - (XACP_SPEAK_END or 0) < 0.7) then return end
    CL.pending_first, CL.next_read = nil, nil
    cl_read(now)
    return
  end
  -- an answer given while he was reading the item: taken now that he has finished
  if CL.early and XACP_cl_waiting(now) then
    native_checklist_answer(CL.early, now)
    return
  end
  -- no answer for 15 s (and the captain is not speaking right now)
  if CL.waiting and now - CL.t > 15 and not copilot_busy(now) and now - (XACP_LAST_HEARD or -1e9) > 4 then
    -- no answer: the item is read once more, then the copilot checks it himself and goes on
    if (CL.reads or 0) < 2 then cl_read(now) else native_checklist_answer("(no answer)", now, true) end
  end
end

-- returns true (handled), false (XAnim phrase, nothing to do) or nil (not an XAnim phrase)
local function xanim_phrase(s, core, now)
  -- checklist call / item response
  if s:match("CHECKLIST$") then
    if NATIVE then native_checklist_call(s, now) return true end
    if press(XA .. "Checklist_Proc") then chk_active, chk_last = true, now end
    return true
  end
  if CHK_WORDS[s] and NATIVE then native_checklist_answer(s, now) return true end
  -- during a checklist, "CHECK ..." is the answer ("check" heard "CHECK QNH" in flight: its last
  -- consonant taken for a "Q"), never an order
  if NATIVE and CL and s:match("^CHECK ") and not s:match("CHECKLIST") then
    native_checklist_answer("CHECK", now)
    return true
  end
  -- during a checklist, what the captain says to the item is his answer (even misheard),
  -- but a lone unrelated word ("1", "WHEEL": cockpit noise) is not an answer
  if NATIVE and XACP_cl_waiting(now) then
    local nw, chk = 0, false
    for wd in s:gmatch("%S+") do nw = nw + 1 if CHK_WORDS[wd] then chk = true end end
    if chk or nw >= 2 or XACP_cl_concerns(s) then native_checklist_answer(s, now)
    else log("checklist: '" .. s .. "' not taken as an answer") end
    return true
  end
  -- ... and a phrase about the item being read ("FLAPS 5 GREEN LIGHT") is never an order
  if NATIVE and XACP_cl_concerns(s) then native_checklist_answer(s, now) return true end
  if CHK_WORDS[s] then
    if chk_active and now - math.max(xanim_talk_t, chk_last) > 25 then chk_active = false end
    -- answer only once the copilot has finished reading the item (not his own voice)
    if chk_active and now - xanim_talk_t > 0.8 and now - math.max(xanim_talk_t, chk_last) < 20 then
      press(XA .. "Checklist_Proc")
      chk_last = now
    end
    return true
  end

  local flp = s:match("^FLAPS? (.+)$")
  if flp then
    -- only "UP" or a number: "FLAPS CHECK", "FLAPS GREEN LIGHT" must never move the lever
    if flp ~= "UP" and not flp:match("^[%d ]+$") then say("say again flaps, captain") return true end
    local det = 0                                            -- "UP" = 0 ; "20 5" = 25
    if flp ~= "UP" then for tok in flp:gmatch("%d+") do det = det + tonumber(tok) end end
    set_flaps(det)
    return true
  end

  local gear = s:match("GEAR (%u+)$")
  if gear == "UP" or gear == "DOWN" then set_gear(gear == "DOWN") return true end
  if s == "SAY AGAIN" then                     -- a key word with an implausible value: nothing set
    -- said a moment later: the engine's second reading (Whisper) may still understand the phrase
    if now - (XACP_SAYAGAIN_T or -1e9) > 10 then XACP_SAYAGAIN_DUE = now + (VOSK and 2.0 or 0) end
    return true
  end
  if s == "TAKEOFF BRIEFING" then XACP_briefing("takeoff") return true end
  if s == "APPROACH BRIEFING" then XACP_briefing("approach") return true end
  if s == "FUEL CHECK" then XACP_fuel_check() return true end
  if s == "GO AROUND" then
    if on_ground() then return true end
    XACP_go_around(now)
    return true
  end

  if s == "AUTOPILOT" then
    if NATIVE then
      voice_task("voice", s_touch({ { function() return (g("laminar/B738/autopilot/cmd_a_status") or 0) > 0.5 end,
        function() press("laminar/B738/autopilot/cmd_a_press") return true end, "CMD_A" } }), "command A")
    elseif not press(XA .. "AutoPilot_CMD_A") then press("laminar/B738/autopilot/cmd_a_press") say("command A") end
    return true
  end
  if s == "START ENGINES" then
    if not on_ground() then return true end
    if NATIVE then XACP_flow("engine_start")
    else press(XA .. "Eng_Start_Proc") end
    return true
  end
  if s:match("PUSHBACK$") then
    say("ground, flight deck, we are ready for pushback")
    press("BetterPushback/start")
    return true
  end
  if s == "LEFT CLEAR" then say("right side clear") return true end
  if s == "CLEARED FOR TAKEOFF" or s == "CLEARED TO LAND" then     -- ATC clearance: read back + checks
    if XACP_atc then XACP_atc(s, now) end
    return true
  end
  if s == "TAKEOFF" or s == "TAKEOFF THRUST" then
    local thr = g("sim/cockpit2/engine/actuators/throttle_ratio_all") or 0
    local gs = (g("sim/flightmodel/position/groundspeed") or 0) * 1.943844
    if not on_ground() then return true end
    if pbrake_set() then say("parking brake is set, captain") return true end
    if gs > 40 then return true end                                  -- already rolling fast
    if thr > 0.5 then say("thrust already set, captain") return true end
    -- 1) XAnimCopilot's takeoff thrust (gesture on the thrust levers + TOGA)
    if NATIVE then
      if (g("laminar/B738/autopilot/autothrottle_arm_pos") or 1) < 0.5 then say("autothrottle not armed, captain") return true end
      voice_task("voice", s_touch({ { nil, function() press("laminar/B738/autopilot/left_toga_press") return true end, "TOGA" } }), nil)
      -- line-up items not done yet (lights, strobes, TA/RA): the FO does them right after
      if (g("laminar/B738/switch/land_lights_left_pos") or 1) < 0.5 then XACP_flow("lineup", true) end
      return true
    end
    press(XA .. "Takeoff_TOGA")
    -- 2) if the levers have not moved 4 s later, press TO/GA ourselves (A/T must be armed)
    voice_task("voice", {
      function(F)
        F.t0 = F.t0 or (g("sim/time/total_running_time_sec") or 0)
        if (g("sim/cockpit2/engine/actuators/throttle_ratio_all") or 0) > 0.3 then return true end
        if (g("sim/time/total_running_time_sec") or 0) - F.t0 < 4 then return false end
        if (g("laminar/B738/autopilot/autothrottle_arm_pos") or 1) < 0.5 then
          say("autothrottle not armed, captain")
        elseif press("laminar/B738/autopilot/left_toga_press") then
          say("takeoff thrust")
          log("takeoff: XAnimCopilot did not react, TO/GA pressed")
        end
        return true
      end,
    }, nil)
    return true
  end
  if s == "SPEED" or s == "SPEED CHECK" then speed_report() return true end
  if s == "WIND" or s == "CONDITION" or s == "WIND CONDITION" then wind_report() return true end
  if s == "ALTIMETER" then altimeter_report() return true end
  if s == "STATUS" then status_report() return true end
  if s:find("JOKE", 1, true) and XACP_tell_joke then XACP_tell_joke(true) return true end   -- "tell me a joke"
  if s == "BATTERY" then return true end

  -- MCP values (same dials XAnimCopilot turns)
  local hdg = core:match("^HEADING ([%d ]+)$")
  if hdg then
    local v = tonumber(digits(hdg))
    if v and v <= 360 then
      add_dial("hdg", "laminar/B738/autopilot/mcp_hdg_dial", "laminar/B738/autopilot/heading_up", "laminar/B738/autopilot/heading_dn", v % 360, true, 1)
      XACP_dial_with_hand("hdg", "MCP_HDG", 3)                              -- about 30 degrees per second
      say("heading " .. spell(string.format("%03d", v)) .. " set")
    end
    return true
  end
  local spd = core:match("^SPEED ([%d ]+)$")
  if spd then
    local v = tonumber(digits(spd))
    local cur = g("laminar/B738/autopilot/mcp_speed_dial_kts") or 0
    if cur > 0 and cur < 2 then say("speed window is in mach, captain") return true end
    if v and v >= 100 and v <= 340 then
      add_dial("spd", "laminar/B738/autopilot/mcp_speed_dial_kts", "sim/autopilot/airspeed_up", "sim/autopilot/airspeed_down", v, false, 1)
      XACP_dial_with_hand("spd", "MCP_SPD", 2)                              -- about 20 kt per second
      say("speed " .. spell(v) .. " set")
    end
    return true
  end
  -- V/S: "VERTICAL SPEED [MINUS|PLUS] n" (canonical()); the V/S mode pressed first when it is off
  -- (Zibo then sets the wheel to the current V/S: the value is written a moment later). Not yet
  -- verified live on the Zibo.
  local vsg, vsn = core:match("^VERTICAL SPEED (%u*) ?(%d+)$")
  if vsn then
    local n, v = tonumber(vsn), tonumber(vsn)
    if vsg == "MINUS" then v = -n
    elseif vsg == "" and n > 0 then                                 -- climb or descent: towards the MCP altitude
      local tgt = g("laminar/B738/autopilot/mcp_alt_dial") or 0
      local alt = g("sim/cockpit2/gauges/indicators/altitude_ft_pilot") or 0
      if math.abs(tgt - alt) < 250 then say("say again, climb or descent?") return true end
      if tgt < alt then v = -n end
    end
    if on_ground() then say("unable, we are on the ground") return true end
    local need = (g("laminar/B738/autopilot/vs_status") or 0) < 0.5
    voice_task("voice", { function(F)
      local t = g("sim/time/total_running_time_sec") or 0
      if not F.vs_t then F.vs_t = t if need then press("laminar/B738/autopilot/vs_press") end return false end
      if t - F.vs_t < 0.4 then return false end
      set_ref("sim/cockpit2/autopilot/vvi_dial_fpm", v)
      return true
    end }, "vertical speed " .. (v < 0 and "minus " or (v > 0 and "plus " or "")) .. math.abs(v) .. " set")
    return true
  end
  -- knobs turned by the copilot's hand: pressurization FLT ALT / LAND ALT, minimums, baro.
  -- The value is written directly at the end if the knob did not get there.
  local function knob(key, gkey, refname, up, dn, v, step, rate, tol)
    return function(F)
      if not F.dl then
        if g(refname) == nil then return true end
        add_dial(key, refname, up, dn, v, false, step, 15)
        if gkey then XACP_dial_with_hand(key, gkey, rate) elseif dials[key] then dials[key].rate = rate end
        F.dl = v
      end
      if dials[key] then F.fast = true return false end
      if math.abs((g(refname) or v) - v) > tol then set_ref(refname, v) end
      return true
    end
  end
  local fa = core:match("^FLT ALT (%d+)$")
  if fa then
    local v = math.floor(tonumber(fa) / 500 + 0.5) * 500
    if v < 1000 or v > 42000 then say("check flight altitude, captain") return true end
    voice_task("voice", knob("fltalt", "FLT_ALT", "sim/cockpit/pressure/max_allowable_altitude",
      "laminar/B738/knob/flt_alt_press_up", "laminar/B738/knob/flt_alt_press_dn", v, 500, 4, 25), "flight altitude " .. v .. " set")
    return true
  end
  local la = core:match("^LAND ALT (%d+)$")
  if la then
    local v = math.floor(tonumber(la) / 50 + 0.5) * 50
    if v > 14000 then say("check landing altitude, captain") return true end
    voice_task("voice", knob("landalt", "LAND_ALT", "laminar/B738/pressurization/knobs/landing_alt",
      "laminar/B738/knob/land_alt_press_up", "laminar/B738/knob/land_alt_press_dn", v, 50, 4, 25), "landing altitude " .. v .. " set")
    return true
  end
  local mn = core:match("^MINIMUMS (%d+)$")
  if mn then
    local v = tonumber(mn)
    if v > 15000 then say("check minimums, captain") return true end
    voice_task("voice", {
      knob("mins_c", nil, "laminar/B738/pfd/dh_pilot", "laminar/B738/pfd/dh_pilot_up", "laminar/B738/pfd/dh_pilot_dn", v, 10, 8, 4),
      knob("mins_f", "MINS_FO", "laminar/B738/pfd/dh_copilot", "laminar/B738/pfd/dh_copilot_up", "laminar/B738/pfd/dh_copilot_dn", v, 10, 8, 4) },
      "minimums " .. v .. " set, both sides")
    return true
  end
  local qn = core:match("^QNH (%d+)$")
  if qn then
    local n = tonumber(qn)
    local inhg = (n < 2000) and (n / 33.8639) or (n / 100)
    local spoken = (n < 2000) and ("Q N H " .. spell(n)) or ("altimeter " .. spell(n))
    voice_task("voice", {
      knob("baro_c", nil, "laminar/B738/EFIS/baro_sel_in_hg_pilot", "laminar/B738/pilot/barometer_up", "laminar/B738/pilot/barometer_down", inhg, 0.01, 4, 0.006),
      knob("baro_f", "BARO_FO", "laminar/B738/EFIS/baro_sel_in_hg_copilot", "laminar/B738/copilot/barometer_up", "laminar/B738/copilot/barometer_down", inhg, 0.01, 4, 0.006) },
      spoken .. " set, both sides")
    return true
  end
  local alt = core:match("^ALTITUDE ([%d ]+)$")          -- digits only ("ALTITUDE HOLD MODE" is a mode)
  if alt then
    local v = alt_from_tokens(alt)
    v = math.floor(v / 100 + 0.5) * 100
    if v >= 100 and v <= 41000 then
      add_dial("alt", "laminar/B738/autopilot/mcp_alt_dial", "laminar/B738/autopilot/altitude_up", "laminar/B738/autopilot/altitude_dn", v, false, 100, 15)
      XACP_dial_with_hand("alt", "MCP_ALT", 6)                              -- about 6000 ft per second
      say("altitude " .. v .. " set")
    end
    return true
  end
  local sq = core:match("^TRANSPONDER ([0-7] [0-7] [0-7] [0-7])$")
  if sq then
    local code = tonumber(digits(sq))
    if set_ref("sim/cockpit/radios/transponder_code", code) then
      gesture_play("XPDR")
      say("squawk " .. spell(digits(sq)))
    end
    return true
  end
  return nil
end

-- Returns true when the phrase was an XAnimCopilot+ command.
sr_handle = function(s, now)
  -- normalise "1 2 3. 4 5" / "1 2 3 .4 5" to "1 2 3 . 4 5"
  s = s:gsub("(%d)%s*%.%s*(%d)", "%1 . %2")
  s = s:gsub("I%.L%.S%. ", "LOCALIZER ")                    -- "SET ILS 1 0 8 . 7" = "SET LOCALIZER ..."
  local armed = s:match("^ARM (.+)$")                         -- "ARM APPROACH" = "APPROACH MODE"
  if armed then s = armed .. " MODE" end
  local core = s:gsub("^SET ", ""):gsub("^ACTIVE ", "")

  -- single speech engine: XAnimCopilot's own phrases are handled here too
  if P.handle_xanim_phrases then
    local done = xanim_phrase(s, core, now)
    if done ~= nil then return done end
  end

  if AIR_BLOCKED[s] and not on_ground() then
    say("unable in flight, captain")
    return true
  end

  if VOICE_FLOWS[s] then
    local name = VOICE_FLOWS[s]
    -- only the procedures that change many systems on the ground ask to be repeated
    local heavy = (name == "preflight" or name == "shutdown" or name == "secure")
    if not P.voice_confirm_flows or not heavy or (confirm_req and confirm_req[1] == s and now - confirm_req[2] < 25) then
      confirm_req = nil
      XACP_flow(name)
    else
      -- refuse at once if the phase is wrong or the aircraft has no power (it used to ask
      -- "confirm preflight flow?" in a cold and dark cockpit), otherwise ask for confirmation
      local guard = FLOW_GUARD[name]
      local msg = (guard and guard()) or ((name == "preflight" or name == "before_start") and need_power())
      if msg then
        say(msg)
      else
        confirm_req = { s, now }
        say("confirm " .. s:lower() .. "?")
      end
    end
    return true
  end

  local m = VOICE_MODES[core]
  if m then
    if NATIVE then voice_task("voice", s_touch({ { nil, function() press(m[1]) return true end, m[3] } }), m[2])
    elseif press(m[1]) then say(m[2]) end
    return true
  end

  local what, st = s:match("^(.+) LIGHTS (%u+)$")
  if what and (st == "ON" or st == "OFF") then
    if what == "RUNWAY" then what = "RUNWAY TURNOFF" end
    local on = (st == "ON")
    -- "ON" and "OFF" are easily confused by the engine: asking for the state the
    -- light is already in almost always means it was misheard -> do the opposite.
    local cur = light_is_on(what)
    if P.lights_smart_toggle and cur ~= nil and cur == on then
      on = not on
      log("lights: '" .. s .. "' but already " .. st .. " -> switching " .. (on and "ON" or "OFF"))
    end
    local steps = light_steps(what, on)
    -- animated actions are announced by XAnimCopilot itself (speechtexts.txt): no double callout
    local ack = what:lower() .. " lights " .. (on and "on" or "off")
    if P.animate and ANIMATED[what] and not NATIVE then ack = nil end
    if steps then voice_task("voice", steps, ack) return true end
  end

  what, st = s:match("^(.+) (%u+)$")
  if what and (st == "ON" or st == "OFF") then
    -- already in the requested state: say so (the captain will hear if ON/OFF was misheard)
    local sr = SYS_REF[what]
    local v = sr and g(sr[1])
    if v ~= nil and ((st == "ON") == (v >= sr[2] - 0.01)) then
      say((SPOKEN[what] or what:lower()) .. " already " .. st:lower() .. ", captain")
      return true
    end
    local steps = system_steps(what, st == "ON")
    local ack = (SPOKEN[what] or what:lower()) .. " " .. st:lower()
    if P.animate and ANIMATED[what] and not NATIVE then ack = nil end
    if steps then voice_task("voice", steps, ack) return true end
  end

  -- APU: XAnimCopilot's own commands (gesture + its own callout)
  if s == "A.P.U. START" then
    if not press("XAnimCopilot/Actions/APU_Start") then
      -- on the ground, engines stopped: the APU then takes the electrical load (APU GEN ON)
      local n2 = math.max(g("laminar/B738/engine/indicators/N2_percent_1") or 0, g("laminar/B738/engine/indicators/N2_percent_2") or 0)
      -- FCOM: a left main tank fuel pump ON for the APU start (fuel under pressure, no suction feed)
      local lp = "laminar/B738/fuel/fuel_tank_pos_lft2"
      local steps = {}
      if (g(lp) or 1) < 0.5 then
        steps[1] = s_touch({ { is_on(lp, true), s_toggle(lp, 1, TS .. "fuel_pump_lft2"), "FUEL_LFT2" } })
        steps[2] = s_say("left aft fuel pump on")
      end
      for _, st in ipairs(concat(A_apu(true))) do steps[#steps + 1] = st end
      if on_ground() and n2 < 50 and XACP_apu_gens_steps then
        -- APU generators, then APU bleed for the air conditioning (engines stopped: no dual bleed)
        for _, st in ipairs(XACP_apu_gens_steps(true)) do steps[#steps + 1] = st end
      end
      say("starting A P U")
      voice_task("voice", steps, nil)
    end
    return true
  elseif s == "A.P.U. OFF" then
    if not press("XAnimCopilot/Actions/APU_Off") then
      voice_task("voice", A_apu(false), "A P U off")
    end
    return true
  end

  local ab = s:match("^AUTOBRAKE (.+)$")
  if ab and AUTOBRAKE_POS[ab] then
    local st = s_rotate("laminar/B738/autobrake/autobrake_pos", AUTOBRAKE_POS[ab], "laminar/B738/knob/autobrake_up", "laminar/B738/knob/autobrake_dn", 7)
    voice_task("voice", NATIVE and s_touch({ { is_val("laminar/B738/autobrake/autobrake_pos", AUTOBRAKE_POS[ab]), st, "AUTOBRAKE" } }) or st,
      "autobrake " .. AUTOBRAKE_SAY[ab])
    return true
  end

  if s == "TRANSPONDER STANDBY" or s == "TRANSPONDER T.CAS" then
    local target = (s == "TRANSPONDER STANDBY") and 1 or 5
    voice_task("voice", A_tcas(target), (target == 1) and "transponder standby" or "T A R A")
    return true
  end

  local crs = core:match("^COURSE ([%d ]+)$")
  if crs then
    local v = tonumber(digits(crs))
    if v and v >= 0 and v <= 360 then
      set_course(v % 360)
      local d1, d2 = dials.crs1, dials.crs2
      local h = gesture_play("MCP_CRS", function() return (d1 ~= nil and dials.crs1 == d1) or (d2 ~= nil and dials.crs2 == d2) end)
      for _, k in ipairs({ "crs1", "crs2" }) do if dials[k] then dials[k].gate, dials[k].rate = h, 3 end end
      say("course " .. digits(crs):gsub("(%d)", "%1 ") .. "set")
    end
    return true
  end

  local li, ld = core:match("^LOCALIZER ([%d ]+) %. ([%d ]+)$")
  if li then
    local mhz, dec = tonumber(digits(li)), digits(ld) .. "00"
    if mhz and mhz >= 108 and mhz <= 117 then
      local hz10 = mhz * 100 + tonumber(dec:sub(1, 2))
      -- the copilot tunes both receivers (NAV1 captain + NAV2 first officer) for the ILS
      gesture_play("RADIO")                          -- hand to the radio panel (pedestal)
      local ok1 = tune_mmr("cpt", "mmr1", hz10)
      local ok2 = tune_mmr("fo", "mmr2", hz10)
      if not ok1 and set_ref("sim/cockpit2/radios/actuators/nav1_standby_frequency_hz", hz10) then
        press("sim/radios/nav1_standy_flip")
        ok1 = true
      end
      if ok1 or ok2 then say("I L S " .. digits(li):gsub("(%d)", "%1 ") .. "decimal " .. dec:sub(1, 2):gsub("(%d)", "%1 ") .. "set, both sides")
      else say("unable to tune, captain") end
    else
      say("check frequency, captain")
    end
    return true
  end

  local ci, cd = core:match("^%u+ 1 ([%d ]+) %. ([%d ]+)$")
  if ci and (core:sub(1, 6) == "RADIO " or core:sub(1, 5) == "COMM ") then
    local mhz, dec = tonumber("1" .. digits(ci)), digits(cd) .. "000"
    if mhz and mhz >= 118 and mhz <= 137 then
      local khz = mhz * 1000 + tonumber(dec:sub(1, 3))
      gesture_play("RADIO")
      if set_ref("sim/cockpit2/radios/actuators/com1_standby_frequency_khz", khz) then
        press("sim/radios/com1_standy_flip")
        say("com one set")
      end
    end
    return true
  end

  return false  -- XAnimCopilot phrase or noise: nothing to do here
end
end

---------------------------------------------------------------------------
-- BOEING 737NG NORMAL PROCEDURES (First Officer / Pilot Monitoring), FCOM order
--   PREFLIGHT > BEFORE START > ENGINE START > BEFORE TAXI > BEFORE TAKEOFF >
--   LINE UP > AFTER TAKEOFF > 10 000 ft > DESCENT > APPROACH > LANDING >
--   AFTER LANDING > SHUTDOWN > SECURE
-- Each procedure follows the FO's real scan (overhead top to bottom and left
-- to right, then glareshield, forward panel, pedestal), ONE gesture per panel,
-- switches already in place are skipped. Each one ends with "ready for the ...
-- checklist": the next CHECKLIST call reads that one.
---------------------------------------------------------------------------
do
local AIR = "laminar/B738/air/"
local AB  = "laminar/B738/autobrake/autobrake_pos"
LIB.SWL = "laminar/B738/switch/"
local function now_t() return g("sim/time/total_running_time_sec") or 0 end
local function n2(e) return g("laminar/B738/engine/indicators/N2_percent_" .. e) or 0 end
local function apu_running() return (g("sim/cockpit2/electrical/APU_N1_percent") or 0) > 95 end
local TO_IDX = { [1] = 1, [2] = 2, [5] = 3, [10] = 4, [15] = 5, [25] = 6 }
local function NOP() return true end

-- destination elevation (FMC), for the LAND ALT
function XACP_dest_elev()
  local a = g("laminar/B738/fms/dest_runway_alt")
  if a == nil or a <= -900 then a = g("laminar/B738/fms/des_icao_alt") end
  if a == nil or a <= -900 or a > 14000 then return nil end
  return math.floor(a / 50 + 0.5) * 50
end

-- the hand goes on each control of the list (TOUCH frames), the control moves under the finger
local function panel(items) return s_touch(items) end
local function I_tog(r, t, cmd, id) return { is_val(r, t), s_toggle(r, t, cmd), id } end
local function I_rot(r, t, up, dn, n, id) return { is_val(r, t), s_rotate(r, t, up, dn, n or 6), id } end
local function I_cmd(r, t, cmd, id) return { is_val(r, t), s_cmd_if(r, t, cmd), id } end
local function I_press(done_fn, cmd, id) return { done_fn, function() press(cmd) return true end, id } end

local function s_ready(key, text)
  return function() XACP_NEXT_CL = key flow_say(text) return true end
end
local function s_call(fn) return function() fn() return true end end
local function s_wait(cond, timeout, fail_msg)
  return function(F)
    F.w0 = F.w0 or now_t()
    if cond() then return true end
    if now_t() - F.w0 > timeout then
      if fail_msg then say(fail_msg) F.abort = true end
      return true
    end
    return false
  end
end

-- knob turned by the copilot's hand (LAND ALT, FLT ALT): the finger on the knob while it turns
local function s_dial(key, gkey, refname, up, dn, target_fn, rate)
  return function(F)
    if not F.dl then
      local tgt, v = target_fn(), g(refname)
      if tgt == nil or v == nil or math.abs(v - tgt) < 25 then return true end
      add_dial(key, refname, up, dn, tgt, false, 50, 10)
      if NATIVE then XACP_dial_with_hand(key, gkey, rate) else dials[key].rate = rate end
      F.dl = tgt
    end
    if dials[key] then F.fast = true return false end
    local v = g(refname)
    if v and math.abs(v - F.dl) >= 25 then set_ref(refname, F.dl) end
    return true
  end
end

-- panels ------------------------------------------------------------------
local function P_irs(t)
  return panel({ I_rot(TS .. "irs_left", t, TS .. "irs_L_right", TS .. "irs_L_left", 4, "IRS_L"),
                 I_rot(TS .. "irs_right", t, TS .. "irs_R_right", TS .. "irs_R_left", 4, "IRS_R") })
end
-- YAW DAMPER ON. In the Level Up the switch falls back OFF while the IRS are not awake: with wait,
-- the copilot first waits (15 s max) for them - already in NAV before the flow (XACP_IRS_WAS_NAV,
-- aligned or aligning), or ALIGN light on after the switch to NAV. Hydraulic B is not needed.
local function P_yaw_damper(wait)
  local st = panel({ I_tog(TS .. "yaw_dumper_pos", 1, TS .. "yaw_dumper", "YAW_DAMPER") })
  if not wait then return st end
  return concat(s_wait(function()
    if (g(TS .. "irs_left") or 0) < 2 or (g(TS .. "irs_right") or 0) < 2 then return false end
    return XACP_IRS_WAS_NAV or (g("laminar/B738/annunciator/irs_align_left") or 0) > 0.5
  end, 15, nil), st)
end
local function P_start_sw(t)   -- 1 = OFF, 2 = CONT (absolute commands: never through GRD)
  local cmd = (t == 2) and "_start_cont" or "_start_off"
  return panel({ I_cmd("laminar/B738/engine/starter1_pos", t, "laminar/B738/rotary/eng1" .. cmd, "START1"),
                 I_cmd("laminar/B738/engine/starter2_pos", t, "laminar/B738/rotary/eng2" .. cmd, "START2") })
end
-- 0 = OFF, 1 = ARMED. The switch is under a guard (button_switch_cover09, its position
-- button_switch/cover_position[9]: 0 down, 1 up) that holds it on ARMED: to move it the guard is
-- lifted first; on ARMED the guard is closed over it again, WHOEVER lifted it (seen in the sim: the
-- secure flow leaves it up with the switch OFF; at the next preflight the switch went back to ARMED
-- without touching the guard, and the guard stayed open). OFF (secure): the guard stays up.
local function P_emer_exit(t)
  local r, cover = TS .. "emer_exit_lights", "laminar/B738/button_switch_cover09"
  local function guard() return g("laminar/B738/button_switch/cover_position", 9) end   -- (nil: not known)
  local turn = s_rotate(r, t, TS .. "emer_exit_lights_up", TS .. "emer_exit_lights_dn", 3)
  local st = function(F)
    local v = g(r)
    if v == nil then return true end
    local gv = guard()
    if math.abs(v - t) < 0.01 then
      if t == 1 and cmd_ok(cover) and ((gv and gv > 0.5) or (gv == nil and F.cover_open and not F.cover_shut)) then
        if not F.cover_shut then press(cover) F.cover_shut = now_t() return false end   -- guard closed on ARMED
      end
      if t == 1 and F.cover_shut and gv and gv > 0.05 and now_t() - F.cover_shut < 3 then return false end  -- (it swings down)
      return true
    end
    -- the switch must move: the guard (down) is lifted first
    if gv ~= nil and gv < 0.5 and not F.cover_open and cmd_ok(cover) then
      press(cover)
      F.cover_open, F.tries, F.last_v, F.swap = true, 0, nil, false
      return false
    end
    if turn(F) then                                               -- rotation gave up: the guard was down
      if F.cover_open or not cmd_ok(cover) then log("could not set " .. r) return true end
      press(cover)
      F.cover_open, F.tries, F.last_v, F.swap = true, 0, nil, false
    end
    return false
  end
  -- done: the switch where it should be, and on ARMED its guard closed
  local function done()
    local v = g(r)
    if v == nil then return true end
    if math.abs(v - t) >= 0.01 then return false end
    local gv = guard()
    return t ~= 1 or gv == nil or gv < 0.5
  end
  return panel({ { done, st, "EMER_EXIT" } })
end
function LIB.P_iso_auto()
  return panel({ I_rot(AIR .. "isolation_valve_pos", 1, TS .. "iso_valve_up", TS .. "iso_valve_dn", 3, "ISO") })
end
-- air conditioning panel in ONE pass of the hand (L pack, isolation valve, R pack: left to right),
-- instead of packs then a second trip back over the packs for the isolation valve
local function P_packs_iso(pack_t)
  return panel({
    I_rot("laminar/B738/air/l_pack_pos", pack_t, TS .. "l_pack_up", TS .. "l_pack_dn", 4, "PACK_L"),
    I_rot(AIR .. "isolation_valve_pos", 1, TS .. "iso_valve_up", TS .. "iso_valve_dn", 3, "ISO"),
    I_rot("laminar/B738/air/r_pack_pos", pack_t, TS .. "r_pack_up", TS .. "r_pack_dn", 4, "PACK_R") })
end
local function P_bleeds_on()
  return panel({ I_tog(TS .. "bleed_air_1_pos", 1, TS .. "bleed_air_1", "BLEED1"), I_tog(TS .. "bleed_air_2_pos", 1, TS .. "bleed_air_2", "BLEED2") })
end
local function P_apu_bleed(t)
  return panel({ I_tog(TS .. "bleed_air_apu_pos", t, TS .. "bleed_air_apu", "APU_BLEED") })
end
local function P_autobrake(t) return panel({ I_rot(AB, t, "laminar/B738/knob/autobrake_up", "laminar/B738/knob/autobrake_dn", 7, "AUTOBRAKE") }) end
-- engine-driven hydraulic pumps: ON from the preflight (FCOM: ENG pumps ON, ELEC pumps OFF until before start)
local function P_eng_hyd(t)
  return panel({ I_tog(TS .. "hydro_pumps1_pos", t, TS .. "hydro_pumps1", "ENG_HYD1"),     -- (the outer switches)
                 I_tog(TS .. "hydro_pumps2_pos", t, TS .. "hydro_pumps2", "ENG_HYD2") })
end
local function P_recall()
  -- RECALL is HELD about a second (the annunciators only show while it is pressed: a one-frame
  -- press showed nothing); it lights the six-pack on purpose: no "master caution" call for it
  local cmd = "laminar/B738/push_button/fo_six_pack"
  return panel({ { nil, function(F)
    local now = now_t()
    XACP_RECALL_T = now
    if not F.rc_t then F.rc_t = now command_begin(cmd) XACP_HELD_CMD = cmd return false end
    if now - F.rc_t < 0.9 then return false end
    command_end(cmd)
    XACP_HELD_CMD, F.rc_t = nil, nil
    return true
  end, "RECALL" } })
end
-- ELECTRICAL (who powers the buses). laminar/B738/electrical/apu_power_bus1/2 = 1 when the APU
-- generator powers that bus; annunciator gen_off_bus1/2 = 1 while engine generator N is not on it.
local function apu_on_bus(i) return (g("laminar/B738/electrical/apu_power_bus" .. i) or 0) > 0.5 end
local function gen_on_bus(i) return (g("laminar/B738/annunciator/gen_off_bus" .. i) or 1) < 0.5 and not apu_on_bus(i) end
local function P_gens_on()
  return concat({ panel({
    I_press(function() return gen_on_bus(1) end, TS .. "gen1_dn", "GEN1"),
    I_press(function() return gen_on_bus(2) end, TS .. "gen2_dn", "GEN2") }) },
    { s_wait(function() return gen_on_bus(1) and gen_on_bus(2) end, 6, nil) })    -- the transfer is done
end
-- APU ready for its generators (Boeing: the blue APU GEN OFF BUS light is on), for 5 s: not as soon
-- as it reaches 95 % (the user saw the transfer come too early)
local apu_ready_t = nil
function XACP_apu_ready()
  local l = g("laminar/B738/annunciator/apu_gen_off_bus")
  local on
  if l ~= nil then on = l > 0.5 and apu_running() else on = apu_running() end
  if not on then apu_ready_t = nil return false end
  apu_ready_t = apu_ready_t or now_t()
  return now_t() - apu_ready_t >= 5
end
-- APU generators ON once the APU is ready (it becomes the main power: GPU / battery relieved);
-- with_bleed (on the ground, engines stopped): APU bleed ON too, for the air conditioning
-- Waits for the APU as long as it is really starting (seen in flight: a cold APU took more than
-- the old fixed 150 s, and "A P U did not start" was called while it was spooling up):
--   * ready (blue light 5 s, or its generators already on the bus) -> go on
--   * APU FAULT light -> "A P U fault"; no rotation at all after 60 s -> "did not start"
--   * at speed for 25 s without the blue light -> go on anyway (the light is not everything)
--   * still turning: up to 6 minutes, never a false alarm
local function s_wait_apu()
  return function(F)
    local now = now_t()
    F.w0 = F.w0 or now
    if XACP_apu_ready() or (apu_on_bus(1) and apu_on_bus(2)) then return true end
    local n1 = g("sim/cockpit2/electrical/APU_N1_percent") or 0
    if (g("laminar/B738/annunciator/apu_fault") or 0) > 0.5 and now - F.w0 > 5 then
      say("A P U fault, captain") F.abort = true return true
    end
    if n1 > 95 then F.apu_speed_t = F.apu_speed_t or now else F.apu_speed_t = nil end
    if F.apu_speed_t and now - F.apu_speed_t > 25 then return true end
    if (n1 < 3 and now - F.w0 > 60) or now - F.w0 > 360 then
      say("A P U did not start, captain") F.abort = true return true
    end
    return false
  end
end
function XACP_apu_gens_steps(with_bleed)
  local tail = with_bleed and concat(P_apu_bleed(1), s_say("A P U bleed on")) or {}
  return concat(
    { s_wait_apu() },
    { panel({ I_press(function() return apu_on_bus(1) end, TS .. "apu_gen1_dn", "APU_GEN1"),
              I_press(function() return apu_on_bus(2) end, TS .. "apu_gen2_dn", "APU_GEN2") }) },
    { s_wait(function() return apu_on_bus(1) and apu_on_bus(2) end, 6, nil),
      s_call(function()
        if apu_on_bus(1) and apu_on_bus(2) then say("A P U generators on the bus")
        else say("A P U generators not on the bus, captain") end
      end) },
    tail)
end
-- Cabin chime: the first officer presses the ATTEND call button (chime in the cabin) once or
-- twice with his finger, then makes his PA call
-- The Level Up plays its own attendant chime (FMOD "attendant_call") only while the button is HELD
-- (attend_pos = 1): a one-frame press made no sound. His finger holds it down like a real pilot.
-- Then his finger stays on the button until the chime has rung out (XACP_CHIME_GAP after the press):
-- seen in the sim, the second press came 0.6 s after the first and cut its "ding".
XACP_CHIME_GAP = 1.8
function XACP_chime_press(F)
  local cmd = "laminar/B738/push_button/attend"
  local now = g("sim/time/total_running_time_sec") or 0
  if not F.att_t then
    F.att_t, F.att_up = now, false
    command_begin(cmd)
    XACP_HELD_CMD = cmd                                         -- released even if the flow is stopped
    return false
  end
  if now - F.att_t < 0.3 then return false end
  if not F.att_up then
    command_end(cmd)
    XACP_HELD_CMD, F.att_up = nil, true
  end
  if now - F.att_t < XACP_CHIME_GAP then return false end     -- the chime rings: his finger waits
  F.att_t, F.att_up = nil, nil
  return true
end
function XACP_chime_steps(n, text)
  local items = { { nil, XACP_chime_press, "ATTEND" } }
  if n >= 2 then items[2] = { nil, XACP_chime_press, "ATTEND2" } end
  local steps = { panel(items) }
  if text then steps[2] = s_call(function() say(text) end) end
  return steps
end
-- APU OFF only if the engine generators really power both buses (never a power loss)
local function P_apu_off_safe()
  local off = A_apu(false)
  return function(F)
    if not F.apu_ok then
      if not (gen_on_bus(1) and gen_on_bus(2)) then
        say("generators not on the bus, keeping the A P U")
        log("APU kept: engine generators not on the bus")
        return true
      end
      F.apu_ok = true
    end
    return off(F)
  end
end
-- landing (fixed + retractable) and runway turnoff lights: same panel, each switch under the finger
local function P_land_lights(on, with_rwy) return A_landing(on, with_rwy)[1] end
local function P_lights_off_preflight()
  return concat(A_landing(false, true), { A_taxi(false) })
end
local function P_flaps_takeoff()
  local tf = math.floor((g("laminar/B738/FMS/takeoff_flaps") or 0) + 0.5)
  local idx = TO_IDX[tf]
  if not idx then return function() return true end end
  if NATIVE then return s_flaps_hand(idx) end
  return s_flaps(idx)
end
local function P_flaps_up()
  if NATIVE then return s_flaps_hand(0) end
  return s_flaps(0)
end
local function P_altimeters_qnh()
  local std_both = function()
    if g("laminar/B738/EFIS/baro_set_std_pilot") == 1 then press("laminar/B738/EFIS_control/capt/push_button/std_press") end
    if g("laminar/B738/EFIS/baro_set_std_copilot") == 1 then press("laminar/B738/EFIS_control/fo/push_button/std_press") end
    return true
  end
  return panel({ { function() return g("laminar/B738/EFIS/baro_set_std_pilot") == 0 and g("laminar/B738/EFIS/baro_set_std_copilot") == 0 end,
                   std_both, "STD_FO" } })
end
local function P_speedbrake_arm()
  local lever = "laminar/B738/flt_ctrls/speedbrake_lever"
  local armed = function() local v = g(lever) if v == nil then return nil end return v > 0.04 and v < 0.25 end
  return panel({ { armed, function()
    local v = g(lever)
    if v ~= nil and v < 0.04 then set_ref(lever, 0.0889) end      -- ARM detent (never the flight detent)
    return true
  end, "SPEEDBRAKE" } })
end

-- procedures --------------------------------------------------------------
FLOWS.preflight = function()
  return concat(
    s_guard(need_power),
    s_call(function()
      if XACP_cl_reset then XACP_cl_reset() end
      XACP_FLOWS_DONE = {}                                      -- a new flight: (menu) no procedure done yet
      XACP_BRIEFED, XACP_FLIGHT_T0 = {}, os.time()              -- briefings to do again, report from now
    end),
    s_say("preflight flow"),
    s_call(function() XACP_IRS_WAS_NAV = (g(TS .. "irs_left") or 0) >= 2 and (g(TS .. "irs_right") or 0) >= 2 end),
    P_irs(2),                                                     -- IRS mode selectors NAV
    panel({ I_rot(TS .. "vhf_nav_source", 0, TS .. "vhf_nav_source_rgt", TS .. "vhf_nav_source_lft", 3, "NAV_SRC"),   -- NORMAL / AUTO
            I_rot(TS .. "irs_source", 0, TS .. "irs_source_right", TS .. "irs_source_left", 3, "IRS_SRC"),
            I_rot(TS .. "dspl_source", 0, TS .. "dspl_source_right", TS .. "dspl_source_left", 3, "DSPL_SRC") }),
    -- flight control panel: YAW DAMPER ON. The yaw damper takes its rates from the IRS: it only
    -- engages once they are awake (ALIGN light on, ~5 s after NAV) - seen live in the Level Up
    P_yaw_damper(true),
    P_emer_exit(1),                                               -- emergency exit lights ARMED
    A_window(true),                                               -- window heat ON
    A_probes(false),                                              -- probe heat OFF
    A_wing_ai(false), A_eng_ai(false),                            -- anti-ice OFF
    P_eng_hyd(1),                                                 -- engine hydraulic pumps ON
    A_hyd(false),                                                 -- electric hydraulic pumps OFF (ON at before start)
    P_packs_iso(1), P_bleeds_on(),                      -- air conditioning: packs AUTO, isolation AUTO, bleeds ON
    apu_running() and P_apu_bleed(1) or NOP,
    s_dial("fltalt", "FLT_ALT", "sim/cockpit/pressure/max_allowable_altitude", "laminar/B738/knob/flt_alt_press_up", "laminar/B738/knob/flt_alt_press_dn",
      function() local c = g("laminar/B738/autopilot/fmc_cruise_alt") or 0 if c < 1000 then return nil end return c end, 4),
    s_dial("landalt", "LAND_ALT", "laminar/B738/pressurization/knobs/landing_alt", "laminar/B738/knob/land_alt_press_up", "laminar/B738/knob/land_alt_press_dn",
      XACP_dest_elev, 4),
    P_lights_off_preflight(),                                     -- landing, runway turnoff, taxi OFF
    A_strobe(false),                                              -- position lights STEADY
    P_start_sw(1),                                                -- engine start switches OFF
    A_fd(true),                                                   -- glareshield: flight directors ON
    A_tcas(1),                                                    -- pedestal: transponder STBY
    s_ready("preflight", "preflight flow complete, ready for the preflight checklist")
  )
end
FLOWS.prep = FLOWS.preflight

FLOWS.before_start = function()
  local ctr = (g("sim/flightmodel/weight/m_fuel", 1) or 0) > 450
  return concat(
    s_guard(need_power),
    s_say("before start flow"),
    fuel_pumps_g(1, ctr),                                         -- fuel pumps ON (center if fuel in it)
    A_seatbelt(2),                                                -- passenger signs SET
    A_hyd(true),                                                  -- electric hydraulic pumps ON
    P_yaw_damper(),                                               -- (still OFF if the IRS were not awake at the preflight)
    A_beacon(true),                                               -- anti collision light ON
    s_call(function() if XACP_auto_briefing then XACP_auto_briefing("takeoff") end end),    -- departure briefing
    s_ready("before start", "before start flow complete, ready for the before start checklist")
  )
end

FLOWS.engine_start = function()
  local steps = { s_say("engine start") }
  if apu_running() then steps[#steps + 1] = P_apu_bleed(1) end   -- bleed air for the starters
  for _, st in ipairs(concat(A_packs(0))) do steps[#steps + 1] = st end   -- packs OFF for the start
  for _, e in ipairs({ 2, 1 }) do
    if n2(e) < 50 then
      local word = (e == 2) and "two" or "one"
      steps[#steps + 1] = s_say("starting engine " .. word)
      steps[#steps + 1] = panel({ I_press(nil, "laminar/B738/rotary/eng" .. e .. "_start_grd", "START" .. e .. "_GRD") })
      steps[#steps + 1] = s_say("start valve open")
      -- the real start callouts: N1 rotation (fan turning), then fuel flow at the idle detent
      steps[#steps + 1] = s_wait(function() return (g("sim/cockpit2/engine/indicators/N1_percent", e - 1) or 0) > 2 end, 40, nil)
      steps[#steps + 1] = s_say("N 1 rotation")
      steps[#steps + 1] = s_wait(function() return n2(e) >= 25 end, 60, "no N 2 rise, engine " .. word .. ", abort start")
      steps[#steps + 1] = panel({ I_press(nil, "laminar/B738/engine/mixture" .. e .. "_idle", "LEVER" .. e) })
      steps[#steps + 1] = s_say("fuel flow")
      steps[#steps + 1] = s_wait(function() return (g("laminar/B738/engine/starter" .. e .. "_pos") or 0) >= 1 or n2(e) >= 56 end, 90, nil)
      steps[#steps + 1] = s_say("starter cutout")
      steps[#steps + 1] = s_wait(function() return n2(e) >= 58 end, 60, nil)
      steps[#steps + 1] = s_say("engine " .. word .. " stable")
    end
  end
  steps[#steps + 1] = s_call(function() XACP_flow("before_taxi", true) end)   -- then the before taxi procedure
  return steps
end

FLOWS.before_taxi = function()
  local steps = concat(
    s_say("before taxi flow"),
    P_gens_on(),                                                  -- generators 1 and 2 ON
    A_probes(true),                                               -- probe heat ON
    P_packs_iso(1),                                     -- packs AUTO, isolation valve AUTO
    P_apu_bleed(0)                                                -- APU bleed OFF
  )
  if apu_running() then
    steps[#steps + 1] = P_apu_off_safe()                           -- APU OFF (only once the engine generators power the buses)
  end
  for _, st in ipairs(concat(
    P_start_sw(2),                                                -- engine start switches CONT
    P_recall(),                                                   -- recall
    P_autobrake(0),                                               -- autobrake RTO
    P_flaps_takeoff(),                                            -- flap lever: takeoff flaps (FMC)
    s_call(function()
      if (g("laminar/B738/systems/temperature/tat_degc") or 20) <= 10 then say("temperature below ten, check anti ice") end
    end),
    s_ready("before taxi", "before taxi flow complete, ready for the before taxi checklist"))) do steps[#steps + 1] = st end
  return steps
end

FLOWS.before_takeoff = function()
  return concat(
    s_say("before takeoff flow"),
    ((g("laminar/B738/flt_ctrls/flap_lever") or 1) < 0.01) and P_flaps_takeoff() or NOP,
    s_call(function()
      local t, c = g("laminar/B738/flight_model/stab_trim_units"), g("laminar/B738/FMS/trim_calc")
      if t and c and c > 0 and math.abs(t - c) > 0.5 then say(string.format("check stabilizer trim, F M C %.1f units", c)) end
    end),
    s_ready("before takeoff", "ready for the before takeoff checklist")
  )
end

-- line up ("below the line"): landing and runway turnoff lights, strobes, TA/RA
FLOWS.lineup = function()
  return concat(
    P_land_lights(true, true),
    A_strobe(true),
    A_tcas(5),
    s_call(function()
      -- "line up" is usually said while still rolling onto the runway (seen in flight: at taxi
      -- speed the chime was skipped); only not during the takeoff roll itself (> 40 kt)
      if (g("sim/flightmodel/position/groundspeed") or 0) * 1.943844 < 40 then
        say("line up items complete")
        if XACP_cabin then XACP_cabin("takeoff") end              -- PA: ATTEND twice, seats for takeoff
      end
    end)
  )
end

FLOWS.after_takeoff = function()
  return concat(
    panel({ { function() return math.abs((g("laminar/B738/controls/gear_handle_down") or 0) - 0.5) < 0.1 end,   -- gear lever OFF
      function()
        if (g("laminar/B738/controls/gear_handle_down") or 1) < 0.1 then press("laminar/B738/push_button/gear_off") end
        return true
      end, "GEAR_UP" } }),
    P_autobrake(1),                                               -- autobrake OFF
    P_start_sw(1),                                                -- engine start switches OFF
    A_packs(1), P_bleeds_on(),                                    -- packs AUTO, engine bleeds ON
    s_ready("after takeoff", "ready for the after takeoff checklist")
  )
end

FLOWS.climb_10000 = function()                                    -- landing lights OFF, one chime
  return { P_land_lights(false, true), s_call(function() if XACP_cabin then XACP_cabin("climb") end end) }
end
FLOWS.descent_10000 = function()                                  -- landing lights ON, cabin prepared
  return { P_land_lights(true, false), s_call(function() if XACP_cabin then XACP_cabin("landing") end end) }
end

FLOWS.descent = function()
  return concat(
    s_say("descent flow"),
    s_dial("landalt", "LAND_ALT", "laminar/B738/pressurization/knobs/landing_alt", "laminar/B738/knob/land_alt_press_up", "laminar/B738/knob/land_alt_press_dn",
      XACP_dest_elev, 4),                                         -- pressurization LAND ALT
    P_recall(),                                                   -- recall
    ((g(AB) or 1) <= 1) and P_autobrake(3) or NOP,                -- autobrake 2 if OFF / RTO (the captain may say AUTOBRAKE 3)
    s_call(function()
      if (g("laminar/B738/FMS/vref") or 0) < 80 then say("V ref not set, captain") end
      if (g("laminar/B738/pfd/dh_pilot") or 0) <= 0 then say("minimums not set") end
    end),
    s_call(function() if XACP_auto_briefing then XACP_auto_briefing("approach") end end),   -- approach briefing
    s_ready("descent", "descent flow complete, ready for the descent checklist")
  )
end

FLOWS.approach = function()
  return concat(
    P_altimeters_qnh(),                                           -- altimeters QNH
    A_seatbelt(2),                                                -- passenger signs ON
    s_ready("approach", "altimeters set, ready for the approach checklist")
  )
end

FLOWS.landing = function()
  return concat(
    P_start_sw(2),                                                -- engine start switches CONT
    P_speedbrake_arm(),                                           -- speedbrake ARMED
    P_land_lights(true, false),                                   -- landing lights ON
    s_call(function()
      local v = g("laminar/B738/flt_ctrls/speedbrake_lever")
      if v and (v < 0.04 or v > 0.25) then say("speedbrake not armed, captain") end
    end),
    s_call(function() if XACP_cabin then XACP_cabin("final") end end),   -- chime chime: seats for landing
    s_ready("landing", "start switches continuous, landing checklist when ready")
  )
end

FLOWS.after_landing = function()
  local steps = concat(
    s_say("after landing flow"),
    A_probes(false),                                              -- probe heat OFF
    P_land_lights(false, true),                                   -- landing and runway turnoff lights OFF
    A_strobe(false),                                              -- strobes OFF (steady)
    P_start_sw(1)                                                 -- engine start switches OFF
  )
  if P.apu_after_landing and not apu_running() then
    steps[#steps + 1] = A_apu(true)                                -- APU START (held on START)
  end
  for _, st in ipairs(concat(
    P_flaps_up(),                                                 -- flap lever UP
    P_autobrake(1),                                               -- autobrake OFF
    wx_off(),                                                     -- weather radar OFF
    P.xpdr_stby_after_landing and A_tcas(1) or NOP,
    s_say("after landing flow complete"))) do steps[#steps + 1] = st end
  return steps
end

FLOWS.shutdown = function()
  return concat(
    s_call(function() if XACP_cabin then XACP_cabin("arrival") end end),   -- PA: disarm doors and cross check
    s_say("shutdown flow"),
    fuel_pumps_g(0, true),                                        -- fuel pumps OFF
    A_seatbelt(0),                                                -- passenger signs OFF
    A_hyd(false),                                                 -- electric hydraulic pumps OFF
    A_probes(false),                                              -- probe heat OFF
    apu_running() and P_apu_bleed(1) or NOP,                -- APU bleed ON (cabin air)
    A_beacon(false),                                              -- anti collision light OFF
    P_start_sw(1),                                                -- engine start switches OFF
    P_autobrake(1),                                               -- autobrake OFF
    ((g("laminar/B738/flt_ctrls/flap_lever") or 0) > 0.01) and P_flaps_up() or NOP,
    A_tcas(1),                                                    -- transponder STBY
    wx_off(),                                                     -- weather radar OFF
    s_ready("shutdown", "shutdown flow complete, ready for the shutdown checklist")
  )
end

FLOWS.secure = function()
  return concat(
    s_say("secure flow"),
    P_irs(0),                                                     -- IRS OFF
    P_emer_exit(0),                                               -- emergency exit lights OFF
    A_window(false),                                              -- window heat OFF
    A_packs(0),                                                   -- packs OFF
    s_call(function() if XACP_flight_report then XACP_flight_report(true) end end),   -- end of the flight: report
    s_ready("secure", "secure flow complete, ready for the secure checklist")
  )
end

-- phase guards: a procedure is refused outside its phase, whatever triggered it
local function guard_air() if on_ground() then return "unable, we are on the ground" end end
local function guard_running()
  if not on_ground() then return "unable, we are airborne" end
  if n2(1) < 50 or n2(2) < 50 then return "engines not running, captain" end
end
FLOW_GUARD.preflight = function()
  if not on_ground() then return "unable, we are airborne" end
  if not engines_off() then return "engines running, captain" end
end
FLOW_GUARD.prep = FLOW_GUARD.preflight
FLOW_GUARD.before_start = guard_ground
FLOW_GUARD.engine_start = function()
  if not on_ground() then return "unable, we are airborne" end
  if n2(1) >= 50 and n2(2) >= 50 then return "engines already running, captain" end
end
FLOW_GUARD.before_taxi = guard_running
FLOW_GUARD.before_takeoff = guard_running
FLOW_GUARD.lineup = guard_ground
FLOW_GUARD.after_takeoff, FLOW_GUARD.climb_10000, FLOW_GUARD.descent_10000 = guard_air, guard_air, guard_air
FLOW_GUARD.descent, FLOW_GUARD.approach, FLOW_GUARD.landing = guard_air, guard_air, guard_air
FLOW_GUARD.after_landing = guard_ground
FLOW_GUARD.shutdown = function()
  if not on_ground() then return "unable, we are airborne" end
  if not engines_off() then return "engines still running, captain" end
end
FLOW_GUARD.secure = function()
  if not on_ground() then return "unable, we are airborne" end
  if not engines_off() then return "engines still running, captain" end
  if not pbrake_set() then return "set the parking brake first, captain" end
end

-- voice phrases
for k, v in pairs({
  ["PRE-FLIGHT FLOW"] = "preflight", ["COCKPIT PREPARATION FLOW"] = "preflight", ["COCKPIT PREPARATION"] = "preflight",
  ["BEFORE START FLOW"] = "before_start", ["ENGINE START FLOW"] = "engine_start",
  ["BEFORE TAXI FLOW"] = "before_taxi", ["BEFORE TAKEOFF FLOW"] = "before_takeoff",
  ["LINE UP"] = "lineup", ["LINE UP FLOW"] = "lineup", ["LINEUP"] = "lineup",
  ["AFTER TAKEOFF FLOW"] = "after_takeoff", ["DESCEND FLOW"] = "descent", ["APPROACH FLOW"] = "approach",
  ["LANDING FLOW"] = "landing", ["AFTER LANDING FLOW"] = "after_landing",
  ["SHUTDOWN FLOW"] = "shutdown", ["SECURE FLOW"] = "secure",
}) do VOICE_FLOWS[k] = v end
end

-- XAnimCopilot talking? (its lip-sync counters move while it speaks)
local xanim_lip_prev = nil
local function xanim_talk_tick(now)
  local v = g("xanimcopilot/actions/xanim_lipcount") or g("xanimcopilot/actions/xanim_jawcount")
  if v == nil then return end
  if xanim_lip_prev ~= nil and v ~= xanim_lip_prev then xanim_talk_t = now end
  xanim_lip_prev = v
end

-- Echo filter: only drop a phrase that is really likely to be the copilot heard
-- through the speakers, so the captain's own commands are not lost:
--  * while OUR copilot speaks (or just did): drop it if it shares 2+ words with what he said
--  * while XAnimCopilot speaks: drop only flow phrases (the dangerous ones)
local function shares_words(a, b)
  local set, n = {}, 0
  for w in b:gmatch("[%u%d%.%-]+") do if #w > 1 then set[w] = true end end
  for w in a:gmatch("[%u%d%.%-]+") do if set[w] then n = n + 1 end end
  return n >= 2
end

-- Everything XAnimCopilot can say (its checklists + speechtexts.txt), loaded once:
-- while he talks, a phrase that looks like one of his lines is his voice, not yours.
local XANIM_LINES = {}
do
  local base = (AIRCRAFT_PATH or "") .. "plugins/XAnimCopilot/"
  local function add(line)
    line = line:gsub("[\r\n]", ""):upper()
    if line ~= "" and not line:match("^%-") and not line:match("^%d+$") then XANIM_LINES[#XANIM_LINES + 1] = line end
  end
  local f = io.open(base .. "speech/speechtexts.txt", "r")
  if f then
    for line in f:lines() do for part in line:gmatch("[^;]+") do add(part) end end
    f:close()
  end
  for _, ph in ipairs({ "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "12" }) do
    for n = 1, 9 do
      local cf = io.open(base .. "checklists/checklist_" .. ph .. "_" .. n .. ".txt", "r")
      if not cf then break end
      for line in cf:lines() do add(line) end
      cf:close()
    end
  end
  log(#XANIM_LINES .. " XAnimCopilot phrases loaded for the echo filter")
end

local function looks_like_xanim(txt)
  for _, l in ipairs(XANIM_LINES) do
    if shares_words(txt, l) then return true end
  end
  return false
end

local function is_echo(txt, now)
  -- heard while the captain was holding the push-to-talk key: it is his voice
  if now - ptt_active_t < 2 then return false end
  -- the captain repeating a flow to confirm it, once our "confirm ...?" is over
  if confirm_req and confirm_req[1] == txt and not copilot_busy(now) then return false end
  -- the voice engine already mutes the mic while the copilot speaks: only its very tail can echo
  -- (the engine mutes the mic and resets the recognizer while he speaks: only a fraction of a second
  -- of room echo can follow; after that it is the captain, even with the copilot's own words:
  -- "ready for the before start checklist" -> "before start checklist")
  -- A phrase arriving WHILE he speaks was said before he started (the engine mutes the microphone
  -- during his speech and finishes the captain's phrase first): never an echo of it. Only his
  -- last words, just after he stops, can come back from the room.
  if XACP_TTS_ACTIVE and (XACP_SPEAKING or now - XACP_SPEAK_END > 0.4) then return false end
  for _, h in ipairs(spoken_hist) do
    if now - h[1] < 8 then
      if shares_words(txt, h[2]) then return true end
      -- every heard word was in what the copilot just said ("CHECKLIST", "ON", "DOWN"...)
      local set, all = {}, true
      for w in h[2]:gmatch("[%u%d]+") do set[w] = true end
      for w in txt:gsub("[%.%-]", ""):gmatch("[%u%d]+") do if not set[w] then all = false break end end
      if all then return true end
    end
  end
  if now - xanim_talk_t < 1.5 then
    if VOICE_FLOWS[txt] or looks_like_xanim(txt) then return true end
  end
  return false
end

local function takeoff_fallback(now)
  if takeoff_req == nil or now - takeoff_req < 4 then return end
  takeoff_req = nil
  local thr = g("sim/cockpit2/engine/actuators/throttle_ratio_all") or 0
  local gs = (g("sim/flightmodel/position/groundspeed") or 0) * 1.943844
  -- levers still at idle and aircraft stopped: XAnimCopilot did not react
  if on_ground() and thr < 0.15 and gs < 5 then
    if pbrake_set() then say("parking brake is set, captain") return end
    if press("XAnimCopilot/Actions/Takeoff_TOGA") then
      log("takeoff fallback: XAnimCopilot Takeoff_TOGA pressed")
      say("takeoff thrust")
    end
  end
end

-- one recognised phrase, whatever the engine (Vosk or XSpeechRecog)
-- what Vosk often hears differently (singular / extra words) -> the phrase the module knows
-- Intent layer: the captain says a command his own way ("set flaps five please",
-- "turn the landing lights on", "flight level one two zero", "heading two seventy",
-- "squawk 1 2 3 4", "set flight alt 0 9 0") and the phrase is turned into the
-- module's command form from its KEY WORD and its numbers. A command still needs
-- its key word (FLAPS, GEAR, HEADING, LIGHTS...): nothing is guessed.
local function canonical(txt)
  local FILL = { PLEASE = 1, THE = 1, CAPTAIN = 1, NOW = 1, TO = 1, SET = 1, SELECT = 1, PUT = 1, GIVE = 1, ME = 1,
                 US = 1, AND = 1, FOR = 1, DO = 1, OUR = 1, MAINTAIN = 1, AT = 1, OF = 1, AN = 1, TURN = 1, SWITCH = 1,
                 IT = 1, YOUR = 1, NEW = 1, OK = 1, OKAY = 1, AGAIN = 1, THEM = 1, SOME = 1 }
  local w = {}
  -- ATC clearances repeated by the captain ("cleared for takeoff runway 07", "cleared to land"):
  -- read before anything else ("for takeoff" would become "before takeoff" below)
  if txt:find("CLEAR", 1, true) and not txt:find("LIGHT", 1, true) and not txt:find("CHECKLIST", 1, true)
     and not txt:find("FLOW", 1, true) then
    if txt:find("TAKEOFF", 1, true) then return "CLEARED FOR TAKEOFF" end
    if txt:find("LAND", 1, true) then return "CLEARED TO LAND" end
  end
  -- one damper only in this cockpit: "yaw damper" heard "WHEEL DAMPER", "U DAMPER" (in flight)
  if txt:find("D[AU]MPER") and not txt:find("YAW D[AU]MPER") then
    txt = txt:gsub("^D[AU]MPER", "YAW DUMPER"):gsub("%S+ D[AU]MPER", "YAW DUMPER")
  end
  txt = txt:gsub("YAW DAMPER", "YAW DUMPER")
  txt = txt:gsub("SHUT DOWN", "SHUTDOWN"):gsub("PRE FLIGHT", "PRE-FLIGHT"):gsub("SEAT BELTS", "SEAT-BELTS")
  -- words the recognizer confuses (measured with dev_tools/model_bench.py): "before" heard
  -- "4" / "0 4" / "for" in front of a checklist / flow name; "off" heard "yaw" (not the yaw damper)
  txt = (" " .. txt .. " "):gsub(" 0 4 (TAXI) ", " BEFORE %1 "):gsub(" 0 4 (START) ", " BEFORE %1 "):gsub(" 0 4 (TAKEOFF) ", " BEFORE %1 ")
                           :gsub(" [4F]O?R? (TAXI) ", " BEFORE %1 "):gsub(" [4F]O?R? (START) ", " BEFORE %1 "):gsub(" [4F]O?R? (TAKEOFF) ", " BEFORE %1 ")
                           :gsub("^%s+", ""):gsub("%s+$", "")
  if txt:find(" YAW$") and not txt:find("DUMPER") and not txt:find("DAMPER") then txt = txt:gsub(" YAW$", " OFF") end
  if txt:find("GO AROUND", 1, true) then return "GO AROUND" end         -- "go around, flaps fifteen"
  if txt:find("BRIEFING", 1, true) and not txt:find("CHECKLIST", 1, true) then
    if txt:find("APPROACH", 1, true) or txt:find("ARRIVAL", 1, true) or txt:find("LANDING", 1, true) then return "APPROACH BRIEFING" end
    if txt:find("TAKEOFF", 1, true) or txt:find("DEPARTURE", 1, true) then return "TAKEOFF BRIEFING" end
  end
  if txt:find("FUEL", 1, true) and not txt:find("PUMP", 1, true)
     and (txt:find("CHECK", 1, true) or txt:find("STATUS", 1, true) or txt:find("REMAINING", 1, true)) then return "FUEL CHECK" end
  -- MCP modes whose name holds a filler / a number word
  if txt:find("HEADING SELECT", 1, true) or txt:find("HDG SEL", 1, true) then return "HEADING SELECT MODE" end
  if txt:find("VERTICAL SPEED", 1, true) and not txt:find("%d") then return "VERTICAL SPEED MODE" end
  if txt:find("SPEED MODE", 1, true) or txt:find("SPEED INTERVENTION", 1, true) then return "SPEED MODE" end
  -- a value with a lost digit ("FLIGHT LEVEL T 5 0" for three five zero, "HEADING 1 IT 30" for one
  -- eight five): a lone letter right after the key word, or a word between two numbers = say again
  -- (the second reading may still understand it); never a wrong target
  do
    local NUMKEY = { HEADING = 1, COURSE = 1, SPEED = 1, LEVEL = 1, ALTITUDE = 1, CLIMB = 1, DESCEND = 1,
                     MINIMUMS = 1, MINIMUM = 1, QNH = 1, SQUAWK = 1, TRANSPONDER = 1, FLAPS = 1, FLAP = 1 }
    local tk = {}
    for t in txt:gmatch("%S+") do tk[#tk + 1] = t end
    for i, t in ipairs(tk) do
      if NUMKEY[t] and not txt:find("%.") then
        local a, b, c = tk[i + 1], tk[i + 2], tk[i + 3]
        local function num(x) return x and x:match("^%d+$") end
        if a and #a == 1 and a:match("%u") and a ~= "A" and num(b) then return "SAY AGAIN" end
        for k = i + 1, #tk - 2 do
          if num(tk[k]) and not num(tk[k + 1]) and num(tk[k + 2]) then return "SAY AGAIN" end
        end
      end
    end
  end
  for t in txt:gmatch("%S+") do if not FILL[t] then w[#w + 1] = t end end
  if #w == 0 then return txt end                                     -- "SET" alone: a checklist answer
  local has = {}
  for i, t in ipairs(w) do has[t] = has[t] or i end
  local s = table.concat(w, " ")
  local function either(...) for _, k in ipairs({ ... }) do if has[k] then return has[k] end end end
  local function nums_after(i)
    local t = {}
    for k = (i or 0) + 1, #w do if w[k]:match("^%d+$") then t[#t + 1] = w[k] end end
    return t
  end
  -- spoken numbers: "2 70" = 270, "0 9 0" = 90, "20 5" = 25, "1 2 000" no ; "10 000 5 00" = 10500
  local function digits_of(t)
    if #t == 0 then return nil end
    for _, x in ipairs(t) do
      if x == "000" or x == "00" then
        -- ("1 0 000" = 10000: ICAO "one zero thousand", two digits said one after the other)
        local acc, cur, prev1 = 0, 0, false
        for _, y in ipairs(t) do
          if y == "000" then acc, cur, prev1 = acc + cur * 1000, 0, false
          elseif y == "00" then acc, cur, prev1 = acc + cur * 100, 0, false
          elseif #y == 1 and prev1 then cur = cur * 10 + tonumber(y)
          else cur, prev1 = cur + tonumber(y), #y == 1 end
        end
        return tostring(acc + cur)
      end
    end
    local gr, i = {}, 1
    while i <= #t do
      local a, b = tonumber(t[i]), t[i + 1] and tonumber(t[i + 1])
      if a >= 20 and a < 100 and a % 10 == 0 and b and b >= 1 and b <= 9 then gr[#gr + 1] = tostring(a + b) i = i + 2
      else gr[#gr + 1] = t[i] i = i + 1 end
    end
    return table.concat(gr)
  end
  local function num_after(i) local d = digits_of(nums_after(i)) return d and tonumber(d) end
  local function state() -- the last ON / OFF said
    local st
    for _, t in ipairs(w) do if t == "ON" or t == "OFF" then st = t end end
    return st
  end

  -- radio frequencies are read digit by digit by their own handlers
  if has["."] then return s end
  -- checklists and procedures (flows)
  if has.CHECKLIST then
    local name = {}
    for k = 1, has.CHECKLIST - 1 do name[#name + 1] = w[k] end
    return (#name > 0 and (table.concat(name, " ") .. " ") or "") .. "CHECKLIST"
  end
  local fl = either("FLOW", "FLOWS", "PROCEDURE", "PROCEDURES")
  if fl then
    local name = {}
    for k = 1, fl - 1 do name[#name + 1] = w[k] end
    local n = table.concat(name, " "):gsub("^COCKPIT PREP$", "COCKPIT PREPARATION")
    return n .. " FLOW"
  end
  if has.GEAR then
    if has.UP or has.RETRACT then return "GEAR UP" end
    if has.DOWN or has.EXTEND then return "GEAR DOWN" end
  end
  local fp = either("FLAPS", "FLAP")
  if fp then
    local n = num_after(fp)
    if has.UP or n == 0 then return "FLAPS UP" end
    -- a real detent only ("FLAP LEVEL 5 0" is no flap setting: flight level 350 misheard)
    local DET = { [1] = 1, [2] = 1, [5] = 1, [10] = 1, [15] = 1, [25] = 1, [30] = 1, [40] = 1 }
    if n then return DET[n] and ("FLAPS " .. n) or "SAY AGAIN" end
  end
  -- pressurization panel: FLIGHT / CRUISE ALT(ITUDE), LAND(ING) ALT(ITUDE)
  local alt_w = either("ALT", "ALTITUDE")
  if alt_w and alt_w > 1 then
    local before = w[alt_w - 1]
    local n = num_after(alt_w)
    if n and (before == "FLIGHT" or before == "CRUISE" or before == "FLT") then
      if n < 1000 then n = n * 100 end                                -- "flight alt 0 9 0" = FL 090
      return "FLT ALT " .. n
    end
    if n and (before == "LAND" or before == "LANDING" or before == "FIELD") then return "LAND ALT " .. n end
  end
  -- EFIS: minimums, altimeter setting
  local mn = either("MINIMUMS", "MINIMUM", "DECISION")
  if mn and num_after(mn) then
    -- heard in flight: "minimums for 19" (four hundred ninety): never below 50 ft
    local n = num_after(mn)
    return (n >= 50 and n <= 15000) and ("MINIMUMS " .. n) or "SAY AGAIN"
  end
  local qn = either("QNH", "Q", "QH", "ALTIMETER", "ALTIMETERS", "BARO", "BAROMETER")   -- "Q N H" often heard "Q" / "Q H"
  if qn and num_after(qn) then
    local n = num_after(qn)
    if (n >= 940 and n <= 1060) or (n >= 2750 and n <= 3150) then return "QNH " .. n end
  end
  -- MCP
  -- MCP values must be plausible (a fragment of noise must never become a target):
  -- heading / course = 3 digits, speed 100-340, altitude = whole hundreds, 1000 ft and above
  local function three(i) local d = digits_of(nums_after(i)) return d and #d == 3 and tonumber(d) <= 360 and tonumber(d) end
  if has.HEADING and #nums_after(has.HEADING) > 0 then
    local n = three(has.HEADING)
    return n and ("HEADING " .. n) or "SAY AGAIN"
  end
  if has.COURSE and #nums_after(has.COURSE) > 0 then
    local n = three(has.COURSE)
    return n and ("COURSE " .. n) or "SAY AGAIN"
  end
  -- V/S thumbwheel: "vertical speed minus one thousand" (no sign said: the module looks at the MCP altitude)
  if has.VERTICAL and has.SPEED == has.VERTICAL + 1 and num_after(has.SPEED) then
    local n = num_after(has.SPEED)
    if n > 6000 or n % 100 ~= 0 then return "SAY AGAIN" end
    if n == 0 then return "VERTICAL SPEED 0" end
    if has.MINUS or has.DOWN or has.DESCEND or has.NEGATIVE then return "VERTICAL SPEED MINUS " .. n end
    if has.PLUS or has.UP or has.CLIMB or has.POSITIVE then return "VERTICAL SPEED PLUS " .. n end
    return "VERTICAL SPEED " .. n
  end
  if has.SPEED and num_after(has.SPEED) then
    local n = num_after(has.SPEED)
    return (n >= 100 and n <= 340) and ("SPEED " .. n) or "SAY AGAIN"
  end
  if has.LEVEL and num_after(has.LEVEL) and not has.CHANGE then          -- "flight level 120", "level 0 7 0"
    local n = num_after(has.LEVEL)
    if n < 1000 then
      if n < 30 then return "SAY AGAIN" end                              -- "flight level 15 / 20": misheard
      n = n * 100
    end
    return (n >= 3000 and n <= 41000) and ("ALTITUDE " .. n) or "SAY AGAIN"
  end
  if has.ALTITUDE and has.HOLD then return "ALTITUDE HOLD MODE" end
  local cl = either("ALTITUDE", "CLIMB", "DESCEND")
  if cl and num_after(cl) then
    local n = num_after(cl)
    return (n >= 1000 and n <= 41000 and n % 100 == 0) and ("ALTITUDE " .. n) or "SAY AGAIN"
  end
  if has["L.NAV"] then return "L.NAV MODE" end
  if has["V.NAV"] then return "V.NAV MODE" end
  if has.LEVEL and has.CHANGE then return "LEVEL CHANGE MODE" end
  local arm = has.ARM or has.MODE or has.ENGAGE                      -- a lone "approach" never arms anything
  if has.APPROACH and arm and #nums_after(0) == 0 then return "APPROACH MODE" end
  if has.LOCALIZER and arm and #nums_after(0) == 0 then return "LOCALIZER MODE" end
  if has.AUTOPILOT or (has.COMMAND and w[has.COMMAND + 1] == "A") then
    -- never engage on "autopilot disconnect / disengage / off"
    if not (has.OFF or has.DISCONNECT or has.DISENGAGE or has.DISCONNECTED or has.RELEASE) then return "AUTOPILOT" end
    return s
  end
  if has.AUTOBRAKE then
    local n = num_after(has.AUTOBRAKE)
    if has["R.T.O."] then return "AUTOBRAKE R.T.O." end
    if has.MAX or has.MAXIMUM then return "AUTOBRAKE MAX" end
    if has.OFF then return "AUTOBRAKE OFF" end
    if n and n >= 1 and n <= 3 then return "AUTOBRAKE " .. n end
  end
  local xp = either("TRANSPONDER", "SQUAWK")
  if xp then
    if has.STANDBY then return "TRANSPONDER STANDBY" end
    if has["T.CAS"] then return "TRANSPONDER T.CAS" end
    local d = digits_of(nums_after(xp))
    if d and #d == 4 and not d:find("[89]") then return "TRANSPONDER " .. d:gsub("(%d)", "%1 "):gsub(" $", "") end
  end
  if has["A.P.U."] then
    if has.OFF or has.SHUT or has.STOP or has.SHUTDOWN then return "A.P.U. OFF" end
    if has.START or has.ON then return "A.P.U. START" end
  end
  -- "engine start switches off", "engine start levers cutoff" are not "start engines"
  if has.START and (has.ENGINE or has.ENGINES) and not (has.SWITCH or has.SWITCHES or has.LEVER or has.LEVERS
     or has.CUTOFF or has["CUT OFF"] or has.CUT or has.OFF or has.CONTINUOUS or has.ON) then return "START ENGINES" end
  if has.TAKEOFF and has.THRUST then return "TAKEOFF THRUST" end
  -- systems ON / OFF
  local st = state()
  if st then
    local sys
    if has["ANTI-ICE"] then
      if has.WING or has.WINGS then sys = "WING ANTI-ICE" elseif has.ENGINE or has.ENGINES then sys = "ENGINE ANTI-ICE" end
    elseif not (has.LIGHT or has.LIGHTS) then
      if has.PROBE or has.PROBES then sys = "PROBE HEAT"
      elseif has["WINDOWS"] or has.WINDOW then sys = "WINDOWS HEAT"
      elseif has["YAW"] then sys = "YAW DUMPER"
      elseif has["FLIGHT"] and (has["DIRECTORS"] or has["DIRECTOR"]) then sys = "FLIGHT DIRECTORS"
      elseif has["RADAR"] then sys = "WEATHER RADAR"
      elseif has["SEAT-BELTS"] or has.BELT or has.BELTS or has.SEATBELT or has.FASTEN then sys = "SEAT-BELTS" end
    end
    if sys then return sys .. " " .. st end
    -- lights: "LANDING LIGHTS ON", "TURN ON THE STROBES", "ANTI COLLISION LIGHT OFF"...
    local lt
    if has.LANDING then lt = "LANDING"
    elseif has.TAXI then lt = "TAXI"
    elseif has.STROBE or has.STROBES then lt = "STROBE"
    elseif has.LOGO then lt = "LOGO"
    elseif has.WHEEL or has.WELL then lt = "WHEEL"
    elseif has.WING or has.WINGS then lt = "WING"
    elseif has.RUNWAY or has.TURNOFF or has["RUNWAY TURNOFF"] then lt = "RUNWAY"
    elseif has.BEACON or has.BEACONS or has.COLLISION then lt = "BEACON" end
    if lt and (has.LIGHT or has.LIGHTS or lt == "STROBE" or lt == "BEACON" or lt == "LOGO") then return lt .. " LIGHTS " .. st end
  end
  return s
end
XACP_canonical = canonical                                      -- (test bench)

-- the forms the module acts on (same list as dev_tools/intent_test.py and xacp_voice.is_action)
local ACTION_PAT = { "^FLAPS? UP$", "^FLAPS? %d+$", "^GEAR UP$", "^GEAR DOWN$", "^HEADING %d+$", "^SPEED %d+$",
  "^VERTICAL SPEED %u* ?%d+$",
  "^ALTITUDE %d+$", "^COURSE %d+$", "^FLT ALT %d+$", "^LAND ALT %d+$", " MODE$", "^AUTOPILOT$",
  "^AUTOBRAKE R%.T%.O%.$", "^AUTOBRAKE OFF$", "^AUTOBRAKE MAX$", "^AUTOBRAKE [1-3]$", "^TRANSPONDER STANDBY$",
  "^TRANSPONDER T%.CAS$", "^TRANSPONDER %d %d %d %d$", "^A%.P%.U%. START$", "^A%.P%.U%. OFF$", "^START ENGINES$",
  "^TAKEOFF THRUST$", "CHECKLIST$", "^GO AROUND$", "^QNH %d+$", "^MINIMUMS %d+$", "BRIEFING$", "^FUEL CHECK$", "JOKE", "^CLEARED FOR TAKEOFF$", "^CLEARED TO LAND$" }
local ACTION_SYS = { "LANDING LIGHTS", "TAXI LIGHTS", "STROBE LIGHTS", "LOGO LIGHTS", "WING LIGHTS", "WHEEL LIGHTS",
  "RUNWAY LIGHTS", "BEACON LIGHTS", "SEAT-BELTS", "PROBE HEAT", "WINDOWS HEAT", "ENGINE ANTI-ICE", "WING ANTI-ICE",
  "YAW DUMPER", "FLIGHT DIRECTORS", "WEATHER RADAR" }
local function is_action(c)
  if not c or c == "" then return false end
  if VOICE_FLOWS[c] then return true end                         -- a known procedure (an unknown name is not)
  for _, p in ipairs(ACTION_PAT) do if c:find(p) then return true end end
  local sys, st = c:match("^(.+) (O[NF]F?)$")
  if sys and (st == "ON" or st == "OFF") then
    for _, n in ipairs(ACTION_SYS) do if sys == n then return true end end
  end
  return false
end
XACP_is_action = is_action

-- key words of a phrase (no numbers, no state words): two readings "agree" when they share one
local function key_words(c)
  local stop = { MODE = 1, LIGHTS = 1, LIGHT = 1, ON = 1, OFF = 1, UP = 1, DOWN = 1, THE = 1, A = 1, SAY = 1, AGAIN = 1,
                 PLEASE = 1, SET = 1, TO = 1, AND = 1 }
  local t = {}
  for w in c:gsub("[%.%-]", " "):gmatch("%u+") do
    if not stop[w] then t[(#w > 3) and w:gsub("S$", "") or w] = true end      -- MINIMUMS = MINIMUM, FLAPS = FLAP
  end
  return t
end

-- Coherent reading of a phrase that is NOT a command as heard, from the aircraft's state
-- (what a real first officer understands): "GEAR" in the climb is "gear up", "STOP ENGINE"
-- with the engines off is "start engines", "BRAKE FLIGHT FLOW" is the PRE-FLIGHT flow.
-- Never applied to a checklist answer.
function XACP_contextual(txt)
  if is_action(txt) then return txt end
  local w = key_words(txt)
  -- landing gear without UP / DOWN
  if w.GEAR and not txt:find("GEAR UP") and not txt:find("GEAR DOWN") then
    if on_ground() then return txt end
    local gh = g("laminar/B738/controls/gear_handle_down") or 0.5
    local vs = g("sim/cockpit2/gauges/indicators/vvi_fpm_pilot") or 0
    local ra = g("sim/cockpit2/gauges/indicators/radio_altimeter_height_ft_pilot") or 99999
    if gh > 0.95 and vs > 300 and ra < 3000 then return "GEAR UP" end        -- after takeoff, positive rate
    if gh < 0.6 and vs < -200 and ra < 4000 then return "GEAR DOWN" end      -- on approach
    return txt
  end
  -- "start" misheard "stop" (French "start"): STOP ENGINE with both engines stopped
  if (w.STOP or w.START) and w.ENGINE and not (txt:find("SWITCH", 1, true) or txt:find("LEVER", 1, true)) then
    local n2a = g("laminar/B738/engine/indicators/N2_percent_1") or 0
    local n2b = g("laminar/B738/engine/indicators/N2_percent_2") or 0
    if on_ground() and n2a < 20 and n2b < 20 then return "START ENGINES" end
    return txt
  end
  -- a procedure whose name was half heard: the only known flow sharing its distinctive words
  if txt:find(" FLOW$") and not VOICE_FLOWS[txt] then
    local heard = key_words(txt:gsub(" FLOW$", ""))
    heard.BEFORE, heard.AFTER, heard.FLOW = nil, nil, nil
    local best, bs, tie = nil, 0, false
    for name in pairs(VOICE_FLOWS) do
      local sc = 0
      for kw in pairs(key_words(name:gsub(" FLOW$", ""))) do if heard[kw] then sc = sc + 1 end end
      if txt:find("^BEFORE ") and name:find("^BEFORE ") then sc = sc + 0.5 end
      if txt:find("^AFTER ") and name:find("^AFTER ") then sc = sc + 0.5 end
      if sc > bs then best, bs, tie = name, sc, false elseif sc == bs and sc > 0 and name ~= best then tie = true end
    end
    if best and bs >= 1 and not tie then return best end
    return txt
  end
  -- "descent" / "please descend" alone in cruise (heard 4 times in flight, nothing done): the
  -- descent procedure, asked for confirmation like every flow called by voice
  local t = txt:gsub("^SET ", ""):gsub("^PLEASE ", "")
  if (t == "DESCEND" or t == "DESCEND PLEASE") and not on_ground() and (XACP_phase and (XACP_phase() == 7 or XACP_phase() == 8))
     and not (XACP_FLOWS_DONE and XACP_FLOWS_DONE.descent) then
    return "DESCEND FLOW"
  end
  -- a value key word heard without its value: ask, never guess
  if t == "MINIMUMS" or t == "MINIMUM" or t == "HEADING" or t == "COURSE" or t == "QNH" or t == "SQUAWK"
     or t == "FLIGHT LEVEL" then return "SAY AGAIN" end
  return txt
end

-- The engine may send other readings of the same phrase after a tab ("<Vosk>\t<Whisper>\t<N-best>..."):
-- when Vosk's own reading is not a command, the first other reading that is one AND shares
-- a key word with what Vosk heard wins (two recognizers agreeing; a lone guess never acts).
function XACP_pick_alternative(s)
  local parts = {}
  for p in (s .. "\t"):gmatch("([^\t]*)\t") do parts[#parts + 1] = p end
  local primary = canonical(parts[1] or "")
  if is_action(primary) or #parts < 2 then return primary end
  for i = 2, #parts do
    local c = canonical(parts[i])
    if is_action(c) then
      local own = key_words(parts[i])
      -- agreement with the OTHER readings (Vosk / N-best), not with itself
      local others = key_words(parts[1] or "")
      for j = 2, #parts do if j ~= i then for kw in pairs(key_words(parts[j])) do others[kw] = true end end end
      for kw in pairs(own) do if others[kw] then return c, i end end
    end
  end
  return primary
end

local function sr_process(txt, now)
  -- "+<Vosk>\t<Whisper>": the engine's second reading of the phrase it just sent
  local second = txt:sub(1, 1) == "+"
  if second then txt = txt:sub(2) end
  local readings = txt:find("\t", 1, true) and txt or nil   -- "<Vosk>\t<other readings>..."
  if readings then txt = txt:match("^([^\t]*)") end
  local raw = txt
  local answering = NATIVE and XACP_cl_waiting and XACP_cl_waiting(now)
  if second then
    -- used only if that phrase did nothing: not an order carried out, not a checklist answer
    local lp = XACP_LAST_PHRASE
    if not readings or not lp or lp.raw ~= raw or now - lp.t > 8 or lp.acted or lp.answer or answering then return end
  else
    XACP_LAST_HEARD = now                           -- the captain is speaking (checklist waits for him)
    XACP_LAST_PHRASE = { raw = raw, t = now, answer = answering }
  end
  if readings and not answering then                -- Vosk's reading is not a command: another one may be
    local c, i = XACP_pick_alternative(readings)
    if i then
      local alt = readings:match("^" .. ("[^\t]*\t"):rep(i - 1) .. "([^\t]*)") or "?"
      log("heard: " .. raw .. " -> " .. c .. "   (second opinion: " .. alt .. ")")
      txt = c
      sr_heard = txt
      if not P.voice_cmds then return end
      if P.voice_echo_filter and is_echo(txt, now) then log("ignored (copilot echo): " .. txt) return end
      XACP_LAST_PHRASE.acted = true
      XACP_SAYAGAIN_DUE = nil                       -- understood after all: no "say again"
      XACP_TOAST = { text = txt, t = now, kind = "ok" }   -- (bar: what he understood)
      local ok, res = pcall(sr_handle, txt, now)
      if not ok then log("voice error: " .. tostring(res)) elseif res then log("voice command: " .. txt) end
      return
    end
  end
  if second then return end                         -- the second reading changes nothing
  if txt == "UNKNOWN" then                          -- speech the engine could not understand
    if NATIVE and XACP_cl_waiting and XACP_cl_waiting(now) and not (P.voice_echo_filter and is_echo(txt, now)) then
      log("heard: (not understood) -> checklist answer")
      native_checklist_answer(txt, now)
    elseif now - ptt_active_t < 3 and not (CL and CL.early) then
      -- push-to-talk used and nothing understood: he says so (a silent miss looked like a dead key)
      log("heard: (push-to-talk, not understood) -> say again")
      XACP_TOAST = { text = XACP_T("say again  (PTT : rien compris)", "say again  (PTT: nothing understood)"), t = now, kind = "again" }
      if not copilot_busy(now) then say("say again") end
    end
    return
  end
  txt = canonical(txt)
  log("heard: " .. raw .. ((raw ~= txt) and (" -> " .. txt) or ""))
  sr_heard = txt
  if not P.voice_cmds then return end
  if P.voice_echo_filter and is_echo(txt, now) then
    log("ignored (copilot echo): " .. txt)
    return
  end
  -- not a command as heard: what it means in this flight situation (never for a checklist answer)
  if not answering and not is_action(txt) then
    local ok, c = pcall(XACP_contextual, txt)
    if ok and c and c ~= txt then
      log("understood as: " .. c .. "   (" .. txt .. ", in this situation)")
      txt = c
    end
  end
  XACP_LAST_PHRASE.acted = is_action(txt)
  -- (bar) what he understood: an order (green), "say again" (amber), anything else (grey)
  XACP_TOAST = { text = (txt == "SAY AGAIN") and ("say again  (" .. raw .. ")") or txt, t = now,
                 kind = (txt == "SAY AGAIN") and "again" or ((is_action(txt) or answering) and "ok" or "info") }
  local ok, res = pcall(sr_handle, txt, now)
  if not ok then log("voice error: " .. tostring(res))
  elseif res then log("voice command: " .. txt) end
end

---------------------------------------------------------------------------
-- Vosk voice engine (X-Plane 12\XAnimCopilot_Voice): a separate Python
-- process started by this module; files are used to talk with it.
---------------------------------------------------------------------------
local VOICE_DIR = (SYSTEM_DIRECTORY or ((SCRIPT_DIRECTORY or ""):gsub("[Rr]esources[/\\][Pp]lugins[/\\][Ff]ly[Ww]ith[Ll]ua[/\\][Ss]cripts[/\\]?$", "")))
  .. "XAnimCopilot_Voice/"
local function file_exists(p) local f = io.open(p, "r") if f then f:close() return true end return false end
local function fread(p) local f = io.open(p, "r") if not f then return nil end local s = f:read("*a") f:close() return s end
local function fwrite(p, s) local f = io.open(p, "w") if f then f:write(s) f:close() end end
-- Windows, macOS or Linux (FlyWithLua's SYSTEM: "IBM" / "APL" / "LIN")
XACP_WINDOWS = (SYSTEM == "IBM") or (SYSTEM == nil and package.config:sub(1, 1) == "\\")
-- the engine's Python: the one shipped with the package (python\, nothing to install), else a venv
local VOSK_PY = VOICE_DIR .. (XACP_WINDOWS and "python/pythonw.exe" or "python/bin/python3")
if not file_exists(VOSK_PY) then VOSK_PY = VOICE_DIR .. (XACP_WINDOWS and "venv/Scripts/pythonw.exe" or "venv/bin/python3") end

-- macOS / Linux: a program started in the background through the shell (no window there), its
-- output thrown away. Paths quoted for sh ('...', a ' inside written '\'').
function XACP_spawn_unix(exe, args, cwd)
  local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
  local cmd = (cwd and ("cd " .. q(cwd) .. " && ") or "") .. "nohup " .. q(exe) .. " " .. (args or "")
              .. " >/dev/null 2>&1 &"
  local ok = pcall(os.execute, cmd)
  return ok
end
XACP_sh_quote = function(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

-- Starts a program with no window at all (CreateProcessW through LuaJIT's ffi). os.execute goes
-- through cmd.exe, whose black window flashed on the screen at every start. Paths are UTF-8
-- (folders with accents work). Returns true if the program started. (A test bench may define
-- its own XACP_spawn_hidden before this file is loaded.)
if not XACP_spawn_hidden then
  function XACP_spawn_hidden(exe, args, cwd)
    local okf, ffi = pcall(require, "ffi")
    if not okf or not ffi or ffi.os ~= "Windows" then return false end
    for _, decl in ipairs({
      [[typedef struct { uint32_t cb; void *lpReserved, *lpDesktop, *lpTitle;
          uint32_t dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
          uint16_t wShowWindow, cbReserved2; void *lpReserved2, *hStdInput, *hStdOutput, *hStdError; } XACP_SI;]],
      "typedef struct { void *hProcess, *hThread; uint32_t dwProcessId, dwThreadId; } XACP_PI;",
      [[int CreateProcessW(const uint16_t *app, uint16_t *cmd, void *pa, void *ta, int inherit,
          uint32_t flags, void *env, const uint16_t *cwd, XACP_SI *si, XACP_PI *pi);]],
      "int CloseHandle(void *h);",
      "int MultiByteToWideChar(uint32_t cp, uint32_t flags, const char *s, int n, uint16_t *w, int wn);",
    }) do pcall(ffi.cdef, decl) end
    local ok, started = pcall(function()
      local function wide(s)
        local n = ffi.C.MultiByteToWideChar(65001, 0, s, -1, nil, 0)        -- (UTF-8 -> UTF-16)
        local w = ffi.new("uint16_t[?]", math.max(n, 1))
        if n > 0 then ffi.C.MultiByteToWideChar(65001, 0, s, -1, w, n) end
        return w
      end
      local exe_w = (exe:gsub("/", "\\"))
      local si, pi = ffi.new("XACP_SI"), ffi.new("XACP_PI")
      si.cb = ffi.sizeof("XACP_SI")
      local cwd_w = cwd and wide((cwd:gsub("/", "\\"))) or nil
      -- CREATE_NO_WINDOW: no console, even for a console program
      if ffi.C.CreateProcessW(wide(exe_w), wide('"' .. exe_w .. '" ' .. (args or "")), nil, nil, 0,
                              0x08000000, nil, cwd_w, si, pi) == 0 then return false end
      ffi.C.CloseHandle(pi.hProcess)
      ffi.C.CloseHandle(pi.hThread)
      return true
    end)
    return ok and started == true
  end
end

VOSK = file_exists(VOSK_PY) and file_exists(VOICE_DIR .. "xacp_voice.py") and file_exists(VOICE_DIR .. "model/README")
local vosk = { seq = nil, next = 0, beat = 0, started = 0, ptt = nil }

local function vosk_start()
  local alive = tonumber(fread(VOICE_DIR .. "engine_alive.txt") or "") or 0
  fwrite(VOICE_DIR .. "vocab_extra.txt", "")       -- the 737's own grammar only (the A320 module adds words)
  if os.time() - alive < 4 then                     -- already running (script reloaded)
    if (fread(VOICE_DIR .. "vocab_loaded.txt") or ""):match("%S") then   -- ...with another aircraft's words:
      fwrite(VOICE_DIR .. "ptt.txt", "quit")                             -- it quits, the watchdog restarts it
      log("voice engine had another aircraft's words: restarted")
    end
    return
  end
  fwrite(VOICE_DIR .. "heartbeat.txt", tostring(os.time()))
  fwrite(VOICE_DIR .. "ptt.txt", P.ptt_only and "0" or "open")
  if not XACP_WINDOWS then
    XACP_spawn_unix(VOSK_PY, XACP_sh_quote(VOICE_DIR .. "xacp_voice.py"), VOICE_DIR)
  else
    local script = ((VOICE_DIR .. "xacp_voice.py"):gsub("/", "\\"))
    if not XACP_spawn_hidden(VOSK_PY, '"' .. script .. '"', VOICE_DIR) then
      os.execute('start "" /B "' .. (VOSK_PY:gsub("/", "\\")) .. '" "' .. script .. '"')    -- (no ffi: old way)
    end
  end
  log("Vosk voice engine started")
end

-- ---------- updates (the voice engine checks GitHub; see xacp_voice.py, Updater) ----------
-- update_ctx.txt tells it this version and the aircraft folder; update.txt is its answer; a
-- click on INSTALL writes update_go.txt. Installed: this script reloads itself at once (no
-- X-Plane restart); a new 3D model needs the aircraft reloaded (said so).
do
  local U = { state = "none", seen = {}, next_read = 0, reload_at = nil }
  XACP_UPD = U
  function XACP_update_ctx()
    fwrite(VOICE_DIR .. "aircraft_737.txt", AIRCRAFT_PATH or "")   -- (the A320 copilot's updates: the 737's folder)
    fwrite(VOICE_DIR .. "update_ctx.txt", "version=" .. XACP_VERSION_STR .. "\naircraft=" .. (AIRCRAFT_PATH or "")
           .. "\ncheck=" .. ((P.update_check ~= false) and "1" or "0") .. "\n")
  end
  function XACP_update_go()
    if U.state ~= "available" then return end
    if flow then
      XACP_TOAST = { text = XACP_T("MISE A JOUR : apres la procedure", "UPDATE: after the procedure"),
                     t = g("sim/time/total_running_time_sec") or 0, kind = "again" }
      return
    end
    fwrite(VOICE_DIR .. "update_go.txt", "go")
    U.state = "installing"
    log("update " .. (U.ver or "?") .. ": install asked")
  end
  function XACP_update_page()                             -- a full download: the page, in the browser
    if U.page and U.page:match("^https://[%w%.%-/_%%?=&#~+]+$") then
      if not XACP_WINDOWS then                               -- (macOS: open, Linux: xdg-open)
        XACP_spawn_unix(SYSTEM == "APL" and "open" or "xdg-open", XACP_sh_quote(U.page))
      elseif XACP_spawn_hidden then
        XACP_spawn_hidden("C:/Windows/explorer.exe", '"' .. U.page .. '"')
      end
    end
  end
  function XACP_update_tick(now)
    if U.reload_at and now >= U.reload_at then          -- the new code, now (FlyWithLua reloads us)
      U.reload_at = nil
      log("update: reloading the scripts")
      command_once("FlyWithLua/debugging/reload_scripts")
      return
    end
    if now < U.next_read then return end
    U.next_read = now + 2
    local s = fread(VOICE_DIR .. "update.txt") or ""
    local kind, a, b, c = s:match("^(%a+)|?([^|]*)|?([^|]*)|?([^|]*)")
    if not kind then return end
    if kind == "available" or kind == "manual" then
      U.state, U.ver, U.notes, U.reload, U.page = kind, a, b, c == "1", (kind == "manual") and b or nil
      if not U.seen[a] then
        U.seen[a] = true
        log("update available: " .. a .. " (installed " .. XACP_VERSION_STR .. ")")
        XACP_TOAST = { text = XACP_T("MISE A JOUR ", "UPDATE ") .. a .. XACP_T(" dispo : INFO > MAJ", " available: INFO > UPDATE"), t = now, kind = "ok" }
        if on_ground() and not flow then say("captain, a new version of the copilot is available") end
      end
    elseif kind == "installing" then
      U.state = "installing"
    elseif kind == "done" then
      fwrite(VOICE_DIR .. "update.txt", "none|" .. a)    -- (acted on once: never reloaded twice)
      U.state, U.ver = "done", a
      log("update " .. a .. " installed: " .. b)
      if b:find("model") then say("update installed, reload the aircraft to finish it") end
      if b:find("lua") and a ~= XACP_VERSION_STR then
        say("update installed, the copilot restarts")
        U.reload_at = now + 4                             -- (after his sentence)
      elseif not b:find("model") then
        say("update installed")
      end
    elseif kind == "failed" then
      fwrite(VOICE_DIR .. "update.txt", "none|" .. XACP_VERSION_STR)
      U.state = "none"
      log("update failed: " .. a)
      XACP_TOAST = { text = XACP_T("MISE A JOUR ratee : ", "UPDATE failed: ") .. a, t = now, kind = "again" }
    else
      if U.state ~= "installing" then U.state = "none" end
    end
  end
  XACP_update_ctx()
end

local tts_seq = os.time()
local say_lines = {}
function XACP_tts_out(text)
  if not VOSK or not P.voice_zira then return false end
  -- ONE voice only: while the engine runs (or loads), only Ryan speaks; X-Plane's voice
  -- is used only if the engine is really not there (two voices talked over each other)
  local st = XACP_vosk_status and XACP_vosk_status() or ""
  local now = g("sim/time/total_running_time_sec") or 0
  if st == "ready" then XACP_ENGINE_READY_T = now end
  if st ~= "ready" then
    -- engine restarting / loading: the phrase WAITS for it (never X-Plane's voice on top of
    -- Ryan's); X-Plane's voice only if the engine has really been gone for 25 s
    if now - (XACP_ENGINE_READY_T or -1e9) < 25 or st == "starting" then return "wait" end
    return false
  end
  tts_seq = tts_seq + 1
  say_lines[#say_lines + 1] = tts_seq .. "|" .. text:gsub("[\r\n|]", " ")
  if #say_lines > 10 then table.remove(say_lines, 1) end
  -- whole file replaced at once (temp + rename): the engine never reads a half-written phrase
  local tmp = VOICE_DIR .. "say.tmp"
  fwrite(tmp, table.concat(say_lines, "\n") .. "\n")
  os.remove(VOICE_DIR .. "say.txt")
  os.rename(tmp, VOICE_DIR .. "say.txt")
  return true
end

local vosk_status_cache, vosk_status_t = "?", -1e9
function XACP_vosk_status()
  local now = g("sim/time/total_running_time_sec") or 0
  if now - vosk_status_t > 1 then
    vosk_status_t = now
    vosk_status_cache = (fread(VOICE_DIR .. "status.txt") or "?"):gsub("%s+$", "")
    -- "ready" left on disk by an engine that crashed: it no longer writes its alive stamp
    if vosk_status_cache == "ready" then
      local alive = tonumber((fread(VOICE_DIR .. "engine_alive.txt") or ""):match("%d+") or "") or 0
      if alive > 0 and os.time() - alive > 10 then vosk_status_cache = "stale" end
    end
  end
  return vosk_status_cache
end

-- Key held = "1" in both modes: the engine listens even while the copilot speaks, and the phrase is
-- sent the moment the key is released (in "always listening" mode the key used to change nothing)
function XACP_vosk_ptt(down)
  local t = g("sim/time/total_running_time_sec") or 0
  if down and not vosk.ptt then log("push-to-talk pressed") vosk.ptt_t = t end
  if not down and vosk.ptt and vosk.ptt_t then
    -- (a key that only sends a short pulse cannot be held: seen as a press shorter than 0.3 s)
    log(string.format("push-to-talk released (held %.1f s)", t - vosk.ptt_t))
  end
  vosk.ptt = down
  XACP_PTT_DOWN = down                                          -- (menu: the PTT light)
  fwrite(VOICE_DIR .. "ptt.txt", down and "1" or ((not P.ptt_only) and "open" or "0"))
end

-- keeps the engine alive (it quits 15 s after X-Plane stops writing this), also while paused
-- live "the copilot is speaking" signal from the engine (lip-sync, checklist pacing)
local speak_poll = 0
function XACP_speak_poll(now)
  if not VOSK or not P.voice_zira or now < speak_poll then return end
  speak_poll = now + 0.08
  local st = XACP_vosk_status and XACP_vosk_status() or ""
  XACP_TTS_ACTIVE = (st == "ready" or st == "starting")
  if not XACP_TTS_ACTIVE then XACP_SPEAKING = false return end   -- engine gone: not "speaking" for ever
  local f = io.open(VOICE_DIR .. "speaking.txt", "r")
  if not f then return end
  local v = f:read("*l")
  f:close()
  local s = (v == "1")
  if XACP_SPEAKING and not s then XACP_SPEAK_END = now end
  XACP_SPEAKING = s
end

-- The push-to-talk KEY read by the voice engine itself (Windows keyboard, while X-Plane is the
-- active window): seen in the sim, X-Plane did not always pass the key press on to the command
-- (a window holding the keyboard), so the captain's key worked once in a whole flight. The engine
-- writes ptt_hw.txt ("1" key held); the X-Plane command still works too (joystick button).
do                                                              -- (own block: the main chunk's 200 locals limit)
local ptt_hw_poll_t, ptt_hw_prev = 0, false
function XACP_ptt_hw_poll(now)
  if not VOSK or now < ptt_hw_poll_t then return end
  ptt_hw_poll_t = now + 0.05
  local f = io.open(VOICE_DIR .. "ptt_hw.txt", "r")
  local hw, line = false, nil
  if f then line = f:read("*l") hw = (line == "1") f:close() end
  -- "x": push-to-talk only asked, but no key / button bound to the command in X-Plane: the engine
  -- keeps the microphone open (else he would never hear anything) - said once, shown in the bar
  local nokey = (line == "x")
  if nokey and not XACP_PTT_NOKEY then
    log("push-to-talk only: no key / button bound to XAnimCopilotPlus/push_to_talk in X-Plane - microphone open")
    XACP_TOAST = { text = XACP_T("PTT : aucune touche reglee dans X-Plane, micro ouvert", "PTT: no key bound in X-Plane, microphone open"),
                   t = now, kind = "again" }
  end
  XACP_PTT_NOKEY = nokey
  if hw then ptt_active_t = now end                             -- what is heard now is the captain
  if hw ~= ptt_hw_prev then
    log(hw and "push-to-talk pressed (key read by the voice engine)" or "push-to-talk released (key read by the voice engine)")
    ptt_hw_prev = hw
  end
  XACP_PTT_HW = hw
  XACP_PTT_DOWN = hw or (vosk.ptt == true)                      -- (the bar's light)
end
end

function XACP_vosk_heartbeat(now)
  if not VOSK or now < vosk.beat then return end
  vosk.beat = now + 1
  fwrite(VOICE_DIR .. "heartbeat.txt", tostring(os.time()))
  if vosk.ptt == nil then XACP_vosk_ptt(false) end
  -- watchdog: the engine stopped by itself (X-Plane froze while loading, crash...): started again,
  -- at most once every 30 s (unless the captain's own restart is in progress)
  -- (not in the first 30 s: the engine started with the module is still loading its models)
  if not vosk.watch then vosk.watch = now + 30 end
  if now >= vosk.watch then
    vosk.watch = now + 10
    local alive = tonumber((fread(VOICE_DIR .. "engine_alive.txt") or ""):match("%d+") or "") or 0
    local st = (fread(VOICE_DIR .. "status.txt") or ""):gsub("%s+$", "")
    if os.time() - alive > 12 and st ~= "starting" and now - (vosk.started_t or -1e9) > 30 then
      vosk.started_t = now
      log("voice engine was not running (" .. st .. "): started again")
      pcall(vosk_start)
    end
  end
end

local function vosk_tick(now)
  if not VOSK then return end
  if now < vosk.next then return end
  vosk.next = now + 0.2
  local s = fread(VOICE_DIR .. "recognized.txt")
  if not s then return end
  -- the last phrases, one per line "<seq>|<text>": every new one, in order (a phrase and its
  -- second reading can come within the same 0.2 s)
  local new, top = {}, nil
  for line in s:gmatch("[^\r\n]+") do
    local n, txt = line:match("^(%d+)|(.*)$")
    n = tonumber(n)
    if n then
      top = math.max(top or n, n)
      if vosk.seq and n > vosk.seq then new[#new + 1] = { n, txt } end
    end
  end
  if top == nil then return end
  if vosk.seq == nil or top < vosk.seq then vosk.seq = top return end   -- what was heard before we started / engine restarted
  table.sort(new, function(a, b) return a[1] < b[1] end)
  vosk.seq = top
  for _, e in ipairs(new) do
    -- "<Vosk>\t<other readings>": each reading tidied, the tabs kept
    local parts = {}
    for p in ((e[2] or "") .. "\t"):gmatch("([^\t]*)\t") do
      parts[#parts + 1] = p:upper():gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
    end
    local txt = table.concat(parts, "\t"):gsub("\t+$", "")
    if parts[1] and parts[1] ~= "" then sr_process(txt, now) end
  end
end

if VOSK then
  local ok, err = pcall(vosk_start)
  if ok then log("voice: Vosk engine (XSpeechRecog not used)")
  else VOSK = false log("voice: could not start Vosk (" .. tostring(err) .. "), using XSpeechRecog") end
end

local function sr_tick(now)
  xanim_talk_tick(now)
  takeoff_fallback(now)
  if XACP_SAYAGAIN_DUE and now >= XACP_SAYAGAIN_DUE then
    XACP_SAYAGAIN_DUE, XACP_SAYAGAIN_T = nil, now
    say("say again, captain")
  end
  if VOSK then vosk_tick(now) return end
  if not sr_ok then return end
  if now < sr_next then return end
  sr_next = now + 0.25
  local txt = XACP_sr_text
  if type(txt) ~= "string" then return end
  txt = txt:gsub("%z.*$", ""):upper():gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
  if txt == "" then sr_last = "" return end
  if txt == sr_last then return end
  sr_last = txt
  sr_process(txt, now)
  press(SR_RESET)
end

-- One push-to-talk button for both speech engines (XAnimCopilot + XSpeechRecog)
-- v1.5: only XSpeechRecog listens (XAnimCopilot's engine is off: Speech Recognition=0)
local PTT_CMDS = { nil, "XSpeechRecog/Configuration/PTT_Conf_Key" }
-- Restart both speech engines (off, then on 2.5 s later): use it if the copilot
-- suddenly stops hearing you (microphone taken by another app, engine stuck...)
local VOICE_TOGGLES = { "XSpeechRecog/Configuration/SpeechRecog_toggle" }
local voice_restart_at = nil

-- XSpeechRecog does not publish its on/off state: we follow it in X-Plane's
-- Log.txt. It switches itself OFF when it loses the microphone ("No Audio");
-- the module then switches it back ON automatically.
local LOG_PATH = SYSTEM_DIRECTORY and (SYSTEM_DIRECTORY .. "Log.txt")
  or ((SCRIPT_DIRECTORY or ""):gsub("[Rr]esources[/\\][Pp]lugins[/\\][Ff]ly[Ww]ith[Ll]ua[/\\][Ss]cripts[/\\]?$", "") .. "Log.txt")
local log_pos, log_next = nil, 0
local xsr_on, xsr_noaudio, xsr_lost_t = true, false, nil
local recover_times = {}

local xanim_cmds = {}      -- recent XAnimCopilot actions seen in the log: { time, name }

local function parse_log(data, initial)
  local now = g("sim/time/total_running_time_sec") or 0
  for line in data:gmatch("[^\r\n]+") do
    local xc = line:match("XAnimCopilot: Command (.-)%s*$") or line:match("XAnimCopilot: AI (SelfAnim.-)%s*$")
    if xc and not initial then
      xanim_cmds[#xanim_cmds + 1] = { now, xc }
      if #xanim_cmds > 30 then table.remove(xanim_cmds, 1) end
    end
    if line:find("XSpeechRecog: Speech Recognition: No Audio", 1, true) then
      xsr_noaudio = true
    elseif line:find("XSpeechRecog: Speech Recognition: Off", 1, true) or line:find("XSpeechRecog: Speech Recognition Off", 1, true) then
      xsr_on = false
      if xsr_noaudio then xsr_lost_t = (g("sim/time/total_running_time_sec") or 0) end
      xsr_noaudio = false
    elseif line:find("XSpeechRecog: Speech Recognition: Disable", 1, true) then
      -- XSpeechRecog loaded switched OFF (its menu saved "off"): the module switches it on
      xsr_on, xsr_lost_t = false, (g("sim/time/total_running_time_sec") or 0)
    elseif line:find("XSpeechRecog: Speech Recognition: Enable", 1, true) or line:find("XSpeechRecog: Speech Recognition On", 1, true) then
      xsr_on, xsr_lost_t = true, nil
    end
  end
end

local function log_watch_tick(now)
  if now < log_next then return end
  log_next = now + 1
  local f = io.open(LOG_PATH, "rb")
  if not f then return end
  local size = f:seek("end") or 0
  if log_pos == nil then
    f:seek("set", math.max(0, size - 400000))        -- first look: recent state only
  elseif size < log_pos then
    f:seek("set", 0)                                 -- new X-Plane session
  else
    f:seek("set", log_pos)
  end
  local initial = (log_pos == nil)
  local data = f:read("*a") or ""
  f:close()
  log_pos = size
  parse_log(data, initial)
end

local function xsr_toggle() for _, c in ipairs(VOICE_TOGGLES) do press(c) end end

---------------------------------------------------------------------------
-- Gesture recorder: maps each XAnimCopilot gesture to its portion of the
-- copilot model's animation timeline (xanim_counter), so the model can later
-- be driven by this module alone. Written to XAnimCopilot_Plus_gestures.txt
---------------------------------------------------------------------------
-- block: its locals stay inside (LuaJIT allows 200 locals in the main chunk)
local gesture_rec_tick, survey_tick, voice_restart_tick
do
local GEST_FILE = SCRIPT_DIRECTORY .. "XAnimCopilot_Plus_gestures2.txt"
local rec, rec_last_v, rec_still_t = nil, nil, 0
local survey_label = nil          -- name forced by the gesture survey (more reliable than the log)

local function gesture_name(t0, t1)
  if survey_label then return survey_label end
  local best
  for _, c in ipairs(xanim_cmds) do
    if c[1] >= t0 - 2.5 and c[1] <= t1 + 1.5 then best = c[2] end
  end
  return best or "?"
end

-- one line per gesture: name;start;holds;end;eye_at_hold;duration;phase
--   start = first timeline value after leaving rest, holds = values where the
--   counter stood still (hand on the switch), end = last value before rest
local function rec_write(r, now)
  local name = gesture_name(r.t0, now)
  survey_label = nil                                -- a survey label names one gesture only
  local phase = on_ground() and "ground" or "air"
  local line = string.format("%s;%g;%s;%g;%s;%.1f;%s", name, r.start or -1, table.concat(r.holds, ","),
    r.last or -1, table.concat(r.eyes, ","), now - r.t0, phase)
  local f = io.open(GEST_FILE, "a")
  if f then f:write(line .. "\n") f:close() end
  log("gesture: " .. line)
end

gesture_rec_tick = function(now)
  if NATIVE or not P.gesture_recorder then return end
  local v = g("xanimcopilot/actions/xanim_counter")
  if v == nil then return end
  if rec_last_v == nil then rec_last_v, rec_still_t = v, now return end
  if v ~= rec_last_v then
    if rec == nil then
      rec = { t0 = now, holds = {}, eyes = {}, start = v }
    end
    if v ~= 0 then rec.last = v end
    rec.held = false
    rec_still_t = now
  elseif rec then
    local still = now - rec_still_t
    if v ~= 0 and still > 0.25 and not rec.held then          -- hand resting on a switch / knob
      rec.held = true
      rec.holds[#rec.holds + 1] = tostring(v)
      rec.eyes[#rec.eyes + 1] = tostring(g("xanimcopilot/actions/xanim_eyeturn") or -1)
    end
    if (v == 0 and still > 0.5) or still > 12 then             -- back to rest: gesture complete
      rec_write(rec, now)
      rec = nil
    end
  end
  rec_last_v = v
end

---------------------------------------------------------------------------
-- Gesture survey: on the ground, makes XAnimCopilot perform each of its
-- actions (each switch is put back as it was), while the recorder notes the
-- exact timeline portion of every gesture. ~8 minutes.
---------------------------------------------------------------------------
local SURVEY = {
  -- { XAnim action, presses (to come back to the initial state) }
  { "Landing_Light_Toggle", 2 }, { "Taxi_Lights_Toggle", 2 }, { "AntiCollision_Light_Toggle", 2 },
  { "Position_Light_Toggle", 2 }, { "SeatBelt_Sign_Toggle", 2 }, { "APU_Bleed_Toggle", 2 },
  { "Packs_Toggle", 2 }, { "Engs_Bleeds_Toggle", 2 }, { "IsoValve_Toggle", 2 },
  { "Win_Heat_Toggle", 2 }, { "Probe_Heat_Toggle", 2 }, { "Elec_Hyd_Pumps_Toggle", 2 },
  { "Wings_AI_Toggle", 2 }, { "Engs_AI_Toggle", 2 }, { "FO_FD_Toggle", 2 },
  -- TCAS_Toggle removed: it crashes X-Plane with this aircraft (survey of 18/11/2026)
  { "Starters_Toggle", 2 }, { "Master_Recall", 1 },
  { "Altimeter_Std_Push", 2 }, { "AutoBrake_Toggle", 2 }, { "AutoPilot_CMD_A", 2 },
  { "ATAP_Warning_off", 1 },
}
local survey = nil

function XACP_survey_start()
  if survey then say("survey already running") return end
  if not on_ground() or not pbrake_set() then say("survey on the ground only, parking brake set") return end
  local lever = g("laminar/B738/flt_ctrls/flap_lever") or 0
  survey = { i = 1, n = 0, wait_until = (g("sim/time/total_running_time_sec") or 0) + 4,
             flap0 = math.floor(lever * 8 + 0.5), done = {} }
  -- resume: actions already recorded in the file are skipped
  local f = io.open(GEST_FILE, "r")
  if f then
    for line in f:lines() do
      local nm = line:match("^([%w_]+)#")
      if nm then survey.done[nm] = true end
    end
    f:close()
  end
  while SURVEY[survey.i] and survey.done[SURVEY[survey.i][1]] do survey.i = survey.i + 1 end
  if survey.done["Next_Flap"] then survey.flap = 9 end
  if survey.done["Checklist_Review"] then survey.chk = true end
  press("XAnimCopilot/Configuration/AI_Enable")      -- XAnimCopilot's own logic paused meanwhile
  say("starting gesture survey, hands off the cockpit please")
  log("gesture survey started")
end

survey_tick = function(now)
  if not survey or now < survey.wait_until then return end
  if rec ~= nil then survey.wait_until = now + 0.5 return end   -- previous gesture still playing
  local item = SURVEY[survey.i]
  if item then
    survey.n = survey.n + 1
    if survey.n > item[2] then survey.i, survey.n = survey.i + 1, 0 return end
    survey_label = item[1] .. "#" .. survey.n
    press("XAnimCopilot/Actions/" .. item[1])
    survey.wait_until = now + 4
    return
  end
  -- flaps: every detent out and back, then the checklist in hand
  local nf = ref("xanimcopilot/actions/xanim_nextflap")
  survey.flap = (survey.flap or 0) + 1
  if nf and survey.flap <= 9 then
    local idx = (survey.flap <= 8) and survey.flap or survey.flap0   -- last one: back to the initial detent
    survey_label = "Next_Flap#" .. idx
    nf[0] = idx
    press("XAnimCopilot/Actions/Next_Flap")
    survey.wait_until = now + 5
    return
  end
  if not survey.chk then
    survey.chk = true
    survey_label = "Checklist_Review"
    press("XAnimCopilot/Movements/Checklist_Review")
    survey.wait_until = now + 5
    return
  end
  if not survey.glasses then
    survey.glasses = 1
  end
  if survey.glasses <= 2 then
    survey_label = "Glasses_Toggle#" .. survey.glasses
    press("XAnimCopilot/Movements/Glasses_Toggle")
    survey.glasses = survey.glasses + 1
    survey.wait_until = now + 4
    return
  end
  survey, survey_label = nil, nil
  press("XAnimCopilot/Configuration/AI_Enable")      -- XAnimCopilot's logic back on
  log("gesture survey finished")
  say("gesture survey complete")
end

local vosk_restart_at = nil

function XACP_restart_voice()
  if VOSK then                                        -- stop the Vosk engine, start it again 5 s later
    fwrite(VOICE_DIR .. "ptt.txt", "quit")
    vosk_restart_at = (g("sim/time/total_running_time_sec") or 0) + 5
    log("Vosk restart requested")
    return
  end
  if xsr_on then
    xsr_toggle()                                      -- off now, back on in 2.5 s
    voice_restart_at = (g("sim/time/total_running_time_sec") or 0) + 2.5
  else
    xsr_toggle()                                      -- it was already off: just switch it on
    sr_last = ""
    say("voice recognition on")
  end
  log("voice restart requested (engine was " .. (xsr_on and "on" or "off") .. ")")
end

voice_restart_tick = function(now)
  log_watch_tick(now)
  if vosk_restart_at and now >= vosk_restart_at then
    vosk_restart_at = nil
    vosk.ptt = nil
    pcall(vosk_start)
    say("voice recognition restarted")
  end
  if VOSK then return end                             -- the XSpeechRecog watchdog is not needed
  if voice_restart_at and now >= voice_restart_at then
    voice_restart_at = nil
    xsr_toggle()
    sr_last = ""
    say("voice recognition restarted")
  end
  -- automatic recovery after "No Audio" (max 3 times in 5 minutes)
  if P.voice_autorecover and not xsr_on and xsr_lost_t and now - xsr_lost_t > 2 and voice_restart_at == nil then
    for i = #recover_times, 1, -1 do if now - recover_times[i] > 300 then table.remove(recover_times, i) end end
    xsr_lost_t = nil
    if #recover_times < 3 then
      recover_times[#recover_times + 1] = now
      xsr_toggle()
      sr_last = ""
      log("XSpeechRecog lost the microphone: switched back on")
      say("voice recognition back on")
    else
      log("XSpeechRecog keeps losing the microphone: automatic restart stopped")
      say("voice recognition lost, check your microphone, captain")
    end
  end
end
end

-- The two engines share the same sphinxbase.dll inside X-Plane: starting or
-- stopping them at the very same instant is avoided (0.35 s apart).
local PTT_STAGGER = 0.35
local ptt_state, ptt_second = {}, nil   -- ptt_second = { cmd, down, time }

local function ptt_set(c, down)
  if not cmd_ok(c) or ptt_state[c] == down then return end
  ptt_state[c] = down
  if down then command_begin(c) else command_end(c) end
end

function XACP_ptt(down)
  local now = g("sim/time/total_running_time_sec") or 0
  ptt_active_t = now            -- key pressed or just released: what is heard now is the captain
  if VOSK then XACP_vosk_ptt(down) return end
  ptt_set(PTT_CMDS[2], down)                                   -- XSpeechRecog
  if PTT_CMDS[1] then ptt_second = { PTT_CMDS[1], down, now + PTT_STAGGER } end
end

local function ptt_tick(now)
  if ptt_second and now >= ptt_second[3] then
    ptt_set(ptt_second[1], ptt_second[2])
    ptt_second = nil
  end
end

---------------------------------------------------------------------------
-- THE COPILOT'S LIFE: what a real First Officer / Pilot Monitoring does
-- besides flows and checklists (inspired by FS2Crew / First Officer add-ons):
--   * calls the warnings: master caution with its systems, fire, takeoff config,
--     cabin altitude
--   * cabin crew calls (seats for takeoff, prepare for landing, disarm doors)
--   * takeoff and approach briefings read from the FMC data
--   * fuel check on demand
---------------------------------------------------------------------------
do
local AN = "laminar/B738/annunciator/"
local SIX = { { "fuel", "fuel" }, { "fire", "fire" }, { "apu", "A P U" }, { "flt_cont", "flight controls" },
              { "elec", "elec" }, { "irs", "I R S" }, { "ice", "anti ice" }, { "doors", "doors" }, { "eng", "engine" },
              { "hyd", "hydraulics" }, { "air_cond", "air conditioning" }, { "overhead", "overhead" } }
local prev = {}
local fuel_at_start = nil

local function rising(key, v)
  local was = prev[key]
  prev[key] = v
  return was ~= nil and was < 0.5 and v >= 0.5
end
local function running() return (g("laminar/B738/engine/indicators/N2_percent_1") or 0) > 50 or (g("laminar/B738/engine/indicators/N2_percent_2") or 0) > 50 end

-- the CAPTAIN's own RECALL (either six-pack, held or tapped): the lights it shows are not
-- read aloud (the user: "he reads the warnings when I press recall, annoying"). Seen through
-- the aircraft's commands (no dataref for the button).
function XACP_recall_pressed() XACP_RECALL_T = g("sim/time/total_running_time_sec") or 0 end
if type(wrap_command) == "function" then
  for _, c in ipairs({ "laminar/B738/push_button/capt_six_pack", "laminar/B738/push_button/fo_six_pack" }) do
    pcall(wrap_command, c, "XACP_recall_pressed()", "XACP_recall_pressed()", "XACP_recall_pressed()")
  end
end

function XACP_life_tick(now)
  if not P.enabled then return end
  local air = not on_ground()
  -- warnings (from engine start on: before, the panel is full of normal lights)
  if P.co_warnings and (air or running()) then
    if rising("mc", g(AN .. "master_caution_light") or 0) then
      local names = {}
      for _, s in ipairs(SIX) do
        if (g(AN .. "six_pack_" .. s[1]) or 0) > 0.5 then names[#names + 1] = s[2] end
      end
      -- a RECALL test (his own, or the captain's: on the ground several systems light at once)
      -- is not a failure: no call (the user found it read like a briefing)
      -- RECALL signature: several systems at once on the ground (the captain's own recall check),
      -- or the master caution with no system at all; a real fault on the ground lights ONE system
      local recall = now - (XACP_RECALL_T or -1e9) < 10 or (not air and #names >= 2) or #names == 0
      if not recall then
        say("master caution" .. ((#names > 0) and (", " .. table.concat(names, ", ")) or ""))
      end
    end
    if rising("fire", math.max(g(AN .. "fire_bell_annun") or 0, g(AN .. "fire_bell_annun2") or 0)) then
      say("fire warning, fire warning")
    end
    if rising("tocfg", g("laminar/B738/system/takeoff_config_warn") or 0) then say("takeoff configuration, check flaps and trim") end
    if air and rising("cab", g(AN .. "cabin_alt") or 0) then say("cabin altitude, oxygen masks on") end
  end
  -- parked after the flight, engines still running, APU running: APU generators on the bus
  -- BEFORE the captain cuts the engines (Boeing shutdown procedure) - never a dark aircraft
  if not air and S.flown and pbrake_set() and running() and XACP_apu_gens_steps
     and XACP_apu_ready and XACP_apu_ready()
     and (g("laminar/B738/electrical/apu_power_bus1") or 0) < 0.5 and not fired["apu_gens_park"] then
    fired["apu_gens_park"] = true
    start_flow("apu_gens", XACP_apu_gens_steps(), true)
  end
  if air then fired["apu_gens_park"] = nil end
  -- fuel used: counted from engine start
  if running() and fuel_at_start == nil then fuel_at_start = g("laminar/B738/fuel/total_tank_kgs") end
  if not running() and not air then fuel_at_start = nil end
end

-- cabin crew calls, made by the PM over the PA
-- with the chime first: the first officer presses ATTEND (once or twice), then speaks
local CABIN_CALLS = {
  takeoff = { 2, "cabin crew, seats for takeoff" },        -- line up
  climb   = { 1, nil },                                    -- 10 000 ft in the climb: the crew may get up
  landing = { 1, "cabin crew, prepare for landing" },      -- 10 000 ft in the descent
  final   = { 2, "cabin crew, seats for landing" },        -- gear down on the approach
  arrival = { 1, "cabin crew, disarm doors and cross check" },
}
function XACP_cabin(kind)
  if not P.cabin_calls then return end
  local c = CABIN_CALLS[kind]
  if not c then return end
  if XACP_chime_steps then
    start_flow("chime", XACP_chime_steps(c[1], c[2]), true)   -- right after the procedure running now
  elseif c[2] then
    say(c[2])
  end
end

-- Cruise: a quiet moment (level above FL150 for 3 minutes, no procedure, no checklist, nobody
-- talking for a minute): the first officer tells a joke - the setup, a real pause, the punchline.
-- Once in the cruise, again 25 minutes later on a long flight (3 a flight at most). Asked any
-- time: "tell me a joke" or JOKE in the bar. Never the same one twice before all were told.
do
  local JOKES = {
    { "How do you know if there's a pilot at your party?", "Don't worry. He'll tell you." },
    { "What's the difference between a pilot and a pizza?", "A pizza can feed a family of four." },
    { "How many pilots does it take to change a light bulb?", "Just one. He holds the bulb, and the whole world revolves around him." },
    { "What's the difference between God and an airline captain?", "God doesn't think he's an airline captain." },
    { "Why did the airplane get sent to its room?", "Bad altitude." },
    { "Why did the airplane go to therapy?", "Too much emotional baggage." },
    { "A seven three seven walks into a bar. The bartender says, sorry, we don't serve your type here.",
      "The seven three seven says, no problem. I'm only here for a quick turnaround." },
    { "My wife says I only ever talk about airplanes. I told her that was a terrible approach.",
      "She said it wasn't even stabilized." },
    { "I asked the F M C for the meaning of life.", "It said: unable. Check reserves." },
    { "You know what the F M C and my ex have in common?",
      "Both recalculate every time I change my mind, and both keep saying unable." },
    { "Why does air traffic control always sound so calm?", "Because they're on the ground." },
    { "What do you call a pilot who's afraid of heights?", "Ground staff." },
    { "I told the cabin crew a joke about the landing gear.", "It went right over their heads. Then it came down. Three greens." },
    { "Why do pilots make terrible secret agents?",
      "They announce everything. Ladies and gentlemen, this is your spy speaking." },
    { "What are the three most dangerous words in aviation?", "Hey, watch this." },
    { "Why did the autopilot ask for a raise?", "It does all the flying, and we keep taking the credit." },
    { "What do a pilot and a dentist have in common?", "We both say, this won't hurt a bit, right before the bumps." },
    { "Why don't seven three sevens ever feel lonely?", "Look out the window, captain. There's always another one right behind us." },
    { "Captain, what's the most dangerous part of this flight?", "The coffee in the crew room. Nobody has survived it twice." },
    { "Why did the first officer bring a ladder to work?", "He heard the captain was on another level." },
  }
  local INTRO = { "Captain, quiet cruise. Here's one for you.", "Captain, want to hear a joke?",
                  "Alright, nothing to do for a while. Here's one.", "Captain, I've got one." }
  local bag, punch = {}, nil
  function XACP_tell_joke(asked)
    if #bag == 0 then
      math.randomseed(os.time())
      for i = 1, #JOKES do bag[i] = i end
    end
    local k = table.remove(bag, math.random(#bag))
    local now = g("sim/time/total_running_time_sec") or 0
    say((asked and "" or (INTRO[math.random(#INTRO)] .. " ")) .. JOKES[k][1])
    punch = { text = JOKES[k][2], t = now + 1.5, quiet = nil }
    log("joke " .. k .. (asked and " (asked)" or " (cruise)"))
  end
  -- the punchline: once he has finished the setup, after a real pause (1.3 s of silence)
  function XACP_joke_tick(now)
    if not punch or now < punch.t then return end
    if copilot_busy(now) then punch.quiet = nil return end
    punch.quiet = punch.quiet or now
    if now - punch.quiet < 1.3 then return end
    say(punch.text)
    punch = nil
  end
  -- a quiet cruise moment: nothing running, nobody talking (never during work)
  function XACP_joke_quiet(now)
    return not (XACP_flow_busy_main and XACP_flow_busy_main()) and CL == nil and not CL_PENDING
       and not copilot_busy(now) and now - (XACP_LAST_HEARD or -1e9) > 60 and not XACP_PTT_DOWN and punch == nil
  end
end

local function n(r) local v = g(r) return v and math.floor(v + 0.5) end
local DET = { [0] = "up", "1", "2", "5", "10", "15", "25", "30", "40" }
local AB = { [0] = "R T O", [1] = "off", [2] = "1", [3] = "2", [4] = "3", [5] = "max" }

function XACP_briefing(kind)
  local parts = {}
  local function add(s) if s then parts[#parts + 1] = s end end
  if kind == "takeoff" then
    add("takeoff briefing")
    local tf = n("laminar/B738/FMS/takeoff_flaps")
    if tf and tf > 0 then add("flaps " .. tf) end
    local v1, vr, v2 = n("laminar/B738/FMS/v1_set"), n("laminar/B738/FMS/vr_set"), n("laminar/B738/FMS/v2_set")
    if v1 and v1 > 80 then add("V one " .. v1 .. ", V R " .. vr .. ", V two " .. v2) end
    local alt, hdg = n("laminar/B738/autopilot/mcp_alt_dial"), n("laminar/B738/autopilot/mcp_hdg_dial")
    if alt and alt > 0 then add("initial altitude " .. alt) end
    if hdg then add("heading " .. string.format("%03d", hdg % 360):gsub("(%d)", "%1 "):gsub(" $", "")) end
    local ab = g("laminar/B738/autobrake/autobrake_pos")
    if ab then add("autobrake " .. (AB[ab] or "set")) end
    local fuel = n("laminar/B738/fuel/total_tank_kgs")
    if fuel then add("fuel " .. (math.floor(fuel / 100 + 0.5) * 100) .. " kilos") end
    local dest = g("laminar/B738/fms/dest_fuel") or 0                  -- FMC prediction (thousands)
    if dest > 0.1 and dest < 200 then add(string.format("%.1f at destination", dest)) end
    add("before V one, you call stop and we reject. After V one we continue, and fly the engine out procedure")
  else
    add("approach briefing")
    local la = n("laminar/B738/pressurization/knobs/landing_alt")
    if la then add("field elevation " .. la) end
    local vref = n("laminar/B738/FMS/vref")
    if vref and vref > 80 then add("V ref " .. vref) end
    local af = n("laminar/B738/FMS/approach_flaps")
    if af and af > 0 then add("flaps " .. af) end
    local dh = n("laminar/B738/pfd/dh_pilot")
    if dh and dh > 0 then add("minimums " .. dh) end
    local ab = g("laminar/B738/autobrake/autobrake_pos")
    if ab then add("autobrake " .. (AB[ab] or "set")) end
    local ma = n("laminar/B738/fms/missed_app_alt")
    if ma and ma >= 1000 then add("missed approach altitude " .. ma) end
    add("go around: TOGA, flaps fifteen, positive rate, gear up")
  end
  say(table.concat(parts, ", "))
end

function XACP_fuel_check(auto)
  local fuel = g("laminar/B738/fuel/total_tank_kgs")
  if not fuel then return end
  local s = (auto and "fuel check, " or "fuel ") .. (math.floor(fuel / 100 + 0.5) * 100) .. " kilos"
  if fuel_at_start then s = s .. ", used " .. (math.floor((fuel_at_start - fuel) / 100 + 0.5) * 100) end
  -- the FMC's prediction at the destination (Level Up: thousands, as on the PROGRESS page)
  local dest = g("laminar/B738/fms/dest_fuel") or 0
  if dest > 0.1 and dest < 200 and not on_ground() then s = s .. string.format(", %.1f at destination", dest) end
  say(s)
end

---------------------------------------------------------------------------
-- v2.19: the PM watches the captain, cruise callouts, ATC clearances, varied answers,
-- automatic briefings, flight report, microphone calibration, stream subtitles.
-- (own function: FlyWithLua's limit of 200 local variables)
---------------------------------------------------------------------------
;(function()
  local function now_s() return g("sim/time/total_running_time_sec") or 0 end

  -- ---------- answers that are not always the same words ----------
  -- an order's acknowledgement: "autobrake two" / "autobrake two, set", "landing lights on" /
  -- "landing lights on, checked" - in turn, never on a warning or a value read out
  local VARY_N = {}
  function XACP_vary(text)
    if not P.vary_answers or type(text) ~= "string" or text == "" then return text end
    if text:find("captain") or text:find("unable") or text:find(",") or #text > 32 then return text end
    local n = (VARY_N[text] or 0) + 1
    VARY_N[text] = n
    if n % 2 == 1 then return text end
    return text .. ((text:find(" on$") or text:find(" off$")) and ", checked" or ", set")
  end

  -- ---------- briefings made by the first officer himself ----------
  function XACP_auto_briefing(kind)
    if not P.auto_briefing or not XACP_briefing then return end
    XACP_BRIEFED = XACP_BRIEFED or {}
    if XACP_BRIEFED[kind] then return end
    XACP_BRIEFED[kind] = true
    log("briefing: " .. kind .. " (automatic)")
    XACP_briefing(kind)
  end

  -- ---------- the PM watches the captain (what a real first officer calls) ----------
  local FLAP_LIMIT = { [1] = 250, [2] = 250, [3] = 250, [4] = 210, [5] = 200, [6] = 190, [7] = 175, [8] = 162 }   -- 737-800 placards
  local M = {}
  local function alert(key, text)
    if once(key, text) then log("PM alert: " .. text) end
  end
  function XACP_monitor(now, ground, ias, ra, alt, vs, gear_dn)
    if not P.co_monitor or ground then M.over_t = nil return end
    local idx = math.floor((g("laminar/B738/flt_ctrls/flap_lever") or 0) * 8 + 0.5)
    -- flap placard speed exceeded for 2 s (said again every 20 s while it lasts)
    local lim = FLAP_LIMIT[idx]
    if lim and ias > lim + 3 then
      M.over_t = M.over_t or now
      if now - M.over_t > 2 and now - (M.over_said or -1e9) > 20 then
        M.over_said = now
        say("flap speed, captain")
        log("PM alert: flap speed (" .. math.floor(ias) .. " kt, flaps limit " .. lim .. ")")
      end
    else
      M.over_t = nil
    end
    -- on the approach (descending, flaps 15 or more): gear, autobrake, speedbrake
    local app = (now - S.t_liftoff) > 300 and vs < -300 and idx >= 5
    if app and ra < 1500 and not gear_dn then alert("app_mon_gear", "gear not down, captain") end
    if app and ra < 2500 and gear_dn then
      if (g("laminar/B738/autobrake/autobrake_pos") or 3) == 1 then alert("app_mon_ab", "autobrake off, captain") end
      local sb = g("laminar/B738/flt_ctrls/speedbrake_lever")
      if sb and sb < 0.04 then alert("app_mon_sb", "speedbrake not armed, captain") end
    end
    -- center tank empty with its pumps still ON (he switched them ON at the before start, fuel in
    -- it): the PM switches them OFF (FCOM). Left ON they show LOW PRESSURE and the FUEL master
    -- caution (seen in flight, DABC-LFPG)
    local ctr = g("sim/flightmodel/weight/m_fuel", 1)
    local ctr_on = (g("laminar/B738/fuel/fuel_tank_pos_ctr1") or 0) > 0.5 or (g("laminar/B738/fuel/fuel_tank_pos_ctr2") or 0) > 0.5
    if ctr and ctr < 50 and ctr_on then
      M.ctr_t = M.ctr_t or now
      if now - M.ctr_t > 5 and now - (M.ctr_done or -1e9) > 60 and not flow and not copilot_busy(now) then
        M.ctr_done = now
        log("PM: center tank empty (" .. math.floor(ctr) .. " kg), center pumps OFF")
        voice_task("center_pumps", A_center_pumps_off(), "center tank empty, center pumps off")
      end
    else
      M.ctr_t = nil
    end
    -- QNH below the transition level (when the copilot does not set it himself)
    if not P.auto_altimeter and vs < -300 then
      local tl = g("laminar/B738/FMS/fmc_trans_lvl") or 0
      if tl > 0 and tl < 1000 then tl = tl * 100 end
      if tl > 1000 and alt < tl - 500 and g("laminar/B738/EFIS/baro_set_std_pilot") == 1 then
        alert("app_mon_qnh", "altimeters, Q N H, captain")
      end
    end
  end

  -- ---------- cruise: top of descent, fuel check every 30 minutes ----------
  function XACP_cruise_calls(now, ground, alt, vs)
    if ground then return end
    if M.flight ~= S.t_liftoff then                       -- a new flight (or the script loaded in flight)
      M.flight, M.tod = S.t_liftoff, nil
      M.fuel_next = (S.t_liftoff > 0) and (S.t_liftoff + 1800) or (now + 1800)
    end
    if P.co_tod and not M.tod and now - S.t_liftoff > 300 and alt > 10000 and math.abs(vs) < 500 then
      local td = g("laminar/B738/fms/vnav_td_dist") or 0        -- Level Up FMC: NM to T/D (0 none, 9999 computing)
      if td > 0.5 and td <= 12 then
        M.tod = true
        local done = XACP_FLOWS_DONE and XACP_FLOWS_DONE.descent
        say("approaching top of descent, " .. math.floor(td + 0.5) .. " miles" .. (done and "" or ", ready for the descent procedure"))
        log(string.format("callout: top of descent in %.1f NM", td))
      end
    end
    if P.co_fuel_check and now >= (M.fuel_next or 1e18) and math.abs(vs) < 1500 and CL == nil and not copilot_busy(now) then
      M.fuel_next = now + 1800
      log("callout: fuel check (30 min)")
      XACP_fuel_check(true)
    end
  end

  -- ---------- ATC clearances repeated by the captain ----------
  function XACP_atc(s, now)
    if s == "CLEARED FOR TAKEOFF" then
      if not on_ground() then say("unable, we are airborne") return end
      log("ATC: cleared for takeoff")
      say("cleared for takeoff")
      -- line-up items not done yet (lights, strobes, TA/RA, cabin): the FO does them now
      if (g("laminar/B738/switch/land_lights_left_pos") or 1) < 0.5 then XACP_flow("lineup", true) end
      return
    end
    -- cleared to land: read back, then the landing configuration checked aloud
    local r = {}
    if (g("laminar/B738/controls/gear_handle_down") or 1) < 0.9 then r[#r + 1] = "gear not down" end
    if (g("laminar/B738/flt_ctrls/flap_lever") or 1) < 0.6 then r[#r + 1] = "flaps not set for landing" end
    local sb = g("laminar/B738/flt_ctrls/speedbrake_lever")
    if sb and sb < 0.04 then r[#r + 1] = "speedbrake not armed" end
    log("ATC: cleared to land" .. ((#r > 0) and (" - " .. table.concat(r, ", ")) or ""))
    if #r == 0 then say("cleared to land, landing configuration checked")
    else say("cleared to land. " .. table.concat(r, ", ") .. ", captain") end
  end

  -- ---------- end-of-flight report (what to correct: misheard phrases, missed callouts) ----------
  function XACP_flight_report(auto)
    local buf = XACP_LOGBUF or {}
    local first = 1
    for i = #buf, 1, -1 do if buf[i]:find("flow start: preflight", 1, true) then first = i break end end
    local t0 = (buf[first] or os.date("%H:%M:%S ")):sub(1, 8)
    local heard, orders, kept, ignored = 0, 0, 0, 0
    local again, errors, calls, flows, cls = {}, {}, {}, {}, {}
    for i = first, #buf do
      local l = buf[i]
      local m = l:sub(10)
      if m:find("^heard: ") then heard = heard + 1 end
      if m:find("^voice command: ") then orders = orders + 1 end
      if m:find("kept until the item", 1, true) then kept = kept + 1 end
      if m:find("ignored (item not read yet)", 1, true) then ignored = ignored + 1 end
      if m:find("SAY AGAIN", 1, true) or m:find("not understood", 1, true) then again[#again + 1] = l end
      if m:find("error", 1, true) then errors[#errors + 1] = l end
      if m:find("^PM alert") or m:find("^callout") or m:find("^ATC") or m:find("^briefing") or m:find("^joke") then calls[#calls + 1] = l end
      if m:find("^flow start: ") then flows[#flows + 1] = l end
      if m:find("^checklist: %a") and not m:find("'", 1, true) and not m:find("no answer", 1, true) then cls[#cls + 1] = l end
    end
    -- the voice engine's own log: phrases thrown away although loud and sure enough (maybe the captain)
    local maybe = {}
    local vf = io.open(VOICE_DIR .. "voice_log.txt", "r")
    if vf then
      for l in vf:lines() do
        local t = l:sub(1, 8)
        if t >= t0 and l:find("thrown away", 1, true) then
          local c, pk, nz = l:match("conf ([%d%.]+)%s+peak (%d+) / noise (%d+)")
          c, pk, nz = tonumber(c), tonumber(pk), tonumber(nz)
          if c and pk and nz and c >= 0.6 and pk >= 2.5 * math.max(nz, 1) then maybe[#maybe + 1] = l end
        end
      end
      vf:close()
    end
    local o = {}
    local function add(s) o[#o + 1] = s end
    local function list(title, t, max)
      add("")
      add(title .. " (" .. #t .. ")")
      for i = math.max(1, #t - (max or 40) + 1), #t do add("  " .. t[i]) end
    end
    local T = XACP_T
    add("XAnimCopilot+ v" .. XACP_VERSION .. T(" - rapport de vol du ", " - flight report, ") .. os.date("%d/%m/%Y %H:%M"))
    add(T("Depuis ", "Since ") .. t0 .. T(" (debut du preflight, sinon chargement du script)", " (start of the preflight, else script load)"))
    add("")
    add(T("VOIX", "VOICE"))
    add(T("  phrases entendues : ", "  phrases heard: ") .. heard .. T("   ordres / reponses executes : ", "   orders / answers done: ") .. orders
        .. T("   say again / pas compris : ", "   say again / not understood: ") .. #again)
    add(T("  CHECK donnes pendant la lecture d'un item, gardes : ", "  CHECK given while an item was read, kept: ") .. kept
        .. T("   perdus : ", "   lost: ") .. ignored)
    list(T("PAS COMPRIS (a corriger)", "NOT UNDERSTOOD (to fix)"), again)
    list(T("PEUT-ETRE MANQUEES (moteur vocal : jetees mais fortes et sures)", "MAYBE MISSED (voice engine: thrown away although loud and sure)"), maybe)
    list("PROCEDURES", flows)
    list("CHECKLISTS", cls)
    list(T("ANNONCES / ALERTES DU PM / ATC / BRIEFINGS", "CALLOUTS / PM ALERTS / ATC / BRIEFINGS"), calls)
    list(T("ERREURS DU SCRIPT", "SCRIPT ERRORS"), errors, 20)
    local name = T("rapport_vol_", "flight_report_") .. os.date("%Y-%m-%d_%Hh%M") .. ".txt"
    local path = VOICE_DIR .. "reports/" .. name
    local f = io.open(path, "w")
    if not f then path = VOICE_DIR .. name f = io.open(path, "w") end
    if not f then log("flight report: could not write " .. path) return nil end
    f:write(table.concat(o, "\n") .. "\n")
    f:close()
    log("flight report written: " .. path)
    XACP_TOAST = { text = T("rapport de vol : ", "flight report: ") .. name, t = now_s(), kind = "ok" }
    if auto then say("flight report saved") end
    return path
  end

  -- ---------- microphone calibration (10 s, led by the voice engine) ----------
  local calib = nil
  function XACP_mic_calibrate()
    if not VOSK then say("voice engine not running, captain") return end
    local f = io.open(VOICE_DIR .. "calib.txt", "w")
    if not f then return end
    f:write("start")
    f:close()
    calib = { t = now_s() }
    log("microphone calibration started")
    XACP_TOAST = { text = XACP_T("calibration micro : repetez les 3 phrases du copilote", "microphone check: repeat the copilot's 3 phrases"),
                   t = now_s(), kind = "info" }
  end
  local function calib_poll(now)
    if not calib or now - (calib.poll or 0) < 1 then return end
    calib.poll = now
    local f = io.open(VOICE_DIR .. "calib.txt", "r")
    if not f then return end
    local s = (f:read("*a") or ""):gsub("%s+$", "")
    f:close()
    if s:find("^done") then
      log("microphone calibration: " .. s)
      XACP_TOAST = { text = XACP_T("micro : ", "microphone: ") .. s:gsub("^done%s*", ""), t = now, kind = "ok" }
      calib = nil
    elseif now - calib.t > 90 then
      log("microphone calibration: no answer from the voice engine")
      calib = nil
    end
  end

  -- ---------- keyboard: always back to X-Plane ----------
  -- A click on one of our windows (bar, menu, settings) could leave X-Plane's keyboard focus on it:
  -- the push-to-talk key then went to the window instead of X-Plane (seen in flight: the PTT key
  -- worked once, before the first click on the bar, never after). None of our windows types text:
  -- the focus is given back to X-Plane at once (XPLM through LuaJIT's ffi; nothing if unavailable).
  local KB = { state = nil, said = -1e9 }
  function XACP_kb_release(wnds)
    if KB.state == false then return end
    if KB.state == nil then
      KB.state = false
      local okf, ffi = pcall(require, "ffi")
      if not okf or not ffi then return end
      pcall(ffi.cdef, "int XPLMHasKeyboardFocus(void * inWindowID); void XPLMTakeKeyboardFocus(void * inWindow);")
      local sd = SYSTEM_DIRECTORY or ""
      for _, nm in ipairs({ sd .. "Resources/plugins/XPLM_64.dll", sd .. "Resources/plugins/XPLM_64.so",
                            sd .. "Resources/plugins/XPLM.framework/XPLM", "XPLM_64" }) do
        local ok, lib = pcall(ffi.load, nm)
        if ok and lib and pcall(function() return lib.XPLMTakeKeyboardFocus end) then
          KB.lib, KB.ffi, KB.state = lib, ffi, true
          break
        end
      end
      if not KB.state then return end
    end
    for _, w in ipairs(wnds) do
      local ok, h = pcall(float_wnd_get_xplm_handle, w)
      if ok and h then
        if type(h) == "number" then h = KB.ffi.cast("void *", h) end
        local ok2, has = pcall(KB.lib.XPLMHasKeyboardFocus, h)
        if ok2 and has == 1 then
          pcall(KB.lib.XPLMTakeKeyboardFocus, nil)
          local now = now_s()
          if now - KB.said > 30 then KB.said = now log("keyboard focus given back to X-Plane (push-to-talk key)") end
        end
      end
    end
  end

  -- ---------- sharp text: imgui's own font, at its native size or exactly twice it ----------
  -- That font is drawn pixel for pixel: at x1 (or x2) it is sharp; at 1.2, 1.35, 1.45... it was
  -- smeared ("pixelated", the user). FlyWithLua's custom fonts (imgui_push_font, Roboto) were
  -- tried and REMOVED: with them, X-Plane crashed in flight inside FlyWithLua (imgui's font cache,
  -- ImGuiStorage::GetVoidPtrRef) seconds after a second window opened (FlyWithLua 2.8.16).
  XACP_FONT = XACP_FONT or {}
  local function font_scale(px) return (px >= 21) and 2 or 1 end
  function XACP_font_push(px)
    local F = XACP_FONT
    local sc = font_scale(px)
    F.base, F.px, F.roboto = 13, 13 * sc, false
    pcall(imgui.SetWindowFontScale, sc)
    return false                                          -- (nothing pushed: nothing to pop)
  end
  function XACP_font_size(px)                             -- another size: still x1 or x2
    local F = XACP_FONT
    local sc = font_scale(px)
    F.px = 13 * sc
    pcall(imgui.SetWindowFontScale, sc)
  end
  function XACP_font_pop(pushed)
    pcall(imgui.SetWindowFontScale, 1)
    if pushed and type(imgui.PopFont) == "function" then pcall(imgui.PopFont) end
  end
  -- a window of ours: no background, no border, no scrollbar ever painted (FlyWithLua's own way:
  -- the colours pushed once, right after the window is created, for that window only)
  function XACP_wnd_clear()
    local C = imgui.constant and imgui.constant.Col
    if type(C) ~= "table" or type(imgui.PushStyleColor) ~= "function" then return end
    for _, k in ipairs({ "WindowBg", "Border", "BorderShadow", "ScrollbarBg", "ScrollbarGrab",
                         "ScrollbarGrabHovered", "ScrollbarGrabActive" }) do
      if C[k] then pcall(imgui.PushStyleColor, C[k], 0x00000000) end
    end
  end

  -- ---------- stream mode: subtitles (like FlightFactor's): plain text at the bottom ----------
  -- nothing behind them: crisp white text with a soft black outline all around, the order he
  -- understood (soft amber, 3 s), then what the F/O says (white); a long phrase (briefing) shown
  -- piece by piece while it is spoken
  local swnd, SW, SH = nil, 1100, 76
  local ST = { lines = {} }
  local WPS, CHUNK = 1 / 0.36, 11                         -- the voice's words per second, words on screen
  function XACP_stream_lines(now)                         -- (also used by the test bench)
    local lines = {}
    local t = XACP_TOAST
    if t and now - t.t < 3 then
      lines[#lines + 1] = { text = t.text, col = (t.kind == "again") and 0xFF5AB4FF or 0xFF9CD8F0, who = "capt" }
    end
    local s = XACP_LAST_SAID
    if s then
      local words = {}
      for w in s.text:gmatch("%S+") do words[#words + 1] = w end
      local el = now - s.t
      if #words > 0 and el < #words / WPS + 1.5 then
        local k = math.min(math.floor(el * WPS / CHUNK), math.floor((#words - 1) / CHUNK))
        lines[#lines + 1] = { text = table.concat(words, " ", k * CHUNK + 1, math.min(#words, (k + 1) * CHUNK)),
                              col = 0xFFFFFFFF, who = "fo" }
      end
    end
    return lines
  end
  -- the text size: ~24 px on a 1080 p screen, following the screen's height
  local function sub_px()
    local sh = SCREEN_HIGHT or SCREEN_HEIGHT or 1080
    return math.floor(math.max(20, math.min(34, sh / 45)) + 0.5)
  end
  local function stream_draw()
    local px = XACP_FONT.px or sub_px()
    local lh = math.floor(px * 1.3 + 0.5)                     -- line height
    local ow = math.max(1.5, px * 0.075)                      -- outline width
    local lines = ST.lines
    for i, ln in ipairs(lines) do
      local ok, tw = pcall(imgui.CalcTextSize, ln.text)
      if not ok or type(tw) ~= "number" or tw <= 0 then tw = #ln.text * px * 0.5 end
      local x0 = math.floor(math.max(6, (SW - tw) / 2) + 0.5)
      local y0 = math.floor(SH - 6 - (#lines - i + 1) * lh + 0.5)   -- the last line always at the bottom
      for k = 0, 11 do                                      -- a black outline all around (12 directions)
        local an = k * math.pi / 6
        imgui.DrawList_AddText(x0 + math.cos(an) * ow, y0 + math.sin(an) * ow, 0xE0000000, ln.text)
      end
      imgui.DrawList_AddText(x0, y0, ln.col, ln.text)
    end
  end
  function XACP_stream_build(wn, x, y)
    local pushed = XACP_font_push(sub_px())
    local ok, err = pcall(stream_draw)
    XACP_font_pop(pushed)                                   -- (always: the font stack stays balanced)
    imgui.SetNextWindowBgAlpha(0.0)
    if not ok then error(err, 0) end
  end
  function XACP_stream_build_safe(wn, x, y) XACP_safe(XACP_stream_build, wn, x, y) end
  function XACP_stream_state() return swnd ~= nil, P.stream_mode end      -- (test bench)
  function XACP_monitor_state() return M end                              -- (test bench)
  function XACP_stream_tick(now)
    calib_poll(now)
    local on = P.stream_mode and type(float_wnd_create) == "function"
    if on and not swnd then
      swnd = float_wnd_create(SW, SH, 0, true)            -- 0: no frame, clicks go through to the cockpit
      XACP_wnd_clear()                                    -- nothing behind the subtitles
      float_wnd_set_imgui_builder(swnd, "XACP_stream_build_safe")
      ST.geo = nil
    elseif not on and swnd then
      float_wnd_destroy(swnd)
      swnd = nil
    end
    if not swnd then return end
    if now - (ST.t or 0) > 0.2 then ST.t = now ST.lines = XACP_stream_lines(now) end
    local sw = SCREEN_WIDTH or 1920
    local l = math.floor((sw - SW) / 2)
    local geo = l .. " " .. sw
    if ST.geo ~= geo and type(float_wnd_set_geometry) == "function" then
      ST.geo = geo
      pcall(float_wnd_set_geometry, swnd, l, 30 + SH, l + SW, 30)   -- bottom centre, low on the screen
    end
  end
end)()
end

---------------------------------------------------------------------------
-- Main loop
---------------------------------------------------------------------------
local last_eval = 0

function XACP_tick()
  local now = g("sim/time/total_running_time_sec")
  if now == nil then return end
  ptt_tick(now)
  speech_tick(now)
  XACP_vosk_heartbeat(now)
  XACP_speak_poll(now)
  XACP_ptt_hw_poll(now)
  if XACP_update_tick then
    local okU, errU = pcall(XACP_update_tick, now)
    if not okU then log("error in update: " .. tostring(errU)) end
  end
  if g("sim/time/paused") == 1 or g("sim/time/is_in_replay") == 1 then return end
  -- each part protected: an error stops that part cleanly (no frozen copilot, no held switch)
  local function run(name, fn)
    local ok, err = pcall(fn, now)
    if ok then return end
    log("error in " .. name .. ": " .. tostring(err))
    if XACP_HELD_CMD then command_end(XACP_HELD_CMD) XACP_HELD_CMD = nil end
    if name == "flow" then flow = nil pending = {} end
    if name == "dials" then for k in pairs(dials) do dials[k] = nil end end
    if name == "body" then body.cur = nil body.queue = {} end
    if name == "checklist" and XACP_cl_abort then XACP_cl_abort() end
  end
  run("flow", flow_tick)
  run("dials", dial_tick)
  run("voice", sr_tick)
  run("voice restart", voice_restart_tick)
  run("gesture recorder", gesture_rec_tick)
  run("survey", survey_tick)
  run("body", ANIM.body_tick)
  run("checklist", checklist_tick)
  run("life", XACP_life_tick)
  if XACP_joke_tick then run("joke", XACP_joke_tick) end
  if XACP_stream_tick then run("stream", XACP_stream_tick) end
  if XACP_menu_tick then run("menu", XACP_menu_tick) end
  if XACP_bar_tick then run("bar", XACP_bar_tick) end
  if now - last_eval < 0.1 then return end
  last_eval = now
  if P.enabled then
    local ok, err = pcall(evaluate, now)
    if not ok then log("error: " .. tostring(err)) end
  end
end

do_every_frame("XACP_safe(XACP_tick)")
-- the copilot bar (bottom left) is an imgui window, built from the frame loop (XACP_bar_tick)

---------------------------------------------------------------------------
-- Settings window
---------------------------------------------------------------------------
local wnd = nil

function XACP_build(w, x, y)
  local T = XACP_T
  imgui.TextUnformatted("XAnimCopilot+ v" .. XACP_VERSION .. "  -  " ..
    (NATIVE and T("COPILOTE NATIF (corps + cerveau maison)", "NATIVE COPILOT (own body + brain)")
            or T("mode XAnimCopilot (plugin present)", "XAnimCopilot mode (plugin installed)")))
  imgui.Separator()
  for _, e in ipairs(PREF_ORDER) do
    -- the option's own name (##id) stays the same in both languages
    local changed, val = imgui.Checkbox(T(e[2], e[3] or e[2]) .. "##" .. e[1], P[e[1]])
    if changed then XACP_set_pref(e[1], val) end
  end
  imgui.Separator()
  imgui.TextUnformatted(T("Procedures Boeing (ordre du vol) :", "Boeing procedures (flight order):"))
  local row = { { "Preflight", "preflight" }, { "Before start", "before_start" }, { "Engine start", "engine_start" },
                { "Before taxi", "before_taxi" }, { "Before takeoff", "before_takeoff" }, { "Line up", "lineup" },
                { "After takeoff", "after_takeoff" }, { "Descent", "descent" }, { "Approach", "approach" },
                { "Landing", "landing" }, { "After landing", "after_landing" }, { "Shutdown", "shutdown" }, { "Secure", "secure" } }
  for i, b in ipairs(row) do
    if (i - 1) % 4 ~= 0 then imgui.SameLine() end
    if imgui.Button(b[1]) then XACP_flow(b[2]) end
  end
  imgui.TextUnformatted(T("Checklist suivante : ", "Next checklist: ") .. (XACP_NEXT_CL or "-"))
  imgui.Separator()
  if flow then
    imgui.TextUnformatted(T("Flow en cours : ", "Flow running: ") .. flow.name .. " (" .. flow.i .. "/" .. #flow.steps .. ")")
  else
    imgui.TextUnformatted(T("Aucun flow en cours", "No flow running"))
  end
  if imgui.Button(T("Test voix", "Voice test") .. "##vt") then say("copilot plus, ready") end
  imgui.SameLine()
  if imgui.Button(T("Relancer la reconnaissance vocale", "Restart the voice recognition") .. "##vr") then XACP_restart_voice() end
  if not NATIVE then
    if imgui.Button(T("Cartographier les gestes (au sol, frein serre, ~8 min)", "Map the gestures (on the ground, brake set, ~8 min)") .. "##sv") then
      XACP_survey_start()
    end
  end
  imgui.Separator()
  local last = (sr_heard ~= "" and sr_heard or "-")
  if VOSK then
    local st = (XACP_vosk_status and XACP_vosk_status()) or "?"
    imgui.TextUnformatted(T("Voix : Vosk (", "Voice: Vosk (") .. st .. T(")  -  derniere phrase : ", ")  -  last phrase: ") .. last)
  elseif sr_ok then
    imgui.TextUnformatted(T("XSpeechRecog : actif  -  derniere phrase : ", "XSpeechRecog: active  -  last phrase: ") .. last)
  else
    imgui.TextUnformatted(T("XSpeechRecog : non detecte (commandes vocales indisponibles)", "XSpeechRecog: not found (no voice commands)"))
  end
end

-- an option changed: applied AT ONCE (the push-to-talk mode used to wait for the next key press:
-- "option on, but he still hears everything")
function XACP_set_pref(k, v)
  if P[k] == nil then return end
  P[k] = v
  save_prefs()
  if k == "ptt_only" and VOSK and XACP_vosk_ptt then XACP_vosk_ptt(false) end
  if k == "update_check" and XACP_update_ctx then XACP_update_ctx() end
end

function XACP_on_close(w)
  wnd = nil
  save_prefs()
end
function XACP_get_pref(k) return P[k] end
function XACP_settings_wnd() return wnd end                     -- (keyboard focus given back to X-Plane)
function XACP_build_safe(w, x, y) XACP_safe(XACP_build, w, x, y) end
function XACP_on_close_safe(w) XACP_safe(XACP_on_close, w) end

function XACP_open()
  if wnd then return end
  wnd = float_wnd_create(520, 560, 1, true)
  float_wnd_set_title(wnd, "XAnimCopilot+")
  float_wnd_set_imgui_builder(wnd, "XACP_build_safe")
  float_wnd_set_onclose(wnd, "XACP_on_close_safe")
end

function XACP_close()
  if wnd then float_wnd_destroy(wnd) wnd = nil end
end

function XACP_toggle_window()
  if wnd then XACP_close() else XACP_open() end
end

function XACP_toggle_enabled()
  P.enabled = not P.enabled
  save_prefs()
  say(P.enabled and "copilot callouts on" or "copilot callouts off")
end

---------------------------------------------------------------------------
-- COPILOT MENU (like JARDesign's copilot panel): small and out of the way.
--   mini   : one line, the NEXT logical action of the flight + [+]
--   full   : NEXT + tabs Procedures / Commandes / Checklists / Annonces
-- Every button goes through the very same path as the voice (same gestures, same checks:
-- "unable, we are on the ground", flap speed limits, confirmations...). The click is only
-- recorded while the window draws; the action runs in the frame loop.
-- (inside its own function: LuaJIT allows 200 locals per function, the main chunk is full)
---------------------------------------------------------------------------
;(function()
local MENU_FILE = SCRIPT_DIRECTORY .. "XAnimCopilot_Plus_menu.ini"
local M = { open = false, mini = false, tab = 1, l = -1, t = -1 }
local mwnd = nil
local todo = {}
local W_FULL, H_FULL, H_MINI, W_MINI = 360, 345, 44, 300

local function m_load()
  local f = io.open(MENU_FILE, "r")
  if not f then return end
  for line in f:lines() do
    local k, v = line:match("^%s*([%w_]+)%s*=%s*(%S+)")
    if k == "open" or k == "mini" then M[k] = (v == "true")
    elseif k == "tab" or k == "l" or k == "t" then M[k] = tonumber(v) or M[k] end
  end
  f:close()
end
local function m_save()
  if mwnd and type(float_wnd_get_geometry) == "function" then
    local ok, l, t = pcall(float_wnd_get_geometry, mwnd)
    if ok and l and t then M.l, M.t = l, t end
  end
  local f = io.open(MENU_FILE, "w")
  if not f then return end
  f:write(string.format("open=%s\nmini=%s\ntab=%d\nl=%d\nt=%d\n", tostring(M.open), tostring(M.mini), M.tab, M.l, M.t))
  f:close()
end
m_load()

local function act(kind, arg, label)
  todo[#todo + 1] = { kind, arg }
  log("menu: " .. (label or tostring(arg)))
end

-- the clicks, run here (frame loop), never while the window draws
function XACP_menu_tick(now)
  while #todo > 0 do
    local a = table.remove(todo, 1)
    if a[1] == "flow" then XACP_flow(a[2])                         -- a click is a clear order: no "confirm ...?"
    elseif a[1] == "cmd" then sr_handle(a[2], now)               -- the voice's own handler
    elseif a[1] == "stop_cl" then if XACP_cl_abort then XACP_cl_abort() end
    elseif a[1] == "fn" then a[2](now) end
  end
end

-- ---------- state of the aircraft ----------
local function flap_idx() return math.floor((g("laminar/B738/flt_ctrls/flap_lever") or 0) * 8 + 0.5) end
local DET = { [0] = "UP", "1", "2", "5", "10", "15", "25", "30", "40" }
local function gear_down() return (g("laminar/B738/controls/gear_handle_down") or 0) > 0.95 end
local function gear_up() return (g("laminar/B738/controls/gear_handle_down") or 1) < 0.6 end
local function done(f) return XACP_FLOWS_DONE and XACP_FLOWS_DONE[f] end
local CL_PHRASE = { preflight = "PRE-FLIGHT", ["before start"] = "BEFORE START", ["before taxi"] = "BEFORE TAXI",
  ["before takeoff"] = "BEFORE TAKEOFF", ["after takeoff"] = "AFTER TAKEOFF", descent = "DESCEND",
  approach = "APPROACH", landing = "LANDING", shutdown = "SHUTDOWN", secure = "SECURE" }
local CL_ORDER = { "preflight", "before start", "before taxi", "before takeoff", "after takeoff", "descent",
  "approach", "landing", "shutdown", "secure" }
local PHASE_FR = { [0] = "Avion froid", "Parking", "Mise en route", "Moteurs tournants", "Roulage", "Decollage",
  "Montee", "Croisiere", "Descente", "Approche", "Atterrissage", "Roulage arrivee", "Parking arrivee" }
local PHASE_EN = { [0] = "Cold aircraft", "Parked", "Engine start", "Engines running", "Taxi", "Takeoff",
  "Climb", "Cruise", "Descent", "Approach", "Landing", "Taxi in", "Parked (arrival)" }
local PHASE_NAME = setmetatable({}, { __index = function(_, k) return (P.ui_english and PHASE_EN or PHASE_FR)[k] end })
local T = XACP_T

-- The NEXT logical actions of the flight (Boeing order): up to two { label, kind, arg }
function XACP_menu_next()
  local out = {}
  local function add(label, kind, arg) if #out < 2 then out[#out + 1] = { label, kind, arg } end end
  local function cl(k) add("CHECKLIST " .. CL_PHRASE[k], "cmd", CL_PHRASE[k] .. " CHECKLIST") end
  local ck, item
  if XACP_cl_current then ck, item = XACP_cl_current() end
  if ck then add("CHECK  (" .. (item or ck) .. ")", "cmd", "CHECK") return out end   -- answer the item
  if flow then add(T("En cours : ", "Running: ") .. flow.name:gsub("_", " "), nil, nil) end
  local ph = XACP_phase and XACP_phase() or 1
  local due = XACP_cl_due and XACP_cl_due()
  local fi = flap_idx()
  local vs = g("sim/cockpit2/gauges/indicators/vvi_fpm_pilot") or 0
  local ra = g("sim/cockpit2/gauges/indicators/radio_altimeter_height_ft_pilot") or 99999
  local apu = (g("sim/cockpit2/electrical/APU_N1_percent") or 0) > 95
  if ph == 0 then
    add(T("Avion sans courant : batterie / GPU", "No power: battery / GPU"), nil, nil)
  elseif ph == 1 then
    local apu_off = (g("sim/cockpit2/electrical/APU_N1_percent") or 0) < 5
    if not done("preflight") then add("PREFLIGHT", "flow", "preflight") return out end
    if due == "preflight" then
      cl("preflight")
      if apu_off then add("APU START", "cmd", "A.P.U. START") end
      return out
    end
    if apu_off then add("APU START", "cmd", "A.P.U. START") end
    if not done("before_start") then add("BEFORE START", "flow", "before_start")
    elseif due == "before start" then cl("before start")
    else add("START ENGINES", "flow", "engine_start") end
  elseif ph == 2 then
    add(T("Mise en route en cours", "Engine start in progress"), nil, nil)
  elseif ph == 3 or ph == 4 then
    if due == "before taxi" then cl("before taxi") end
    if not done("before_takeoff") then add("BEFORE TAKEOFF", "flow", "before_takeoff")
    elseif due == "before takeoff" then cl("before takeoff")
    elseif not done("lineup") then add("LINE UP", "flow", "lineup")
    else add("TAKEOFF", "cmd", "TAKEOFF") end
  elseif ph == 5 then
    add(T("Decollage en cours", "Takeoff in progress"), nil, nil)
  elseif ph >= 10 then
    if ph == 12 then
      if not done("shutdown") then add("SHUTDOWN", "flow", "shutdown")
      elseif due == "shutdown" then cl("shutdown")
      elseif not done("secure") then add("SECURE", "flow", "secure")
      elseif due == "secure" then cl("secure") end
    else
      add(T("Apres atterrissage (automatique)", "After landing (automatic)"), nil, nil)
    end
  else                                                           -- airborne
    local climbing = vs > 300
    if gear_down() and climbing and ra < 5000 then add("GEAR UP", "cmd", "GEAR UP") end
    if climbing and gear_up() and fi > 0 then
      local lower = ({ [1] = 0, [2] = 1, [3] = 1, [4] = 3, [5] = 3, [6] = 5, [7] = 5, [8] = 5 })[fi]
      add("FLAPS " .. DET[lower], "cmd", (lower == 0) and "FLAPS UP" or ("FLAPS " .. DET[lower]))
    end
    if due == "after takeoff" then cl("after takeoff") end
    if not climbing then
      if not done("descent") and ph ~= 9 then add("DESCENT", "flow", "descent") end
      if due == "descent" then cl("descent") end
      if due == "approach" then cl("approach") end
      if ph == 9 or (vs < -300 and ra < 5000) then                -- approach: flaps out, gear at 15
        if gear_up() and fi >= 5 then add("GEAR DOWN", "cmd", "GEAR DOWN") end
        local higher = ({ [0] = 1, [1] = 3, [2] = 3, [3] = 5, [4] = 5, [5] = 6, [6] = 7 })[fi]
        if higher then add("FLAPS " .. DET[higher], "cmd", "FLAPS " .. DET[higher]) end
        if due == "landing" then cl("landing") end
      end
    end
  end
  if #out == 0 then add(T("Rien a faire pour l'instant", "Nothing to do for now"), nil, nil) end
  return out
end

-- ---------- drawing ----------
local COL = { next = 0xFFC2701E, next_h = 0xFFE0912F, on = 0xFF3C8A2E, on_h = 0xFF4FA83D, done = 0xFF4A4A4A,
              red = 0xFF2E2EB8, red_h = 0xFF4444D6, tab = 0xFF7A5A2A, off = 0xFF3A3A3A, dim = 0xFF8C8C8C }
local function button(label, w, h, col, col_h, tip)
  local pushed = 0
  if col then
    imgui.PushStyleColor(imgui.constant.Col.Button, col)
    imgui.PushStyleColor(imgui.constant.Col.ButtonHovered, col_h or col)
    pushed = 2
  end
  local r = imgui.Button(label, w or 0, h or 0)
  if pushed > 0 then imgui.PopStyleColor(pushed) end
  if tip and imgui.IsItemHovered() then imgui.SetTooltip(tip) end
  return r
end
local function text(s, col)
  if col then imgui.PushStyleColor(imgui.constant.Col.Text, col) end
  imgui.TextUnformatted(s)
  if col then imgui.PopStyleColor(1) end
end
-- a row of n equal buttons: { { label, active, kind, arg, tip, color } ... }
local function row(items, width)
  local n = #items
  local bw = math.floor((width - (n - 1) * 8) / n)
  for i, it in ipairs(items) do
    if i > 1 then imgui.SameLine() end
    local col, colh = nil, nil
    if it[6] == "red" then col, colh = COL.red, COL.red_h
    elseif it[2] then col, colh = COL.on, COL.on_h end
    if button(it[1], bw, 0, col, colh, it[5]) and it[3] then act(it[3], it[4], it[1]:gsub("##.*", "")) end
  end
end
local function label(s) text(s, COL.dim) end

local function draw_next(width, h)
  local nx = XACP_menu_next()
  local a = nx[1]
  local w1 = (#nx > 1) and math.floor(width * 0.62) or width
  if a then
    local lbl = (a[2] and ">  " or "") .. a[1] .. "##next1"
    if button(lbl, w1, h, a[2] and COL.next or COL.off, a[2] and COL.next_h or COL.off,
              a[2] and T("Prochaine action du vol (ordre Boeing)", "Next action of the flight (Boeing order)") or nil) and a[2] then
      act(a[2], a[3], a[1])
    end
  end
  local b = nx[2]
  if b then
    imgui.SameLine()
    if button((b[2] and "> " or "") .. b[1] .. "##next2", width - w1 - 8, h, b[2] and COL.next or COL.off,
              b[2] and COL.next_h or COL.off) and b[2] then act(b[2], b[3], b[1]) end
  end
end

local function tab_procedures(w)
  local P3 = { { "PREFLIGHT", "preflight" }, { "BEFORE START", "before_start" }, { "ENGINE START", "engine_start" },
               { "BEFORE TAXI", "before_taxi" }, { "BEFORE T/O", "before_takeoff" }, { "LINE UP", "lineup" },
               { "AFTER T/O", "after_takeoff" }, { "DESCENT", "descent" }, { "APPROACH", "approach" },
               { "LANDING", "landing" }, { "AFTER LDG", "after_landing" }, { "SHUTDOWN", "shutdown" },
               { "SECURE", "secure" } }
  label(T("Procedures (vert = faite)", "Procedures (green = done)"))
  for i = 1, #P3, 3 do
    local r = {}
    for k = i, math.min(i + 2, #P3) do
      local p = P3[k]
      r[#r + 1] = { p[1] .. "##f" .. p[2], done(p[2]), "flow", p[2], T("Lancer la procedure ", "Run the procedure ") .. p[1] }
    end
    row(r, w)
  end
  if flow then text(T("En cours : ", "Running: ") .. flow.name:gsub("_", " "), COL.dim) end
end

local function tab_commands(w)
  local fi = flap_idx()
  label(T("Train", "Gear"))
  row({ { "GEAR UP##g", gear_up(), "cmd", "GEAR UP" }, { "GEAR DOWN##g", gear_down(), "cmd", "GEAR DOWN" } }, w)
  label(T("Volets", "Flaps"))
  local fl = {}
  for k = 0, 8 do fl[#fl + 1] = { DET[k] .. "##fl", fi == k, "cmd", (k == 0) and "FLAPS UP" or ("FLAPS " .. DET[k]) } end
  row(fl, w)
  label("Autobrake")
  local ab = g("laminar/B738/autobrake/autobrake_pos") or -1
  row({ { "RTO##ab", ab == 0, "cmd", "AUTOBRAKE R.T.O." }, { "OFF##ab", ab == 1, "cmd", "AUTOBRAKE OFF" },
        { "1##ab", ab == 2, "cmd", "AUTOBRAKE 1" }, { "2##ab", ab == 3, "cmd", "AUTOBRAKE 2" },
        { "3##ab", ab == 4, "cmd", "AUTOBRAKE 3" }, { "MAX##ab", ab == 5, "cmd", "AUTOBRAKE MAX" } }, w)
  label(T("Pilote automatique", "Autopilot"))
  local function on(r) return (g(r) or 0) > 0.5 end
  row({ { "CMD A##ap", on("laminar/B738/autopilot/cmd_a_status"), "cmd", "AUTOPILOT" },
        { "LNAV##ap", on("laminar/B738/autopilot/lnav_status"), "cmd", "L.NAV MODE" },
        { "VNAV##ap", on("laminar/B738/autopilot/vnav_status1"), "cmd", "V.NAV MODE" },
        { "LVL CHG##ap", on("laminar/B738/autopilot/lvl_chg_status"), "cmd", "LEVEL CHANGE MODE" },
        { "APP##ap", on("laminar/B738/autopilot/app_status"), "cmd", "APPROACH MODE" } }, w)
  label(T("APU / feux / cabine", "APU / lights / cabin"))
  local apu = (g("sim/cockpit2/electrical/APU_N1_percent") or 0) > 95
  local ldg = on("laminar/B738/switch/land_lights_left_pos")
  local belts = (g("laminar/B738/toggle_switch/seatbelt_sign_pos") or 0) >= 1.5
  row({ { apu and "APU OFF##apu" or "APU START##apu", apu, "cmd", apu and "A.P.U. OFF" or "A.P.U. START" },
        { ldg and "LDG LT OFF##ll" or "LDG LT ON##ll", ldg, "cmd", ldg and "LANDING LIGHTS OFF" or "LANDING LIGHTS ON" },
        { belts and "BELTS OFF##sb" or "BELTS ON##sb", belts, "cmd", belts and "SEAT-BELTS OFF" or "SEAT-BELTS ON" } }, w)
  row({ { "START ENGINES##se", false, "flow", "engine_start", T("Mise en route 2 puis 1, puis before taxi", "Start engine 2 then 1, then before taxi") },
        { "TAKEOFF##to", false, "cmd", "TAKEOFF", T("Poussee de decollage (frein relache)", "Takeoff thrust (brake released)") },
        { "GO AROUND##ga", false, "cmd", "GO AROUND", T("Remise des gaz", "Go-around"), "red" } }, w)
end

local function tab_checklists(w)
  local ck, item, i, n
  if XACP_cl_current then ck, item, i, n = XACP_cl_current() end
  if ck then
    text("Checklist " .. ck:upper() .. "  " .. (i or 0) .. "/" .. (n or 0), COL.dim)
    text(item and item:upper() or "...")
    row({ { "CHECK##ans", true, "cmd", "CHECK", T("Repondre a l'item (comme a la voix)", "Answer the item (as by voice)") },
          { T("ARRETER", "STOP") .. "##stop", false, "stop_cl", nil, T("Arreter la checklist", "Stop the checklist"), "red" } }, w)
    return
  end
  local due = XACP_cl_due and XACP_cl_due()
  label(T("Checklists (bleu = due, vert = faite)", "Checklists (blue = due, green = done)"))
  for k = 1, #CL_ORDER, 2 do
    local r = {}
    for m = k, math.min(k + 1, #CL_ORDER) do
      local key = CL_ORDER[m]
      r[#r + 1] = { CL_PHRASE[key] .. "##cl", XACP_cl_done and XACP_cl_done(key), "cmd", CL_PHRASE[key] .. " CHECKLIST" }
    end
    local n2 = #r
    local bw = math.floor((w - (n2 - 1) * 8) / n2)
    for m, it in ipairs(r) do
      if m > 1 then imgui.SameLine() end
      local key = CL_ORDER[k + m - 1]
      local col, colh = nil, nil
      if key == due then col, colh = COL.next, COL.next_h elseif it[2] then col, colh = COL.on, COL.on_h end
      if button(it[1], bw, 0, col, colh) then act("cmd", it[4], it[4]) end
    end
  end
end

local function tab_calls(w)
  label(T("Briefings et infos", "Briefings and info"))
  row({ { "TAKEOFF BRIEFING##b", false, "cmd", "TAKEOFF BRIEFING" }, { "APPROACH BRIEFING##b", false, "cmd", "APPROACH BRIEFING" } }, w)
  row({ { "FUEL CHECK##i", false, "cmd", "FUEL CHECK" }, { "STATUS##i", false, "cmd", "STATUS" },
        { "SPEED##i", false, "cmd", "SPEED" } }, w)
  label(T("Cabine (carillon + annonce)", "Cabin (chime + PA)"))
  row({ { "SEATS TAKEOFF##c", false, "fn", function() if XACP_cabin then XACP_cabin("takeoff") end end },
        { "SEATS LANDING##c", false, "fn", function() if XACP_cabin then XACP_cabin("final") end end },
        { "DISARM DOORS##c", false, "fn", function() if XACP_cabin then XACP_cabin("arrival") end end } }, w)
  label(T("Voix", "Voice"))
  local st = (VOSK and XACP_vosk_status and XACP_vosk_status()) or "-"
  text(T("Moteur : ", "Engine: ") .. st .. T("   derniere phrase : ", "   last phrase: ") .. ((sr_heard ~= "" and sr_heard) or "-"), COL.dim)
  text(XACP_PTT_DOWN and T("Touche push-to-talk : ENFONCEE (recue)", "Push-to-talk key: HELD (received)") or
       T("Touche push-to-talk : relachee (maintenez-la : 'ptt' passe au vert en haut)",
         "Push-to-talk key: released (hold it: 'ptt' turns green at the top)"), XACP_PTT_DOWN and 0xFF4FD14F or COL.dim)
  local ptt_only = P.ptt_only
  row({ { (ptt_only and T("PTT SEUL : OUI", "PTT ONLY: YES") or T("PTT SEUL : NON", "PTT ONLY: NO")) .. "##pm", ptt_only, "fn",
          function() XACP_set_pref("ptt_only", not P.ptt_only) end,
          T("OUI : il n'ecoute que touche enfoncee (rien de la radio ATC)", "YES: listens only while the key is held (no ATC radio)") },
        { T("RELANCER LA VOIX", "RESTART VOICE") .. "##v", false, "fn", function() XACP_restart_voice() end },
        { T("REGLAGES", "SETTINGS") .. "##v", false, "fn", function() XACP_toggle_window() end } }, w)
end

local TABS = { { "Procedures", tab_procedures, "Procedures" }, { "Commandes", tab_commands, "Commands" },
               { "Checklists", tab_checklists, "Checklists" }, { "Annonces", tab_calls, "Calls" } }

function XACP_menu_build(wn, x, y)
  local w = math.max(120, (imgui.GetWindowWidth() or W_FULL) - 16)
  if M.mini then
    draw_next(w - 34, 26)
    imgui.SameLine()
    if button("+##mini", 26, 26, COL.tab, COL.next_h, T("Ouvrir le menu complet", "Open the full menu")) then XACP_menu_set_mini(false) end
    return
  end
  local ph = XACP_phase and XACP_phase() or 0
  text((PHASE_NAME[ph] or "") .. (VOSK and ("   -   " .. T("voix ", "voice ") .. ((XACP_vosk_status and XACP_vosk_status()) or "?")) or ""), COL.dim)
  -- the push-to-talk light: green while the key is held (shows the key really reaches the copilot)
  imgui.SameLine()
  text(XACP_PTT_DOWN and "  [PTT]" or "  ptt", XACP_PTT_DOWN and 0xFF4FD14F or COL.dim)
  imgui.SameLine()
  imgui.SetCursorPosX(w - 18)
  if button("-##mini", 26, 0, COL.tab, COL.next_h, T("Reduire a une ligne", "Shrink to one line")) then XACP_menu_set_mini(true) end
  draw_next(w, 30)
  imgui.Separator()
  local tw = math.floor((w - 3 * 8) / 4)
  for i, t in ipairs(TABS) do
    if i > 1 then imgui.SameLine() end
    if button(T(t[1], t[3]) .. "##tab", tw, 0, (M.tab == i) and COL.tab or COL.off, COL.next_h) then M.tab = i m_save() end
  end
  imgui.Separator()
  local t = TABS[M.tab] or TABS[1]
  t[2](w)
end

local function geometry(mini)
  if not mwnd or type(float_wnd_get_geometry) ~= "function" or type(float_wnd_set_geometry) ~= "function" then return end
  local ok, l, t = pcall(float_wnd_get_geometry, mwnd)
  if not ok or not l then return end
  local wd, ht = mini and W_MINI or W_FULL, mini and H_MINI or H_FULL
  pcall(float_wnd_set_geometry, mwnd, l, t, l + wd, t - ht)
end

function XACP_menu_set_mini(mini)
  M.mini = mini
  geometry(mini)
  m_save()
end

function XACP_menu_on_close(wn)
  m_save()
  mwnd = nil
  M.open = false
  m_save()
end
function XACP_menu_build_safe(wn, x, y) XACP_safe(XACP_menu_build, wn, x, y) end
function XACP_menu_on_close_safe(wn) XACP_safe(XACP_menu_on_close, wn) end

function XACP_menu_open()
  if mwnd then return end
  local wd, ht = M.mini and W_MINI or W_FULL, M.mini and H_MINI or H_FULL
  mwnd = float_wnd_create(wd, ht, 1, true)
  float_wnd_set_title(mwnd, "Copilote")
  float_wnd_set_imgui_builder(mwnd, "XACP_menu_build_safe")
  float_wnd_set_onclose(mwnd, "XACP_menu_on_close_safe")
  -- where the captain left it (else top left, out of the way)
  if type(float_wnd_set_geometry) == "function" then
    local sh = SCREEN_HIGHT or SCREEN_HEIGHT or 1080
    local l, t = M.l, M.t
    if not l or l < 0 or not t or t < 0 then l, t = 30, sh - 90 end
    pcall(float_wnd_set_geometry, mwnd, l, t, l + wd, t - ht)
  end
  M.open = true
  m_save()
end
function XACP_menu_close()
  if mwnd then m_save() float_wnd_destroy(mwnd) mwnd = nil end
  M.open = false
  m_save()
end
function XACP_menu_toggle() if mwnd then XACP_menu_close() else XACP_menu_open() end end
-- one key / joystick button: do the NEXT action of the flight (menu open or not)
function XACP_menu_do_next()
  local a = XACP_menu_next()[1]
  if a and a[2] then act(a[2], a[3], a[1]) end
end
function XACP_menu_state() return M, mwnd ~= nil end            -- (test bench)
-- back where it was at the last session
if M.open then XACP_safe(XACP_menu_open) end

---------------------------------------------------------------------------
-- COPILOT BAR: bottom left, movable, see-through glass.
--   * the pill: grip, the voice orb (ready / starting / push-to-talk pulse / an equalizer while
--     the copilot talks), the NEXT action (play icon), the one after it, the panel chevron, and a
--     progress line (one segment per checklist item, or the procedure's steps)
--   * just above: what he understood ("FLAPS 5", "say again"), the checklist / procedure running
--   * the panel opens and closes smoothly: header (phase, voice), the flight's profile (a round node
--     per procedure and its checklist, the aircraft gliding along; a click does what is next there),
--     tabs PROC / CMD / CHECK / INFO (the selection slides), a big card for the checklist item being read
--   * 4 sizes (INFO > SIZE), a tooltip on everything, fades when the mouse is away
-- The aircraft is read in the frame loop (5 times a second); the drawing only paints that model.
-- Every control is drawn by hand: an invisible imgui button takes the click, the look is drawn.
---------------------------------------------------------------------------
local BAR_FILE = SCRIPT_DIRECTORY .. "XAnimCopilot_Plus_bar.ini"
local B = { x = 14, y = 14, open = false, tab = 1, visible = true, alpha = 0.9, drag = nil, model = nil,
            next_model = 0, size = 2, ph = 0, tab_x = nil, tt = 0, ox = 0, oy = 0 }
local SIZES, SIZE_NAME = { 0.85, 1.0, 1.2, 1.4 }, { "S", "M", "L", "XL" }
do
  local f = io.open(BAR_FILE, "r")
  if f then
    for line in f:lines() do
      local k, v = line:match("^%s*([%w_]+)%s*=%s*(%S+)")
      if k == "visible" or k == "open" then B[k] = (v == "true")
      elseif k == "x" or k == "y" or k == "tab" or k == "size" then B[k] = tonumber(v) or B[k] end
    end
    f:close()
  end
end
B.size = math.max(1, math.min(#SIZES, math.floor(B.size)))
local function bar_save()
  local f = io.open(BAR_FILE, "w")
  if not f then return end
  f:write(string.format("visible=%s\nopen=%s\ntab=%d\nx=%d\ny=%d\nsize=%d\n", tostring(B.visible), tostring(B.open),
    B.tab, math.floor(B.x), math.floor(B.y), B.size))
  f:close()
end
local function D(v) return v * SIZES[B.size] end                -- a length at the bar's size

-- ---------- the model (frame loop) ----------
local function chip(text, state, kind, arg, tip) return { text, state, kind, arg, tip } end
local PROCS = { { "PREFLIGHT", "preflight" }, { "BEFORE START", "before_start" }, { "ENGINE START", "engine_start" },
                { "BEFORE TAXI", "before_taxi" }, { "BEFORE T/O", "before_takeoff" }, { "LINE UP", "lineup" },
                { "AFTER T/O", "after_takeoff" }, { "DESCENT", "descent" }, { "APPROACH", "approach" },
                { "LANDING", "landing" }, { "AFTER LDG", "after_landing" }, { "SHUTDOWN", "shutdown" },
                { "SECURE", "secure" } }
local PROC_NAME = {}
for _, p in ipairs(PROCS) do PROC_NAME[p[2]] = p[1] end
PROC_NAME.prep = "PREFLIGHT"
local function bar_rows()
  local rows, card = {}, nil
  local function sec(label, chips, cols) rows[#rows + 1] = { label, chips, cols } end
  local function on(r) return (g(r) or 0) > 0.5 end
  if B.tab == 1 then
    -- done (check), running (amber), the next one of the flight (blue)
    local nx = XACP_menu_next()
    local due_f
    for _, e in ipairs(nx) do if e[2] == "flow" then due_f = e[3] break end end
    for i = 1, #PROCS, 3 do
      local c = {}
      for k = i, math.min(i + 2, #PROCS) do
        local p = PROCS[k]
        local st = (flow and flow.name == p[2]) and "run" or (done(p[2]) and "done" or ((p[2] == due_f) and "due" or nil))
        c[#c + 1] = chip(p[1], st, "flow", p[2], T("Lancer la procedure ", "Run the procedure ") .. p[1])
      end
      sec(nil, c, 3)
    end
  elseif B.tab == 2 then
    local fi = flap_idx()
    sec(T("TRAIN", "GEAR"), { chip("UP", gear_up() and "on", "cmd", "GEAR UP"), chip("DOWN", gear_down() and "on", "cmd", "GEAR DOWN") })
    local fl = {}
    for k = 0, 8 do fl[#fl + 1] = chip(DET[k], (fi == k) and "on", "cmd", (k == 0) and "FLAPS UP" or ("FLAPS " .. DET[k])) end
    sec(T("VOLETS", "FLAPS"), fl)
    local ab = g("laminar/B738/autobrake/autobrake_pos") or -1
    sec("A/BRAKE", { chip("RTO", ab == 0 and "on", "cmd", "AUTOBRAKE R.T.O."), chip("OFF", ab == 1 and "on", "cmd", "AUTOBRAKE OFF"),
                     chip("1", ab == 2 and "on", "cmd", "AUTOBRAKE 1"), chip("2", ab == 3 and "on", "cmd", "AUTOBRAKE 2"),
                     chip("3", ab == 4 and "on", "cmd", "AUTOBRAKE 3"), chip("MAX", ab == 5 and "on", "cmd", "AUTOBRAKE MAX") })
    sec("A/P", { chip("CMD A", on("laminar/B738/autopilot/cmd_a_status") and "on", "cmd", "AUTOPILOT"),
                 chip("LNAV", on("laminar/B738/autopilot/lnav_status") and "on", "cmd", "L.NAV MODE"),
                 chip("VNAV", on("laminar/B738/autopilot/vnav_status1") and "on", "cmd", "V.NAV MODE"),
                 chip("LVL CHG", on("laminar/B738/autopilot/lvl_chg_status") and "on", "cmd", "LEVEL CHANGE MODE"),
                 chip("APP", on("laminar/B738/autopilot/app_status") and "on", "cmd", "APPROACH MODE") })
    local apu = (g("sim/cockpit2/electrical/APU_N1_percent") or 0) > 95
    local ldg = on("laminar/B738/switch/land_lights_left_pos")
    local belts = (g("laminar/B738/toggle_switch/seatbelt_sign_pos") or 0) >= 1.5
    sec(nil, { chip(apu and "APU OFF" or "APU START", apu and "on", "cmd", apu and "A.P.U. OFF" or "A.P.U. START"),
               chip(ldg and "LDG LT OFF" or "LDG LT ON", ldg and "on", "cmd", ldg and "LANDING LIGHTS OFF" or "LANDING LIGHTS ON"),
               chip(belts and "BELTS OFF" or "BELTS ON", belts and "on", "cmd", belts and "SEAT-BELTS OFF" or "SEAT-BELTS ON") })
    sec(nil, { chip(T("MISE EN ROUTE", "START ENG"), nil, "flow", "engine_start", T("Moteur 2 puis 1, puis before taxi", "Engine 2 then 1, then before taxi")),
               chip("TAKEOFF", nil, "cmd", "TAKEOFF", T("Poussee de decollage (frein relache)", "Takeoff thrust (brake released)")),
               chip("GO AROUND", "red", "cmd", "GO AROUND", T("Remise des gaz", "Go-around")) })
  elseif B.tab == 3 then
    local ck, item, i, n
    if XACP_cl_current then ck, item, i, n = XACP_cl_current() end
    if ck then
      card = { title = (CL_PHRASE[ck] or ck:upper()) .. " CHECKLIST", item = item and item:upper() or "...", i = i or 0, n = n or 0 }
      sec(nil, { chip("CHECK", "check", "cmd", "CHECK", T("Repondre a l'item (comme a la voix)", "Answer the item (as by voice)")),
                 chip(T("ARRET", "STOP"), "red", "stop_cl", nil, T("Arreter la checklist", "Stop the checklist")) })
    else
      local due = XACP_cl_due and XACP_cl_due()
      for k = 1, #CL_ORDER, 2 do
        local c = {}
        for m = k, math.min(k + 1, #CL_ORDER) do
          local key = CL_ORDER[m]
          local st = (key == due) and "due" or ((XACP_cl_done and XACP_cl_done(key)) and "done" or nil)
          c[#c + 1] = chip(CL_PHRASE[key], st, "cmd", CL_PHRASE[key] .. " CHECKLIST")
        end
        sec(nil, c)
      end
    end
  else
    sec("BRIEF", { chip(T("DEPART", "TAKEOFF"), nil, "cmd", "TAKEOFF BRIEFING", T("Briefing depart", "Takeoff briefing")),
                   chip(T("APPROCHE", "APPROACH"), nil, "cmd", "APPROACH BRIEFING", T("Briefing approche", "Approach briefing")),
                   chip(T("CARBU", "FUEL"), nil, "cmd", "FUEL CHECK", "Fuel check"), chip(T("ETAT", "STATUS"), nil, "cmd", "STATUS") })
    sec(T("EQUIP.", "CREW"), { chip(T("BLAGUE", "JOKE"), nil, "fn", function() if XACP_tell_joke then XACP_tell_joke(true) end end),
                  chip(T("RAPPORT", "REPORT"), nil, "fn", function() if XACP_flight_report then XACP_flight_report(false) end end,
                       T("Ecrire le rapport de vol (XAnimCopilot_Voice\\reports)", "Write the flight report (XAnimCopilot_Voice\\reports)")) })
    sec(T("CABINE", "CABIN"), { chip(T("PNC DECOL.", "SEATS T/O"), nil, "fn", function() if XACP_cabin then XACP_cabin("takeoff") end end),
                   chip(T("PNC ATTERR.", "SEATS LDG"), nil, "fn", function() if XACP_cabin then XACP_cabin("final") end end),
                   chip(T("PORTES", "DOORS"), nil, "fn", function() if XACP_cabin then XACP_cabin("arrival") end end) })
    local nokey = P.ptt_only and XACP_PTT_NOKEY
    sec(T("VOIX", "VOICE"), { chip(nokey and T("PTT: PAS DE TOUCHE", "PTT: NO KEY") or (P.ptt_only and T("PTT SEUL", "PTT ONLY") or T("MIC OUVERT", "OPEN MIC")),
                        nokey and "red" or (P.ptt_only and "on"), "fn",
                        function() XACP_set_pref("ptt_only", not P.ptt_only) end,
                        nokey and T("Aucune touche / aucun bouton sur 'XAC+ : push-to-talk' dans X-Plane : micro ouvert. Reglez-en un (clavier ou joystick).",
                                    "No key / button on 'XAC+ : push-to-talk' in X-Plane: microphone open. Bind one (keyboard or joystick).")
                        or T("PTT SEUL : il n'ecoute que touche tenue. MIC OUVERT : il ecoute tout le temps.",
                             "PTT ONLY: listens only while the key is held. OPEN MIC: listens all the time.")),
                   chip("CALIB MIC", nil, "fn", function() if XACP_mic_calibrate then XACP_mic_calibrate() end end,
                        T("Calibrer le micro (3 phrases, 20 s)", "Calibrate the microphone (3 phrases, 20 s)")),
                   chip(T("RELANCER", "RESTART"), nil, "fn", function() XACP_restart_voice() end),
                   chip(T("REGLAGES", "SETTINGS"), nil, "fn", function() XACP_toggle_window() end) })
    sec(T("AFFICH.", "DISPLAY"), {
                   chip(T("TAILLE ", "SIZE ") .. SIZE_NAME[B.size], nil, "fn",
                        function() B.size = B.size % #SIZES + 1 B.dirty = true bar_save() end, T("Taille de la barre", "Size of the bar")),
                   chip("STREAM", P.stream_mode and "on", "fn", function() XACP_set_pref("stream_mode", not P.stream_mode) end,
                        T("Sous-titres discrets en bas de l'ecran", "Discreet subtitles at the bottom of the screen")),
                   chip(P.ui_english and "FRANCAIS" or "ENGLISH", nil, "fn", function() XACP_set_pref("ui_english", not P.ui_english) end) })
    -- the update, if any (checked on GitHub by the voice engine)
    local U, uc = XACP_UPD or {}, nil
    if U.state == "available" then
      uc = chip(T("INSTALLER ", "INSTALL ") .. (U.ver or ""), "due", "fn", function() XACP_update_go() end,
                (U.notes and U.notes ~= "") and U.notes or T("Installer la nouvelle version (sans relancer X-Plane)", "Install the new version (no X-Plane restart)"))
    elseif U.state == "manual" then
      uc = chip(T("TELECHARGER ", "DOWNLOAD ") .. (U.ver or ""), "due", "fn", function() XACP_update_page() end,
                T("Nouvelle version complete : page de telechargement", "New full version: download page"))
    elseif U.state == "installing" then
      uc = chip(T("INSTALLATION...", "INSTALLING..."), "run", nil, nil)
    elseif U.state == "done" then
      uc = chip(T("A JOUR : ", "UPDATED: ") .. (U.ver or ""), "on", nil, nil)
    else
      uc = chip(T("A JOUR  ", "UP TO DATE  ") .. (XACP_VERSION_STR or ""), "idle", nil, nil)
    end
    sec(T("MAJ", "UPDATE"), { uc })
  end
  return rows, card
end

-- the flight's profile (in the panel, above the tabs): one round node per procedure, its checklist a
-- ring around it; TO / TD = the takeoff / the touchdown; { procedure, its checklist, room before it,
-- "tod" = the top of descent }. Round and spaced (sharp marks packed together read badly - the user)
local PF = { x = {}, nodes = { { "preflight", "preflight" }, { "before_start", "before start" }, { "engine_start" },
  { "before_taxi", "before taxi" }, { "before_takeoff", "before takeoff" }, { "lineup" }, { "TO", nil, 0.7 },
  { "after_takeoff", "after takeoff", 1.0 }, { "descent", "descent", 1.6, "tod" }, { "approach", "approach", 1.1 },
  { "landing", "landing", 0.9 }, { "TD", nil, 0.8 }, { "after_landing", nil, 0.7 }, { "shutdown", "shutdown" },
  { "secure", "secure" } },
  glyph = { { -1, 0, 0.9, 0 }, { 0.15, -0.85, 0.15, 0.85 }, { -0.8, -0.38, -0.8, 0.38 } } }   -- (the aircraft, seen from above)
do
  local t = 0
  for i, n in ipairs(PF.nodes) do t = t + ((i > 1) and (n[3] or 1) or 0) PF.x[i] = t end
  for i, n in ipairs(PF.nodes) do
    PF.x[i] = PF.x[i] / t
    if n[1] == "TO" then PF.ito = i elseif n[1] == "TD" then PF.itd = i end
    if n[4] == "tod" then PF.tod = PF.x[i] end
  end
  PF.to, PF.td = PF.x[PF.ito], PF.x[PF.itd]
  PF.toc = PF.x[PF.ito + 1] + 0.4 * (PF.tod - PF.x[PF.ito + 1])   -- (the top of climb)
end
function PF.alt(x)                                    -- the profile's height at x (0 = the ground, 1 = cruise), smooth
  if x <= PF.to or x >= PF.td then return 0 end
  if x < PF.toc then local t = (x - PF.to) / (PF.toc - PF.to) return t * t * (3 - 2 * t) end
  if x <= PF.tod then return 1 end
  local t = (x - PF.tod) / (PF.td - PF.tod)
  return 1 - t * t * (3 - 2 * t)
end
-- each node: its procedure's state and its checklist's (run / done / next / na / todo), and where the
-- aircraft is: at the node being done or next - never behind the flight (in the air: past the takeoff;
-- landed: past the touchdown)
function PF.model(m)
  local ph = XACP_phase and XACP_phase() or 1
  local now_z = (ph <= 4) and 1 or ((ph >= 10) and 3 or 2)
  local nx, nf, ncl = m.next or {}, nil, {}
  for _, e in ipairs(nx) do
    if e[2] == "flow" and not nf then nf = e[3] end
    if e[2] == "cmd" and type(e[3]) == "string" then ncl[e[3]] = true end
  end
  local due = XACP_cl_due and XACP_cl_due()
  local cur = XACP_cl_current and XACP_cl_current()
  local fs, cs, N = {}, {}, PF.nodes
  for i, n in ipairs(N) do
    local k, c = n[1], n[2]
    if PROC_NAME[k] then
      local z = (i < PF.ito) and 1 or ((i > PF.itd) and 3 or 2)
      fs[i] = ((flow and flow.name == k) and "run") or (done(k) and "done") or ((nf == k) and "next")
              or ((z ~= now_z) and "na") or "todo"
    end
    if c then
      cs[i] = ((cur == c) and "run") or ((XACP_cl_done and XACP_cl_done(c)) and "done")
              or ((due == c or ncl[CL_PHRASE[c] .. " CHECKLIST"]) and "next") or "todo"
    end
  end
  m.fs, m.cs = fs, cs
  local floor_i = (now_z == 2) and PF.ito or ((now_z == 3) and PF.itd or 1)
  local ac
  for i = 1, #N do if fs[i] == "run" or cs[i] == "run" then ac = i break end end
  if not ac then for i = 1, #N do if fs[i] == "next" or cs[i] == "next" then ac = i break end end end
  if not ac and ncl["TAKEOFF"] then ac = PF.ito end                  -- (lined up: at the runway)
  if not ac and ncl["GEAR DOWN"] then ac = PF.itd end                -- (on the approach: before the touchdown)
  if not ac or ac < floor_i then
    ac = nil
    for i = floor_i, #N do
      if fs[i] and (fs[i] ~= "done" or (cs[i] and cs[i] ~= "done")) then ac = i break end
    end
  end
  m.ac = ac or #N
  m.ac_on = fs[m.ac] == "run" or cs[m.ac] == "run" or (fs[m.ac] == "done" and cs[m.ac] ~= nil)   -- (on the node)
end

local function bar_model(now)
  local m = { next = XACP_menu_next() }
  if B.open then m.rows, m.card = bar_rows() PF.model(m) end
  if XACP_cl_current then
    local ck, item, i, n = XACP_cl_current()
    if ck then m.cl = { CL_PHRASE[ck] or ck, item, i or 0, n or 0 } end
  end
  if flow and flow.steps then
    m.flow = { flow.name:gsub("_", " "):upper(), flow.i or 1, #flow.steps }
    m.proc = PROC_NAME[flow.name]                         -- a Boeing procedure (not a single order)
    m.proc_key = flow.name
  end
  local st = VOSK and XACP_vosk_status and XACP_vosk_status() or "off"
  m.led = (st == "ready") and "ok" or ((st == "starting") and "wait" or "bad")
  m.voice = st
  m.phase = PHASE_NAME[XACP_phase and XACP_phase() or 1] or ""
  m.ptt = XACP_PTT_DOWN
  m.speaking = XACP_SPEAKING and true or false
  local t = XACP_TOAST
  if t and now - t.t < 5 then m.toast = t end
  if XACP_UPD and XACP_UPD.state == "available" then m.upd = XACP_UPD.ver end
  return m
end

-- ---------- look ----------
local bwnd = nil
local function abgr(c, a)
  a = math.max(0, math.min(1, a))
  return math.floor(a * 255) * 16777216 + math.floor(math.min(1, c[3]) * 255) * 65536
       + math.floor(math.min(1, c[2]) * 255) * 256 + math.floor(math.min(1, c[1]) * 255)
end
local PAL = { glass = { 0.045, 0.052, 0.068 }, edge = { 0.62, 0.70, 0.82 }, text = { 0.94, 0.96, 0.99 },
              dim = { 0.60, 0.66, 0.74 }, acc = { 0.22, 0.56, 0.98 }, green = { 0.20, 0.74, 0.44 },
              amber = { 0.98, 0.70, 0.22 }, red = { 0.92, 0.30, 0.27 }, chip = { 0.18, 0.20, 0.25 },
              cyan = { 0.38, 0.86, 0.96 }, white = { 1, 1, 1 }, black = { 0, 0, 0 } }
local GLASS_A = 0.40            -- the glass: transparent, the cockpit shows through (text stays readable)
-- a control's look: { fill colour, fill alpha, border colour (or nil), text colour }
local STYLE = { primary = { PAL.acc, 0.55, PAL.acc, PAL.text }, check = { PAL.green, 0.55, PAL.green, PAL.text },
                chip = { PAL.chip, 0.55, nil, PAL.text }, ghost = { PAL.chip, 0.28, PAL.edge, PAL.text },
                on = { PAL.green, 0.40, PAL.green, PAL.text }, done = { PAL.chip, 0.30, nil, PAL.dim },
                run = { PAL.amber, 0.36, PAL.amber, PAL.text }, due = { PAL.acc, 0.40, PAL.acc, PAL.text },
                red = { PAL.red, 0.45, PAL.red, PAL.text }, idle = { PAL.chip, 0.30, nil, PAL.dim } }

-- Every drawing goes through these, shifted by (B.ox, B.oy): where imgui really puts the bar's
-- (0, 0) this frame. The clicks are imgui's invisible buttons; if imgui shifts its content (the
-- window scrolled by the mouse wheel...), the look follows: seen in the sim, the bottom of a
-- button clicked the one below it.
-- Sharp edges: boxes on whole pixels, thin straight lines on pixel centres, text on whole pixels
-- (a shape or a glyph between two pixels is drawn half in each: blurred). Circles: as many segments
-- as their size needs (0 = imgui's own, smooth at any size).
local function px(v) return math.floor(v + 0.5) end
local function rrect(x1, y1, x2, y2, c, a, r)
  imgui.DrawList_AddRectFilled(px(x1 + B.ox), px(y1 + B.oy), px(x2 + B.ox), px(y2 + B.oy), abgr(c, a), r or 0)
end
local function orect(x1, y1, x2, y2, c, a, r)
  imgui.DrawList_AddRect(px(x1 + B.ox), px(y1 + B.oy), px(x2 + B.ox), px(y2 + B.oy), abgr(c, a), r or 0)
end
local function line(x1, y1, x2, y2, c, a, th)
  x1, y1, x2, y2 = x1 + B.ox, y1 + B.oy, x2 + B.ox, y2 + B.oy
  if (th or 1) <= 1.5 then
    if y1 == y2 then y1 = math.floor(y1) + 0.5 y2 = y1 end
    if x1 == x2 then x1 = math.floor(x1) + 0.5 x2 = x1 end
  end
  imgui.DrawList_AddLine(x1, y1, x2, y2, abgr(c, a), th or 1)
end
local function dot(x, y, r, c, a) imgui.DrawList_AddCircleFilled(x + B.ox, y + B.oy, r, abgr(c, a), 0) end
local function ring(x, y, r, c, a, th) imgui.DrawList_AddCircle(x + B.ox, y + B.oy, r, abgr(c, a), 0, th) end
local function tri(x1, y1, x2, y2, x3, y3, col)
  imgui.DrawList_AddTriangleFilled(x1 + B.ox, y1 + B.oy, x2 + B.ox, y2 + B.oy, x3 + B.ox, y3 + B.oy, col)
end
local function text(x, y, s, c, a)                -- a soft shadow: readable on the transparent glass
  local tx, ty = px(x + B.ox), px(y + B.oy)
  imgui.DrawList_AddText(tx + 1, ty + 1, abgr(PAL.black, 0.55 * a), s)
  imgui.DrawList_AddText(tx, ty, abgr(c, a), s)
end
local function FS() return XACP_FONT.px or D(13) end            -- the text size now (px)
local function mid(cy, size) return cy - (size or FS()) * 0.5 end -- a text's top for its middle at cy
local function textw(s)
  local ok, w = pcall(imgui.CalcTextSize, s)
  if ok and type(w) == "number" and w > 0 then return w end
  return #s * FS() * 0.54                                       -- (imgui's font: 7 px a letter at 13 px)
end
-- a click zone (an invisible imgui button) kept inside the window's inner area: one pixel beyond
-- it and imgui thinks the content overflows (seen: scroll bars over the bar, hiding its labels)
local function zone(id, x, y, w, h)
  w = math.max(1, math.min(w, (B.lim_w or 1e9) - x))
  h = math.max(1, math.min(h, (B.lim_h or 1e9) - y))
  imgui.SetCursorPos(x, y)
  return imgui.InvisibleButton(id, w, h)
end
local function icon(kind, cx, cy, s, c, a)
  local col = abgr(c, a)
  if kind == "play" then
    tri(cx - s * 0.36, cy - s * 0.5, cx - s * 0.36, cy + s * 0.5, cx + s * 0.5, cy, col)
  elseif kind == "check" then
    line(cx - s * 0.5, cy, cx - s * 0.12, cy + s * 0.4, c, a, D(2))
    line(cx - s * 0.12, cy + s * 0.4, cx + s * 0.55, cy - s * 0.45, c, a, D(2))
  elseif kind == "up" then
    tri(cx - s * 0.5, cy + s * 0.28, cx + s * 0.5, cy + s * 0.28, cx, cy - s * 0.32, col)
  elseif kind == "down" then
    tri(cx - s * 0.5, cy - s * 0.28, cx, cy + s * 0.32, cx + s * 0.5, cy - s * 0.28, col)
  elseif kind == "stop" then
    rrect(cx - s * 0.32, cy - s * 0.32, cx + s * 0.32, cy + s * 0.32, c, a, D(1.5))
  end
end

local function do_action(x)        -- (not named "act": that is the menu's action queue)
  if not x then return end
  if x[1] == "toggle" then B.open = not B.open B.dirty = true bar_save()
  elseif x[1] == "tab" then B.tab = x[2] B.dirty = true bar_save()
  else act(x[1], x[2], x[3]) B.dirty = true end
end

-- one control: an invisible imgui button takes the click (label##id), its look is drawn here.
-- show = false: only the frame (the caller draws an icon in it)
local function button(id, label, x, y, w, h, st, a, tip, ic, show)
  local clicked = zone(label .. "##" .. id, x, y, w, h)
  local hot, down = imgui.IsItemHovered() == true, imgui.IsItemActive() == true
  if tip and hot then imgui.SetTooltip(tip) end
  local S = STYLE[st] or STYLE.chip
  local r, dy = D(6), down and 1 or 0
  rrect(x, y + dy, x + w, y + h + dy, S[1], math.min(1, S[2] + (hot and 0.18 or 0)) * a, r)
  line(x + r, y + dy + 1, x + w - r, y + dy + 1, PAL.white, (hot and 0.16 or 0.08) * a)   -- glass sheen
  if S[3] then orect(x, y + dy, x + w, y + h + dy, S[3], (hot and 0.85 or 0.5) * a, r) end
  if st == "run" then                                      -- a procedure running: a breathing border
    orect(x - 1, y - 1 + dy, x + w + 1, y + h + 1 + dy, PAL.amber, (0.3 + 0.3 * math.sin(B.tt * 5)) * a, r + 1)
  end
  if show == false then return clicked, hot end
  local cy = y + h / 2 + dy
  local iw = ic and (h * 0.5 + D(5)) or 0
  local wide = w >= D(64)
  local mark = wide and (st == "done" or st == "on") and D(14) or 0  -- a check / a light on the left
  local tw = textw(label)
  -- a label wider than its control: shortened with a dot, never over the edge (the font itself
  -- is never shrunk: a smaller scale smeared it)
  local room = w - mark - iw - D(8)
  if tw > room and room > 0 then
    local s = label
    while #s > 2 and textw(s .. ".") > room do s = s:sub(1, -2) end
    label = s:gsub("%s+$", "") .. "."
    tw = textw(label)
  end
  local x0 = x + mark + math.max(D(4), (w - mark - tw - iw) / 2)
  if ic then icon(ic, x0 + h * 0.22, cy, h * 0.42, S[4], a) x0 = x0 + iw end
  if mark > 0 and st == "done" then icon("check", x + D(11), cy, h * 0.34, PAL.green, 0.9 * a) end
  if mark > 0 and st == "on" then dot(x + D(10), cy, D(3), PAL.green, a) dot(x + D(10), cy, D(6), PAL.green, 0.2 * a) end
  text(x0, mid(cy), label, S[4], math.max(0.55, a))
  return clicked, hot
end

-- dragging by the grip: the window follows the mouse (screen coordinates), kept on screen
function XACP_bar_drag(active)
  local mx, my = MOUSE_X or 0, MOUSE_Y or 0
  if active then
    if not B.drag then B.drag = { mx - B.x, my - B.y } end
    local sw, sh = SCREEN_WIDTH or 1920, SCREEN_HIGHT or SCREEN_HEIGHT or 1080
    B.x = math.max(0, math.min(sw - 120, mx - B.drag[1]))
    B.y = math.max(0, math.min(sh - 60, my - B.drag[2]))
    B.geo = nil                                                -- placed again this frame
  elseif B.drag then
    B.drag = nil
    bar_save()
  end
end

-- the flight's profile: the path (flown: a green line; still to fly: small round dots), a round node per
-- procedure (a disc) with its checklist (a ring), the aircraft gliding along; done green, running amber
-- (breathing), next blue. A click on a node does what is next there: answer the checklist being read,
-- run the procedure, read its checklist (or run the procedure again)
PF.col = { done = PAL.green, run = PAL.amber, next = PAL.acc }
PF.tcol = { done = PAL.green, run = PAL.amber, next = PAL.cyan }      -- (text: the blue reads better lighter)
local function draw_profile(m, x1, y0, x2, a)
  local N, NX = PF.nodes, PF.x
  local gy, top = y0 + D(42), y0 + D(13)                            -- the ground, the cruise
  local function at(x) return x1 + (x2 - x1) * x, gy - (gy - top) * PF.alt(x) end
  -- the aircraft glides to its place (on its node, else 55 % of the way to it)
  local i = m.ac or 1
  local target = (m.ac_on or i == 1) and NX[i] or (NX[i - 1] + (NX[i] - NX[i - 1]) * 0.55)
  local dt = math.max(0, math.min(0.1, B.tt - (B.pf_t or B.tt)))
  B.pf_t = B.tt
  B.pf = B.pf and (B.pf + (target - B.pf) * math.min(1, dt * 3)) or target
  local af = B.pf
  -- the ground, the two runways
  line(x1 - D(12), gy, x2 + D(12), gy, PAL.white, 0.08 * a)
  for _, k in ipairs({ PF.to, PF.td }) do
    local rx = x1 + (x2 - x1) * k
    rrect(rx - D(15), gy - D(1.5), rx + D(15), gy + D(1.5), PAL.white, 0.30 * a, D(1.5))
  end
  -- the path: flown (a smooth green line), still to fly (round dots)
  if af > 0 then
    local n = math.max(12, math.floor((x2 - x1) / D(3)))
    local px0, py0 = at(0)
    for k = 1, n do
      local qx, qy = at(math.min(k / n, af))
      line(px0, py0, qx, qy, PAL.green, 0.9 * a, D(2.2))
      if k / n >= af then break end
      px0, py0 = qx, qy
    end
  end
  local nd = math.floor((x2 - x1) / D(7))
  for k = 0, nd do
    if k / nd > af + 0.01 then
      local qx, qy = at(k / nd)
      dot(qx, qy, D(1.1), PAL.white, 0.34 * a)
    end
  end
  -- the nodes
  local hov
  for j, n in ipairs(N) do
    local f, c = m.fs[j], m.cs[j]
    if f then
      local cx, cy = at(NX[j])
      local l = (j == 1) and D(12) or (NX[j] - NX[j - 1]) * (x2 - x1) / 2
      local rg = (j == #N) and D(12) or (NX[j + 1] - NX[j]) * (x2 - x1) / 2
      local clicked = zone("##wp" .. j, cx - l, y0, l + rg, D(50))
      local hot = imgui.IsItemHovered() == true
      local k, ck = n[1], n[2]
      if hot then
        hov = j
        imgui.SetTooltip((c == "run") and T("Clic : CHECK (repondre a l'item)", "Click: CHECK (answer the item)")
          or (f == "run") and T("Procedure en cours", "Procedure running")
          or (f ~= "done") and (T("Clic : lancer la procedure ", "Click: run the procedure ") .. PROC_NAME[k])
          or (ck and c ~= "done") and (T("Clic : lire la checklist ", "Click: read the checklist ") .. CL_PHRASE[ck])
          or (T("Clic : refaire la procedure ", "Click: run the procedure again ") .. PROC_NAME[k]))
      end
      local r = D(4.6) * (hot and 1.2 or 1)
      if f == "run" or c == "run" then dot(cx, cy, r + D(5) + D(1.5) * math.sin(B.tt * 3), PAL.amber, 0.16 * a)
      elseif f == "next" or c == "next" then dot(cx, cy, r + D(5), PAL.acc, 0.16 * a) end
      if c then ring(cx, cy, r + D(3.2), PF.col[c] or PAL.white, ((c == "todo") and 0.28 or 0.9) * a, D(1.4)) end
      if PF.col[f] then dot(cx, cy, r, PF.col[f], a)
      else
        dot(cx, cy, r, PAL.glass, 0.9 * a)
        ring(cx, cy, r, (f == "na") and PAL.dim or PAL.white, ((f == "na") and 0.35 or 0.75) * a, D(1.3))
      end
      if clicked then
        if c == "run" then do_action({ "cmd", "CHECK", "CHECK" })
        elseif f == "run" then                                       -- (being done)
        elseif f ~= "done" or not ck or c == "done" then do_action({ "flow", k, PROC_NAME[k] })
        else do_action({ "cmd", CL_PHRASE[ck] .. " CHECKLIST", CL_PHRASE[ck] .. " CHECKLIST" }) end
      end
    end
  end
  -- the aircraft along the path (white, as on the ND), a dark outline, round ends
  local ax, ay = at(af)
  local bx, by = at(math.min(1, af + 0.008))
  local qx, qy = at(math.max(0, af - 0.008))
  local ux, uy = bx - qx, by - qy
  local len = math.sqrt(ux * ux + uy * uy)
  if len < 1e-3 then ux, uy, len = 1, 0, 1 end
  ux, uy = ux / len, uy / len
  local s = D(7.5)
  for pass = 1, 2 do
    local c, al, th = (pass == 1) and PAL.black or PAL.white, (pass == 1) and 0.5 * a or a, (pass == 1) and D(4) or D(2.2)
    for _, b in ipairs(PF.glyph) do                                  -- fuselage, wings, tail
      local p1x, p1y = ax + (ux * b[1] - uy * b[2]) * s, ay + (uy * b[1] + ux * b[2]) * s
      local p2x, p2y = ax + (ux * b[3] - uy * b[4]) * s, ay + (uy * b[3] + ux * b[4]) * s
      line(p1x, p1y, p2x, p2y, c, al, th)
      dot(p1x, p1y, th / 2, c, al)
      dot(p2x, p2y, th / 2, c, al)
    end
  end
  -- the node under the mouse (else the aircraft's) named below the ground
  local li = hov or i
  local txt, col
  if not m.fs[li] then
    local e = m.next and m.next[1]
    txt, col = ((e and e[1]) or "") .. "   " .. T("SUIVANT", "NEXT"), PAL.cyan
  else
    local f, c = m.fs[li], m.cs[li]
    local W = { done = T("FAIT", "DONE"), run = T("EN COURS", "RUNNING"), next = T("SUIVANT", "NEXT"), na = T("PAS MAINTENANT", "NOT NOW") }
    txt = (PROC_NAME[N[li][1]] or N[li][1]) .. (W[f] and ("   " .. W[f]) or "")
    if c and W[c] then txt = txt .. "      C/L " .. W[c] end
    col = PF.tcol[(c == "run" or c == "next") and c or f] or PAL.text
  end
  local w = textw(txt)
  local tx = x1 + (x2 - x1) * NX[li] - w / 2
  text(math.max(x1 - D(12), math.min(x2 + D(12) - w, tx)), gy + D(7), txt, col, (hov and 1 or 0.85) * a)
end

-- ---------- layout (frame loop: what the bar shows, and its size) ----------
local function layout(m)
  local L = { sc = SIZES[B.size] }
  local nx = m.next or {}
  local main, second = nx[1], nx[2]
  L.PH, L.CH, L.G, L.LW, L.PW = D(36), D(25), D(5), D(66), D(440)
  L.cl = m.cl
  if L.cl then
    L.label1, L.style1, L.icon1 = "CHECK  -  " .. (L.cl[2] and L.cl[2]:upper() or "..."), "check", "check"
    L.act1 = { "cmd", "CHECK" }
  elseif m.proc then
    -- a procedure running: itself on the pill (amber, its steps on the progress line), and the
    -- action after it (never the same procedure again)
    L.label1, L.style1, L.icon1, L.act1 = m.proc, "run", nil, nil
    main, second = nil, nil
    for _, e in ipairs(nx) do
      if e[2] and e[3] ~= m.proc_key then second = e break end
    end
  else
    L.label1 = (main and main[1]) or "-"
    L.act1 = (main and main[2]) and { main[2], main[3], main[1] } or nil
    L.style1, L.icon1 = L.act1 and "primary" or "idle", L.act1 and "play" or nil
  end
  L.second = (not L.cl) and second or nil
  local cw = 7                                                      -- (a capital's width: the font is never scaled)
  L.w1 = math.max(D(150), #L.label1 * cw + D(54))
  L.w2 = L.second and math.max(D(64), #L.second[1] * cw + D(22)) or 0
  L.W = D(42) + L.w1 + ((L.w2 > 0) and (L.w2 + D(5)) or 0) + D(5) + D(28) + D(6)
  local info
  if m.toast then
    local k = m.toast.kind
    info = { m.toast.text, (k == "ok" and PAL.green) or (k == "again" and PAL.amber) or PAL.acc }
  elseif L.cl then info = { L.cl[1] .. " CHECKLIST   " .. L.cl[3] .. " / " .. L.cl[4], PAL.green }
  elseif m.flow then info = { m.flow[1] .. "   " .. m.flow[2] .. " / " .. m.flow[3], PAL.amber }
  elseif m.upd then info = { XACP_T("Mise a jour ", "Update ") .. m.upd .. XACP_T(" dispo : INFO > MAJ", " available: INFO > UPDATE"), PAL.acc } end
  L.info = info
  L.info_h = (info and not B.open) and D(26) or 0
  L.ph_target = 0
  if B.open and m.rows then                                     -- (header, the flight's profile, tabs, then the rows)
    L.ph_target = D(132) + (m.card and D(96) or 0) + #m.rows * (L.CH + L.G) + ((info and not m.card) and D(20) or 0) + D(6)
  end
  L.w = math.max(L.W, B.open and L.PW or 0, info and (#info[1] * cw + D(36)) or 0) + D(2)
  return L
end

-- ---------- drawing ----------
local function bar_draw(m, L)
  -- the bar never scrolls (the mouse wheel over it used to shift imgui's content a few pixels) ...
  pcall(imgui.SetScrollX, 0)
  pcall(imgui.SetScrollY, 0)
  -- ... its click zones stay inside the window's inner area (its size minus imgui's padding: where
  -- the cursor starts) ...
  local okp, padx, pady = pcall(imgui.GetCursorPos)
  if not okp or type(padx) ~= "number" or type(pady) ~= "number" then padx, pady = 8, 8 end
  B.lim_w, B.lim_h = math.floor(L.w) - padx, math.floor(L.h) - pady
  -- ... and the drawing follows imgui's own (0, 0) exactly: the click zones and the look never part
  imgui.SetCursorPos(0, 0)
  local okc, cx0, cy0 = pcall(imgui.GetCursorScreenPos)
  local okw, wx0, wy0 = pcall(imgui.GetWindowPos)
  if okc and okw and type(cx0) == "number" and type(cy0) == "number" and type(wx0) == "number" and type(wy0) == "number" then
    B.ox, B.oy = cx0 - wx0, cy0 - wy0
  else
    B.ox, B.oy = 0, 0
  end
  local okt, tt = pcall(imgui.GetTime)
  B.tt = (okt and type(tt) == "number") and tt or os.clock()
  -- fade: awake when the mouse is near, a checklist / a message / a procedure is on
  local mx, my = MOUSE_X or -1, MOUSE_Y or -1
  local near = mx >= B.x - 40 and mx <= B.x + L.w + 40 and my >= B.y - 40 and my <= B.y + (L.h or 60) + 40
  local target = (near or B.drag or L.cl or m.toast or B.open) and 1.0 or (m.flow and 0.75 or 0.45)
  B.alpha = B.alpha + (target - B.alpha) * 0.12
  local a = B.alpha
  local top = 0
  -- what he understood / the checklist / the procedure, just above the pill
  if L.info_h > 0 then
    local s = L.info[1]
    local w = textw(s) + D(30)
    rrect(0, 0, w, D(21), PAL.glass, GLASS_A * 0.9 * a, D(10.5))
    dot(D(11), D(10.5), D(3.5), L.info[2], a)
    dot(D(11), D(10.5), D(7), L.info[2], 0.18 * a)
    text(D(21), mid(D(10.5)), s, PAL.text, math.max(0.6, a))
    top = L.info_h
  end
  -- the panel (opens / closes smoothly: its height is animated in the frame loop)
  if B.ph > D(6) and m.rows then
    local ph, PW, p0 = B.ph, L.PW, top
    local bottom = p0 + ph
    rrect(0, p0, PW, bottom, PAL.glass, (GLASS_A + 0.16) * a, D(13))
    orect(0, p0, PW, bottom, PAL.edge, 0.16 * a, D(13))
    line(D(13), p0 + 1, PW - D(13), p0 + 1, PAL.white, 0.07 * a)
    -- header: COPILOT, the flight phase, the voice
    local hy = p0 + D(10)
    if hy + D(18) <= bottom then
      local title = T("COPILOTE", "COPILOT")
      text(D(14), hy, title, PAL.text, a)
      local tx = D(14) + textw(title) + D(10)
      local phs = m.phase or ""
      if phs ~= "" then
        rrect(tx, hy - D(2), tx + textw(phs) + D(16), hy + D(16), PAL.acc, 0.28 * a, D(9))
        text(tx + D(8), hy, phs, PAL.text, a)
      end
      local vs = T("voix ", "voice ") .. (m.voice or "?")
      local vc = (m.led == "ok") and PAL.green or ((m.led == "wait") and PAL.amber or PAL.red)
      local vx = PW - D(14) - textw(vs)
      dot(vx - D(9), hy + D(7), D(3.5), vc, a)
      text(vx, hy, vs, PAL.dim, a)
    end
    -- the flight's profile
    if p0 + D(98) <= bottom and m.fs then draw_profile(m, D(26), p0 + D(34), PW - D(26), a) end
    -- tabs: a segmented control, the selection slides
    local ty = p0 + D(100)
    if ty + D(26) <= bottom then
      local tabs = { "PROC", "CMD", "CHECK", "INFO" }
      local tx0 = D(10)
      local tw4 = (PW - D(20)) / 4
      rrect(tx0, ty, PW - D(10), ty + D(26), PAL.chip, 0.38 * a, D(8))
      local want = tx0 + (B.tab - 1) * tw4
      B.tab_x = B.tab_x and (B.tab_x + (want - B.tab_x) * 0.3) or want
      rrect(B.tab_x + D(2), ty + D(2), B.tab_x + tw4 - D(2), ty + D(24), PAL.acc, 0.58 * a, D(7))
      for i, tn in ipairs(tabs) do
        local x1 = tx0 + (i - 1) * tw4
        if zone(tn .. "##tab" .. i, x1, ty, tw4, D(26)) then do_action({ "tab", i }) end
        local hot = imgui.IsItemHovered() == true
        text(x1 + (tw4 - textw(tn)) / 2, mid(ty + D(13)), tn, (B.tab == i or hot) and PAL.text or PAL.dim, a)
      end
    end
    -- the checklist item being read: a big card
    local yy = p0 + D(134)
    if m.card and yy + D(88) <= bottom then
      local c = m.card
      rrect(D(10), yy, PW - D(10), yy + D(88), PAL.chip, 0.38 * a, D(10))
      orect(D(10), yy, PW - D(10), yy + D(88), PAL.green, 0.35 * a, D(10))
      text(D(20), yy + D(9), c.title, PAL.dim, a)
      local cnt = c.i .. " / " .. c.n
      text(PW - D(20) - textw(cnt), yy + D(9), cnt, PAL.dim, a)
      XACP_font_size(26)                                    -- (the item: twice the size, still sharp)
      text(D(20), yy + D(30), c.item, PAL.text, a)
      XACP_font_size(D(13))
      if c.n > 0 then                                       -- one segment per item
        local x1, x2, gap = D(20), PW - D(20), D(3)
        local sw = (x2 - x1 - (c.n - 1) * gap) / c.n
        for k = 1, c.n do
          local sx = x1 + (k - 1) * (sw + gap)
          local al = (k < c.i) and 0.85 or ((k == c.i) and (0.45 + 0.4 * math.abs(math.sin(B.tt * 3))) or 0.16)
          rrect(sx, yy + D(72), sx + sw, yy + D(76), (k <= c.i) and PAL.green or PAL.white, al * a, D(2))
        end
      end
      yy = yy + D(96)
    elseif m.card then
      yy = yy + D(96)
    end
    -- the rows of controls
    for ri, r in ipairs(m.rows) do
      if yy + L.CH > bottom - D(4) then break end           -- (still opening)
      local cx1 = D(10)
      if r[1] then
        text(D(14), mid(yy + L.CH / 2), r[1], PAL.dim, a)
        if #r[2] > 0 then cx1 = D(10) + L.LW end
      end
      local n = #r[2]
      if n > 0 then
        local cols = r[3] or n                              -- (a grid keeps its columns on its last row)
        local cwid = (PW - D(10) - cx1 - (cols - 1) * L.G) / cols
        for i, c in ipairs(r[2]) do
          if button("r" .. ri .. "c" .. i, c[1], cx1 + (i - 1) * (cwid + L.G), yy, cwid, L.CH, c[2] or "chip", a, c[5]) and c[3] then
            do_action({ c[3], c[4], c[1] })
          end
        end
      end
      yy = yy + L.CH + L.G
    end
    if L.info and not m.card and B.ph >= L.ph_target - 2 then
      dot(D(17), bottom - D(13), D(3), L.info[2], a)
      text(D(26), mid(bottom - D(13)), L.info[1], PAL.dim, a)
    end
    top = bottom + D(6)
  end
  -- the pill: glass, grip, voice orb, NEXT (or CHECK), the next one, the chevron
  local PH, W = L.PH, L.W
  local py = top
  rrect(0, py, W, py + PH, PAL.glass, GLASS_A * a, D(12))
  orect(0, py, W, py + PH, PAL.edge, 0.16 * a, D(12))
  line(D(12), py + 1, W - D(12), py + 1, PAL.white, 0.07 * a)
  for k = 0, 2 do
    for j = 0, 1 do dot(D(7) + j * D(4.5), py + PH / 2 - D(4.5) + k * D(4.5), D(1.2), PAL.dim, 0.85 * a) end
  end
  zone("##grip", 0, py, D(16), PH)
  if imgui.IsItemHovered() == true then imgui.SetTooltip(T("Glisser pour deplacer la barre", "Drag to move the bar")) end
  XACP_bar_drag(imgui.IsItemActive())
  -- the voice orb: ready (green) / starting (amber, blinking) / off (red); push-to-talk held: it
  -- pulses; the copilot talking: an equalizer
  local ox, oy = D(29), py + PH / 2
  local lc = m.ptt and PAL.green or ((m.led == "ok") and PAL.green) or ((m.led == "wait") and PAL.amber) or PAL.red
  if m.speaking and not m.ptt then
    for k = 0, 2 do
      local hg = D(4) + D(9) * math.abs(math.sin(B.tt * (5.2 + k * 1.7) + k * 1.3))
      local bx = ox - D(5.5) + k * D(4.4)
      rrect(bx, oy - hg / 2, bx + D(2.6), oy + hg / 2, PAL.cyan, 0.95 * a, D(1.3))
    end
  else
    local blink = (m.led == "wait") and (0.4 + 0.5 * math.abs(math.sin(B.tt * 3))) or 1
    dot(ox, oy, D(8.5), lc, 0.16 * a)
    dot(ox, oy, m.ptt and D(5.2) or D(4.2), lc, blink * a)
    if m.ptt then
      local p = (B.tt * 1.6) % 1
      ring(ox, oy, D(5) + D(8) * p, lc, (1 - p) * 0.85 * a, D(1.6))
    end
  end
  zone("##orb", D(17), py, D(24), PH)
  if imgui.IsItemHovered() == true then
    imgui.SetTooltip(T("Voix : ", "Voice: ") .. (m.voice or "?") .. "   -   " .. (m.phase or "") .. "\n" ..
      ((m.ptt and T("Push-to-talk : touche tenue, parlez", "Push-to-talk: key held, speak")) or
       (m.speaking and T("Le copilote parle", "The copilot is speaking")) or
       T("Maintenez votre touche push-to-talk pour parler", "Hold your push-to-talk key to speak")))
  end
  -- NEXT
  local bx, by, bh = D(42), py + D(4), PH - D(11)          -- (room under it for the progress line)
  if button("next1", L.label1, bx, by, L.w1, bh, L.style1, a,
            L.act1 and T("Prochaine action du vol (ordre Boeing)", "Next action of the flight (Boeing order)") or nil, L.icon1) then
    do_action(L.act1)
  end
  bx = bx + L.w1 + D(5)
  if L.second then
    local s = L.second
    if button("next2", s[1], bx, by, L.w2, bh, s[2] and "ghost" or "idle", a * 0.95, T("Ensuite", "Then")) and s[2] then
      do_action({ s[2], s[3], s[1] })
    end
    bx = bx + L.w2 + D(5)
  end
  if button("toggle", B.open and "v" or "^", bx, by, D(28), bh, "chip", a,
            B.open and T("Fermer le panneau", "Close the panel") or T("Ouvrir le panneau copilote", "Open the copilot panel"), nil, false) then
    do_action({ "toggle" })
  end
  icon(B.open and "down" or "up", bx + D(14), by + bh / 2, D(10), PAL.text, a)
  -- progress: one segment per checklist item, or the procedure's steps
  if L.cl and L.cl[4] > 0 and L.cl[4] <= 30 then
    local n, x1, x2, gap = L.cl[4], D(42), W - D(12), D(2)
    local sw = (x2 - x1 - (n - 1) * gap) / n
    for k = 1, n do
      local sx = x1 + (k - 1) * (sw + gap)
      local al = (k < L.cl[3]) and 0.85 or ((k == L.cl[3]) and (0.45 + 0.4 * math.abs(math.sin(B.tt * 3))) or 0.14)
      rrect(sx, py + PH - D(5), sx + sw, py + PH - D(3), (k <= L.cl[3]) and PAL.green or PAL.white, al * a, D(1))
    end
  elseif m.flow and m.flow[3] > 0 then
    local x1, x2 = D(42), W - D(12)
    rrect(x1, py + PH - D(5), x2, py + PH - D(3), PAL.white, 0.12 * a, D(1))
    rrect(x1, py + PH - D(5), x1 + (x2 - x1) * math.min(1, m.flow[2] / m.flow[3]), py + PH - D(3), PAL.amber, 0.9 * a, D(1))
  end
end
function XACP_bar_build(wn, x, y)
  local m, L = B.model, B.L
  if not m or not L then imgui.SetNextWindowBgAlpha(0.0) return end
  local pushed = XACP_font_push(D(13))                          -- sharp text (Roboto) at the bar's size
  local ok, err = pcall(bar_draw, m, L)
  XACP_font_pop(pushed)                                         -- (always: the font stack stays balanced)
  imgui.SetNextWindowBgAlpha(0.0)                               -- no window background: only our glass
  if not ok then error(err, 0) end
end
function XACP_bar_build_safe(wn, x, y) XACP_safe(XACP_bar_build, wn, x, y) end

-- ---------- the window: created when shown, placed / sized from the frame loop (bottom left fixed) ----------
local function bar_place()
  if not bwnd or not B.L then return end
  local w, h = math.floor(B.L.w), math.floor(B.L.h)
  local geo = string.format("%d %d %d %d", math.floor(B.x), math.floor(B.y), w, h)
  if B.geo == geo then return end
  B.geo = geo
  if type(float_wnd_set_geometry) == "function" then
    pcall(float_wnd_set_geometry, bwnd, math.floor(B.x), math.floor(B.y) + h, math.floor(B.x) + w, math.floor(B.y))
  end
end
local function bar_window(show)
  if show and not bwnd and type(float_wnd_create) == "function" then
    bwnd = float_wnd_create(300, 40, 2, true)          -- 2: no decoration, but clicks stop on it
    XACP_wnd_clear()                                   -- no background, border or scroll bar: only our glass
    float_wnd_set_imgui_builder(bwnd, "XACP_bar_build_safe")
    B.geo = nil
  elseif not show and bwnd then
    float_wnd_destroy(bwnd)
    bwnd = nil
  end
end

-- frame loop: the model (5 times a second), the panel's opening, the window and its size every frame
function XACP_bar_tick(now)
  bar_window(B.visible)
  -- our windows never keep the keyboard (the push-to-talk key must reach X-Plane)
  if XACP_kb_release then
    local w = { bwnd, mwnd, XACP_settings_wnd and XACP_settings_wnd() }
    local list = {}
    for i = 1, 3 do if w[i] then list[#list + 1] = w[i] end end
    if #list > 0 then XACP_kb_release(list) end
  end
  if not B.visible then return end
  if now >= B.next_model or B.dirty then
    B.next_model, B.dirty = now + 0.2, false
    B.model = bar_model(now)
    B.L = layout(B.model)
  end
  local L = B.L
  -- the panel opens / closes smoothly (an eased height)
  local dt = math.max(0, math.min(0.1, now - (B.last_t or now)))
  B.last_t = now
  local want = L.ph_target or 0
  B.ph = want + (B.ph - want) * math.exp(-dt * 14)
  if math.abs(B.ph - want) < 0.5 then B.ph = want end
  L.h = L.info_h + ((B.ph > D(6)) and (B.ph + D(6)) or 0) + L.PH + D(2)
  bar_place()
end
function XACP_bar_draw() end                                    -- (old OpenGL drawing: not used in X-Plane 12)
function XACP_bar_mouse() end
function XACP_bar_wheel() end

function XACP_bar_toggle() B.visible = not B.visible bar_save() end
function XACP_bar_set(v) B.visible = v and true or false bar_save() end
function XACP_bar_state() return B end                        -- (test bench)
function XACP_bar_settle()                                     -- (test bench: the opening animation done)
  B.tab_x, B.pf = nil, nil                                    -- (the tab selection and the aircraft: in place)
  if B.L then
    B.ph = B.L.ph_target or 0
    B.L.h = B.L.info_h + ((B.ph > D(6)) and (B.ph + D(6)) or 0) + B.L.PH + D(2)
  end
end
end)()

do
-- menu and commands run protected (XACP_safe): an error never stops FlyWithLua's scripts
local function protect(s) if s == nil or s == "" then return s end return "XACP_safe([==[" .. s .. "]==])" end
local fwl_create_command, fwl_add_macro = create_command, add_macro
local function create_command(n, d, a, b, c) return fwl_create_command(n, d, protect(a), protect(b), protect(c)) end
local function add_macro(n, a, b, s) return fwl_add_macro(n, protect(a), protect(b), s) end
local T = XACP_T                       -- (names in the interface language, set when the script loads)
add_macro(T("XAnimCopilot+ : reglages", "XAnimCopilot+ : settings"), "XACP_open()", "XACP_close()", "deactivate")
add_macro(T("XAnimCopilot+ : menu copilote", "XAnimCopilot+ : copilot menu"), "XACP_menu_open()", "XACP_menu_close()",
          (XACP_menu_state and select(2, XACP_menu_state())) and "activate" or "deactivate")
create_command("XAnimCopilotPlus/copilot_menu",       T("XAC+ : menu copilote (afficher / cacher)", "XAC+ : copilot menu (show / hide)"), "XACP_menu_toggle()", "", "")
create_command("XAnimCopilotPlus/copilot_bar",        T("XAC+ : barre copilote en bas a gauche (afficher / cacher)", "XAC+ : copilot bar, bottom left (show / hide)"), "XACP_bar_toggle()", "", "")
add_macro(T("XAnimCopilot+ : barre copilote", "XAnimCopilot+ : copilot bar"), "XACP_bar_set(true)", "XACP_bar_set(false)",
          (XACP_bar_state and XACP_bar_state().visible) and "activate" or "deactivate")
create_command("XAnimCopilotPlus/copilot_menu_next",  T("XAC+ : menu copilote - faire l'action suivante", "XAC+ : copilot menu - do the next action"), "XACP_menu_do_next()", "", "")

create_command("XAnimCopilotPlus/flow/cockpit_prep",  T("XAC+ : procedure preflight (preparation cockpit)", "XAC+ : preflight procedure (cockpit preparation)"), "XACP_flow('preflight')", "", "")
create_command("XAnimCopilotPlus/flow/before_start",  T("XAC+ : procedure before start", "XAC+ : before start procedure"),   "XACP_flow('before_start')", "", "")
create_command("XAnimCopilotPlus/flow/engine_start",  T("XAC+ : mise en route (2 puis 1) + before taxi", "XAC+ : engine start (2 then 1) + before taxi"), "XACP_flow('engine_start')", "", "")
create_command("XAnimCopilotPlus/flow/before_taxi",   T("XAC+ : procedure before taxi", "XAC+ : before taxi procedure"),    "XACP_flow('before_taxi')", "", "")
create_command("XAnimCopilotPlus/flow/before_takeoff",T("XAC+ : procedure before takeoff", "XAC+ : before takeoff procedure"), "XACP_flow('before_takeoff')", "", "")
create_command("XAnimCopilotPlus/flow/lineup",        T("XAC+ : line up (phares, strobes, TA/RA)", "XAC+ : line up (lights, strobes, TA/RA)"), "XACP_flow('lineup')", "", "")
create_command("XAnimCopilotPlus/flow/after_takeoff", T("XAC+ : procedure after takeoff", "XAC+ : after takeoff procedure"),  "XACP_flow('after_takeoff')", "", "")
create_command("XAnimCopilotPlus/flow/descent",       T("XAC+ : procedure descent", "XAC+ : descent procedure"),        "XACP_flow('descent')", "", "")
create_command("XAnimCopilotPlus/flow/approach",      T("XAC+ : procedure approach", "XAC+ : approach procedure"),       "XACP_flow('approach')", "", "")
create_command("XAnimCopilotPlus/flow/landing",       T("XAC+ : procedure landing", "XAC+ : landing procedure"),        "XACP_flow('landing')", "", "")
create_command("XAnimCopilotPlus/flow/after_landing", T("XAC+ : procedure after landing", "XAC+ : after landing procedure"),  "XACP_flow('after_landing')", "", "")
create_command("XAnimCopilotPlus/flow/shutdown",      T("XAC+ : procedure shutdown", "XAC+ : shutdown procedure"),       "XACP_flow('shutdown')", "", "")
create_command("XAnimCopilotPlus/flow/secure",        T("XAC+ : procedure secure", "XAC+ : secure procedure"),         "XACP_flow('secure')", "", "")
create_command("XAnimCopilotPlus/toggle_callouts",    T("XAC+ : activer/couper les annonces", "XAC+ : callouts on / off"), "XACP_toggle_enabled()", "", "")
create_command("XAnimCopilotPlus/settings_window",    T("XAC+ : fenetre de reglages", "XAC+ : settings window"),      "XACP_toggle_window()", "", "")
create_command("XAnimCopilotPlus/push_to_talk",       T("XAC+ : push-to-talk (les deux moteurs vocaux)", "XAC+ : push-to-talk"), "XACP_ptt(true)", "", "XACP_ptt(false)")
create_command("XAnimCopilotPlus/restart_voice",      T("XAC+ : relancer la reconnaissance vocale", "XAC+ : restart the voice recognition"), "XACP_restart_voice()", "", "")
end

log("v" .. XACP_VERSION .. " loaded")
