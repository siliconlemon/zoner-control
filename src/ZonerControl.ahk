#Requires AutoHotkey v2.0
#SingleInstance Force
Persistent

; =============================================================================
;  ZonerControl: cull photos in Zoner Studio X with an Xbox controller.
;
;  How it works
;   * The controller is read through XInput every few ms (polling, nothing is
;     blocked, games and other apps still see the controller normally).
;   * Actions only fire while a Zoner main window or Zoner's second monitor
;     window is the active window. Outside Zoner the script sends nothing.
;   * Zoner's panes are found from its real window structure:
;       photo pane  = control class "Zoner::HAWL::WindowT"
;       list pane   = the thumbnail area inside the panel whose text is "BrowserT"
;     In dual monitor mode Zoner moves the BrowserT panel into the
;     "second monitor" window, so the layout is read live, never remembered.
;   * Keys go to the window and pane that need them (list keys to the list,
;     everything else to the photo pane), so it does not matter which Zoner
;     window you clicked last.
;
;  Files next to this script
;   ZonerControl.ini       settings and button bindings
;   ZonerControl.log       debug log (DebugLog=1)
;   ZonerControl_test.txt  test commands (TestMode=1), see TestCmd() below
; =============================================================================

ProcessSetPriority "AboveNormal"
SetWorkingDir A_ScriptDir
CoordMode "Mouse", "Screen"
SendMode "Input"
SetWinDelay -1
SetControlDelay -1
SetMouseDelay -1

global INI_PATH  := A_ScriptDir "\ZonerControl.ini"
global LOG_PATH  := A_ScriptDir "\ZonerControl.log"
global TEST_PATH := A_ScriptDir "\ZonerControl_test.txt"
global CAPTURE_KEY := "HKCU\Software\Microsoft\Windows\CurrentVersion\GameDVR"
global CAPTURE_MARK := A_ScriptDir "\ZonerControl.capture"

; XInput button bit masks, by the names used in the INI
global BTN := Map("Up", 0x0001, "Down", 0x0002, "Left", 0x0004, "Right", 0x0008
    , "Menu", 0x0010, "View", 0x0020, "L3", 0x0040, "R3", 0x0080
    , "LB", 0x0100, "RB", 0x0200, "A", 0x1000, "B", 0x2000, "X", 0x4000, "Y", 0x8000
    , "Share", 0x10000)                            ; Share comes from GameInput, not XInput
global BTN_ORDER := ["A", "B", "X", "Y", "LB", "RB", "L3", "R3", "Menu", "Up", "Down", "Left", "Right", "Share"]
global ALL_BITS := 0x1FFFF

; Named actions that buttons can be bound to in the INI.
; [keys to send, target pane, repeats while held]
global ACTIONS := Map(
      "star0", ["{vk30}", "photo", 0], "star1", ["{vk31}", "photo", 0], "star2", ["{vk32}", "photo", 0]
    , "star3", ["{vk33}", "photo", 0], "star4", ["{vk34}", "photo", 0], "star5", ["{vk35}", "photo", 0]
    , "tag0", ["+{vk30}", "photo", 0], "tag1", ["+{vk31}", "photo", 0], "tag2", ["+{vk32}", "photo", 0]
    , "tag3", ["+{vk33}", "photo", 0], "tag4", ["+{vk34}", "photo", 0], "tag5", ["+{vk35}", "photo", 0]
    , "discard", ["", "photo", 0]
    , "prev", ["{Left}", "photo", 1], "next", ["{Right}", "photo", 1]
    , "up", ["{Up}", "list", 1], "down", ["{Down}", "list", 1]
    , "left", ["{Left}", "list", 1], "right", ["{Right}", "list", 1]
    , "full_preview", ["+{Enter}", "photo", 0])
; "discard" takes its key from [Keys] Discard.
; Special actions handled in code: zoom_in, zoom_out, photo_click, toggle_display, pause,
; hide_zoner, show_zoner, calibrate_list, calibrate_photo, none.  Custom: key:<AHK send string>@photo|list

global C := {}          ; settings, filled by LoadConfig()
global XGetState := 0   ; XInputGetState function pointer
global GI := 0          ; IGameInput (v4) for the Share button, 0 if not installed
global LC := {main: 0, photo: 0, browser: 0, list: 0, t: 0}   ; layout cache (hwnds)
global S := {paused: false, padIdx: -1, lastScan: -100000, prevB: 0, lastTick: A_TickCount
    , viewDown: false, viewUsed: false, viewT0: 0
    , rep: Map(), lsAcc: 0, lsOn: false
    , trig: Map("L", {on: false, next: 0, pend: false, pendT: 0, dbl: false}
              , "R", {on: false, next: 0, pend: false, pendT: 0, dbl: false})
    , drag: {state: 0, fx: 0, fy: 0, moved: 0, zero: 0, dirx: 1, diry: 0, rect: 0, cx: 0, cy: 0}
    , mouseHeld: false, savedCur: 0, lastSet: 0, lastMouseAct: 0
    , seenZoner: false, startTick: A_TickCount, lastWarn: Map()
    , sim: {b: 0, lt: 0, rt: 0, lx: 0, ly: 0, rx: 0, ry: 0}, testBusy: false, logBuf: []
    , lastDownT: 0, lastDownX: -99999, lastDownY: -99999, lsCount: 0, hiddenWins: [], sysLast: 0}

Init()

; -----------------------------------------------------------------------------
;  Startup, settings, tray, lifecycle
; -----------------------------------------------------------------------------
Init() {
    SetDpi()
    LoadConfig()
    LogLine("=== ZonerControl start, AHK " A_AhkVersion ", TestMode=" C.TestMode " ===")
    DllCall("winmm\timeBeginPeriod", "uint", 1)     ; lets SetTimer run near PollMs
    OnExit(Cleanup)
    InitXInput()
    InitGameInput()
    CaptureGuardOn()
    BuildTray()
    if !ProcessExist("zps.exe") {
        if FileExist(C.ZonerExe) {
            Run '"' C.ZonerExe '"'
            LogLine("started Zoner: " C.ZonerExe)
        } else
            LogLine("Zoner exe not found: " C.ZonerExe)
    }
    SetTimer Tick, C.PollMs
    SetTimer Lifecycle, 1000
    SetTimer CursorRestore, 100
    if C.TestMode
        SetTimer TestPoll, 150
}

LoadConfig() {
    global C
    C := {}
    C.ZonerExe       := R("General", "ZonerExe", EnvGet("LOCALAPPDATA") "\Programs\Zoner\ZPS X\Binary\Program64\zps.exe")
    C.PollMs         := N("General", "PollMs", 8)
    C.DebugLog       := N("General", "DebugLog", 1)
    C.TestMode       := N("General", "TestMode", 0)
    C.ExitWithZoner  := N("General", "ExitWhenZonerCloses", 1)
    C.FocusPane      := N("General", "FocusPane", 1)
    C.RestoreCursor  := N("General", "RestoreCursor", 1)
    C.RestoreDelayMs := N("General", "RestoreDelayMs", 800)
    C.Icon           := R("General", "Icon", "ZonerControl_dark.ico")
    C.NoCapture      := N("General", "PauseGameBarCapture", 1)
    C.DiscardKey     := R("Keys", "Discard", "{sc029}")
    C.ViewTapMs      := N("Timing", "ViewTapMs", 250)
    C.RepeatDelayMs  := N("Timing", "RepeatDelayMs", 400)
    C.RepeatRateMs   := N("Timing", "RepeatRateMs", 90)
    C.ToggleWaitMs   := N("Timing", "ToggleWaitMs", 3000)
    C.LS_Deadzone    := N("LeftStick", "Deadzone", 0.20)
    C.LS_Curve       := N("LeftStick", "Curve", 2.0)
    C.LS_SingleMax   := N("LeftStick", "SingleMaxNotchesPerSec", 40)
    C.LS_DualMax     := N("LeftStick", "DualMaxNotchesPerSec", 15)
    C.RS_Deadzone    := N("RightStick", "Deadzone", 0.25)
    C.RS_Curve       := N("RightStick", "Curve", 1.8)
    C.RS_MaxPxPerSec := N("RightStick", "MaxPxPerSec", 2500)
    C.RS_Invert      := N("RightStick", "Invert", 0)
    C.RS_KickPx      := N("RightStick", "KickPx", 8)
    C.RS_EdgeMargin  := N("RightStick", "EdgeMarginPx", 40)
    C.RS_Wrap        := N("RightStick", "PanWrap", 1)
    C.TrigThreshold  := N("Triggers", "Threshold", 40)
    C.ZoomMethod     := R("Triggers", "ZoomMethod", "wheel")
    C.TrigDelayMs    := N("Triggers", "RepeatDelayMs", 350)
    C.TrigMinRate    := N("Triggers", "MinRatePerSec", 3)
    C.TrigMaxRate    := N("Triggers", "MaxRatePerSec", 12)
    C.DoublePressMs  := N("Triggers", "DoublePressMs", 250)
    C.UseCalibrated  := N("Points", "UseCalibrated", 0)
    C.Points := Map()
    for key in ["SingleList", "SinglePhoto", "DualList", "DualPhoto"] {
        v := R("Points", key, "")
        if RegExMatch(v, "^\s*(-?\d+)\s*,\s*(-?\d+)", &m)
            C.Points[key] := {x: Integer(m[1]), y: Integer(m[2])}
    }
    ; Button bindings. Defaults: face buttons = color tags matching the button colors
    ; (X = To Do purple), View + face buttons = stars.
    defB := Map("A", "tag3", "B", "tag1", "Y", "tag2", "X", "tag5", "R3", "star0", "L3", "tag0"
        , "Menu", "discard", "LB", "prev", "RB", "next"
        , "Up", "up", "Down", "down", "Left", "left", "Right", "right", "Share", "full_preview")
    defL := Map("A", "star5", "Y", "star4", "X", "star3", "B", "star2", "R3", "star0", "Menu", "pause"
        , "Left", "calibrate_list", "Right", "calibrate_photo", "L3", "none", "LB", "none", "RB", "none"
        , "Up", "show_zoner", "Down", "hide_zoner", "Share", "none")
    C.Bind := Map(), C.Layer := Map()
    for name in BTN_ORDER {
        C.Bind[name] := R("Buttons", name, defB.Has(name) ? defB[name] : "none")
        C.Layer[name] := R("ViewLayer", name, defL.Has(name) ? defL[name] : "none")
    }
    C.TriggerR := R("Triggers", "RT", "zoom_in")
    C.TriggerL := R("Triggers", "LT", "zoom_out")
    C.DoubleR  := R("Triggers", "DoubleRT", "photo_click")
    C.DoubleL  := R("Triggers", "DoubleLT", "photo_click")
}

; INI helpers. Values may carry a trailing "; comment".
R(sec, key, def) {
    v := IniRead(INI_PATH, sec, key, def)
    v := Trim(RegExReplace(v, "\s;.*$"))
    return v = "" ? def : v
}
N(sec, key, def) => Number(R(sec, key, def))

BuildTray() {
    A_IconTip := "ZonerControl (controller for Zoner Studio)"
    tm := A_TrayMenu
    tm.Delete()
    tm.Add("Pause controller", (*) => TogglePause())
    tm.Add("Reload settings", (*) => (LoadConfig(), LogLine("settings reloaded")))
    tm.Add("Open log", (*) => Run('notepad.exe "' LOG_PATH '"'))
    tm.Add("Create shortcuts (Start menu + folder)", (*) => MakeShortcut())
    tm.Add()
    tm.Add("Exit", (*) => ExitApp())
    tm.Default := "Pause controller"
    SetTrayIcon()
}

SetTrayIcon() {
    try {
        if S.paused
            TraySetIcon(A_AhkPath, -207)      ; AutoHotkey's built-in "paused" icon
        else if FileExist(IconPath())
            TraySetIcon(IconPath())
        else if FileExist(C.ZonerExe)
            TraySetIcon(C.ZonerExe)
    }
}

; Creates the launcher on the desktop and in the Start menu, then gives every
; ZonerControl shortcut the ZonerControl icon. (Windows does not allow programs
; to pin to the taskbar, so pinning is manual.)
MakeShortcut() {
    for dir in [A_Programs, A_ScriptDir]
        if !FileExist(dir "\Zoner Studio + Controller.lnk") && !FileExist(dir "\ZonerControl.lnk")
            WriteShortcut(dir "\ZonerControl.lnk")
    UpdateShortcutIcons()
    TrayTip "Shortcuts in the Start menu and the script folder are ready", "ZonerControl"
}

; Rewrites existing ZonerControl shortcuts (desktop, Start menu, script folder)
; so they point at this script and use ZonerControl.ico. Names are kept.
UpdateShortcutIcons() {
    for dir in [A_Desktop, A_Programs, A_ScriptDir]
        for name in ["Zoner Studio + Controller.lnk", "ZonerControl.lnk"]
            if FileExist(dir "\" name)
                WriteShortcut(dir "\" name)
}

IconPath() => InStr(C.Icon, ":") ? C.Icon : A_ScriptDir "\" C.Icon

WriteShortcut(lnk) {
    ico := FileExist(IconPath()) ? IconPath() : C.ZonerExe
    try {
        FileCreateShortcut A_AhkPath, lnk, A_ScriptDir, '"' A_ScriptFullPath '"'
            , "Starts Zoner Studio together with the ZonerControl controller script", ico
        LogLine("shortcut written: " lnk " icon " ico)
    } catch as e
        LogLine("shortcut FAILED: " lnk " (" e.Message ")")
}

Lifecycle() {
    if ProcessExist("zps.exe") {
        S.seenZoner := true
        return
    }
    if S.seenZoner && C.ExitWithZoner {
        LogLine("Zoner closed, exiting")
        ExitApp
    }
    if !S.seenZoner && A_TickCount - S.startTick > 120000 {
        LogLine("Zoner did not start within 2 minutes, exiting")
        ExitApp
    }
}

Cleanup(reason, code) {
    ReleaseAll("exit " reason)
    CaptureGuardOff()
    DllCall("winmm\timeEndPeriod", "uint", 1)
    LogLine("=== ZonerControl exit (" reason ") ===")
    FlushLog()
    return 0
}

TogglePause() => SetPaused(!S.paused)

SetPaused(state) {
    if S.paused = state
        return
    S.paused := state
    ReleaseAll(state ? "pause" : "resume")
    try state ? A_TrayMenu.Check("Pause controller") : A_TrayMenu.Uncheck("Pause controller")
    SetTrayIcon()
    LogLine(state ? "PAUSED" : "RESUMED")
    TrayTip state ? "Controller paused" : "Controller active", "ZonerControl"
}

; View + D-pad Down: minimize Zoner's windows and pause the controller.
HideZoner() {
    L := GetLayout(true)
    wins := []
    for w in [L.listWin, L.photoWin, L.main]          ; second monitor window first
        if w && !HasVal(wins, w)
            wins.Push(w)
    SetPaused(true)
    for w in wins
        try WinMinimize "ahk_id " w
    S.hiddenWins := wins
    LogLine("hide: minimized " wins.Length " Zoner window(s), controller paused")
}

; View + D-pad Up: bring back what HideZoner minimized and resume.
; Works while Zoner is minimized, but only after HideZoner hid it.
ShowZoner() {
    wins := S.hiddenWins
    S.hiddenWins := []
    for w in wins
        if IsWin(w)
            try WinRestore "ahk_id " w
    L := GetLayout(true)
    if L.main {
        try WinActivate "ahk_id " L.main
        WinWaitActive "ahk_id " L.main, , 1
    }
    SetPaused(false)
    LogLine("show: restored " wins.Length " Zoner window(s), controller active")
}

HasVal(arr, v) {
    for x in arr
        if x = v
            return true
    return false
}

; -----------------------------------------------------------------------------
;  Controller input
; -----------------------------------------------------------------------------
InitXInput() {
    global XGetState
    for dll in ["xinput1_4.dll", "xinput1_3.dll", "xinput9_1_0.dll"] {
        h := DllCall("LoadLibrary", "str", dll, "ptr")
        if !h
            continue
        XGetState := DllCall("GetProcAddress", "ptr", h, "astr", "XInputGetState", "ptr")
        if XGetState {
            LogLine("XInput loaded: " dll)
            return
        }
    }
    LogLine("XInput is not available on this system")
    MsgBox "XInput could not be loaded, the controller cannot be read.", "ZonerControl", "Icon!"
}

; The Share button is not in XInput. Microsoft's GameInput redistributable
; reports it (winget install Microsoft.GameInput). If it is not installed,
; everything else still works and Share does nothing. The Xbox button is left
; alone on purpose (it stays with Windows and Game Bar).
InitGameInput() {
    global GI
    paths := []
    try paths.Push(RTrim(RegRead("HKLM\SOFTWARE\Microsoft\GameInput", "RedistDir"), "\") "\GameInputRedist.dll")
    paths.Push(A_WinDir "\System32\GameInputRedist.dll")
    iid := Buffer(16)
    DllCall("ole32\CLSIDFromString", "WStr", "{F2DAAE4C-4D21-4250-8953-4F791E6279AB}", "Ptr", iid)   ; IGameInput v4
    for path in paths {
        if !FileExist(path)
            continue
        h := DllCall("LoadLibrary", "Str", path, "Ptr")
        fn := h ? DllCall("GetProcAddress", "Ptr", h, "AStr", "GameInputInitialize", "Ptr") : 0
        if !fn
            continue
        ptr := 0
        if DllCall(fn, "Ptr", iid, "Ptr*", &ptr, "Int") = 0 && ptr {
            GI := ptr
            ComCall(13, GI, "Int", 1, "Int")             ; EnableBackgroundInput(true)
            LogLine("GameInput loaded (" path "), Share button available")
            return
        }
    }
    LogLine("GameInput redistributable not found, Share button unavailable")
}

; Windows' Game Bar takes a screenshot on every Share press. While ZonerControl
; runs (and Share is usable), Game Bar capture is switched off and the previous
; value is restored on exit. A marker file remembers the original value, so it
; is restored even after a crash, on the next start or by uninstall.bat.

CaptureGuardOn() {
    if !C.NoCapture || !GI {
        CaptureGuardOff()                             ; a leftover marker from a killed run
        return
    }
    cur := 1
    try cur := RegRead(CAPTURE_KEY, "AppCaptureEnabled")
    if !FileExist(CAPTURE_MARK) {
        if cur = 0 {
            LogLine("Game Bar capture is already off, leaving it alone")
            return
        }
        FileAppend cur, CAPTURE_MARK
    }
    try {
        RegWrite 0, "REG_DWORD", CAPTURE_KEY, "AppCaptureEnabled"
        LogLine("Game Bar capture paused while ZonerControl runs (was " FileRead(CAPTURE_MARK) ")")
    }
}

CaptureGuardOff() {
    if !FileExist(CAPTURE_MARK)
        return
    try {
        orig := Integer(Trim(FileRead(CAPTURE_MARK)))
        RegWrite orig, "REG_DWORD", CAPTURE_KEY, "AppCaptureEnabled"
        FileDelete CAPTURE_MARK
        LogLine("Game Bar capture restored to " orig)
    }
}

; Returns GameInputSystemButtons: 1 = Guide (Xbox button), 2 = Share.
ReadSystemButtons() {
    if !GI
        return 0
    r := 0
    if ComCall(4, GI, "UInt", 0x00200000, "Ptr", 0, "Ptr*", &r, "Int") != 0 || !r   ; GetCurrentReading(SystemButton)
        return S.sysLast
    b := 0
    ComCall(21, r, "UInt*", &b, "Int")                  ; IGameInputReading::GetSystemButtonState
    ComCall(2, r, "UInt")                               ; Release
    S.sysLast := b
    return b
}

; Returns the current controller state, or 0 when there is none.
PollPad() {
    static buf := Buffer(16, 0)
    if !XGetState
        return 0
    if S.padIdx >= 0 {
        if DllCall(XGetState, "uint", S.padIdx, "ptr", buf, "uint") = 0
            return ParsePad(buf)
        LogLine("controller on slot " S.padIdx " disconnected")
        S.padIdx := -1
        OnPadLost()
    }
    ; Looking for a controller is slow on empty slots, so only once a second.
    if A_TickCount - S.lastScan < 1000
        return 0
    S.lastScan := A_TickCount
    Loop 4 {
        if DllCall(XGetState, "uint", A_Index - 1, "ptr", buf, "uint") = 0 {
            S.padIdx := A_Index - 1
            p := ParsePad(buf)
            S.prevB := p.b          ; buttons already held at connect do not fire
            LogLine("controller connected on slot " S.padIdx)
            return p
        }
    }
    return 0
}

ParsePad(buf) {
    p := {}
    p.b := NumGet(buf, 4, "ushort"), p.lt := NumGet(buf, 6, "uchar"), p.rt := NumGet(buf, 7, "uchar")
    p.lx := Ax(NumGet(buf, 8, "short")), p.ly := Ax(NumGet(buf, 10, "short"))
    p.rx := Ax(NumGet(buf, 12, "short")), p.ry := Ax(NumGet(buf, 14, "short"))
    return p
}
Ax(v) => Max(-1.0, v / 32767.0)

OnPadLost() {
    ReleaseAll("controller lost")
    S.prevB := 0
    S.viewDown := false
}

; Real controller merged with simulated input from test mode.
ReadController() {
    p := ReadControllerXI()
    if p {
        sys := ReadSystemButtons()
        if sys & 2
            p.b |= BTN["Share"]
    }
    return p
}

ReadControllerXI() {
    real := PollPad()
    if !C.TestMode
        return real
    sm := S.sim
    if !real
        return {b: sm.b, lt: sm.lt, rt: sm.rt, lx: sm.lx, ly: sm.ly, rx: sm.rx, ry: sm.ry}
    return {b: real.b | sm.b, lt: Max(real.lt, sm.lt), rt: Max(real.rt, sm.rt)
        , lx: sm.lx ? sm.lx : real.lx, ly: sm.ly ? sm.ly : real.ly
        , rx: sm.rx ? sm.rx : real.rx, ry: sm.ry ? sm.ry : real.ry}
}

; Radial deadzone plus response curve. Returns scaled x, y and magnitude 0..1.
StickVec(x, y, dz, curve) {
    m := Sqrt(x * x + y * y)
    if m <= dz
        return {x: 0, y: 0, mag: 0}
    k := Min(1, (m - dz) / (1 - dz)) ** curve
    return {x: x / m * k, y: y / m * k, mag: k}
}

; -----------------------------------------------------------------------------
;  Main loop
; -----------------------------------------------------------------------------
Tick() {
    SetDpi()
    now := A_TickCount
    dt := Min(now - S.lastTick, 50)
    S.lastTick := now
    p := ReadController()
    if !p {
        if S.prevB {
            S.prevB := 0
            S.viewDown := false
        }
        return
    }
    b := p.b
    pressed := b & ~S.prevB & ALL_BITS
    released := ~b & S.prevB & ALL_BITS
    S.prevB := b
    active := ZonerTargetActive()
    if (pressed || released)
        LogLine("pad " BtnNames(pressed, "+") BtnNames(released, "-") "| zoner active=" (active ? 1 : 0) (S.paused ? " PAUSED" : ""))

    ; ---- View: quick tap toggles display mode, hold = layer -------------------
    vb := BTN["View"]
    if pressed & vb {
        S.viewDown := true, S.viewUsed := false, S.viewT0 := now
    }
    others := pressed & ~vb
    if S.viewDown && others {
        S.viewUsed := true
        for name in BTN_ORDER
            if others & BTN[name] {
                act := C.Layer[name]
                ; show_zoner is the one action that works outside Zoner,
                ; and only when this script minimized Zoner.
                if active || (act = "show_zoner" && S.hiddenWins.Length)
                    RunBinding(act, "View+" name)
            }
        others := 0
    }
    if released & vb {
        wasTap := S.viewDown && !S.viewUsed && (now - S.viewT0 <= C.ViewTapMs)
        S.viewDown := false
        if wasTap {
            if active && !S.paused
                ToggleDisplay()
            else
                LogLine("View tap ignored (" (S.paused ? "paused" : "Zoner not active") ")")
        } else if !S.viewUsed
            LogLine("View released after " (now - S.viewT0) " ms with no other button, nothing done")
    }

    if S.paused || !active {
        StopMotion(S.paused ? "paused" : "Zoner not active")
        return
    }

    ; ---- normal buttons ------------------------------------------------------
    if others
        for name in BTN_ORDER
            if others & BTN[name]
                RunBinding(C.Bind[name], name, name)
    HandleRepeat(b, now)

    ; ---- analog --------------------------------------------------------------
    HandleLeftStick(p, dt)
    HandleTriggers(p, now)
    HandleRightStick(p, dt)
}

; Runs one bound action. repName = button name when the action may auto-repeat.
RunBinding(act, label, repName := "") {
    act := Trim(act)
    if act = "" || act = "none" {
        LogLine(label " -> unbound")
        return
    }
    if S.paused && act != "pause" && act != "show_zoner"
        return
    switch act {
        case "pause":           TogglePause()
        case "toggle_display":  ToggleDisplay()
        case "hide_zoner":      HideZoner()
        case "show_zoner":      ShowZoner()
        case "zoom_in":         Zoom(true, label)
        case "zoom_out":        Zoom(false, label)
        case "photo_click":     PhotoClick(label)
        case "calibrate_list":  Calibrate("List")
        case "calibrate_photo": Calibrate("Photo")
        default:
            if RegExMatch(act, "i)^key:(.+?)(?:@(photo|list))?$", &m) {
                KeyAction(m[1], m[2] ? m[2] : "photo", label " custom")
                return
            }
            if !ACTIONS.Has(act) {
                LogLine(label " -> unknown action '" act "' (check ZonerControl.ini)")
                return
            }
            a := ACTIONS[act]
            keys := act = "discard" ? C.DiscardKey : a[1]
            KeyAction(keys, a[2], label " " act)
            if a[3] && repName != ""
                S.rep[repName] := {next: A_TickCount + C.RepeatDelayMs, act: act}
    }
}

HandleRepeat(b, now) {
    for name, rp in S.rep.Clone() {
        if !(b & BTN[name]) || S.viewDown {
            S.rep.Delete(name)
            continue
        }
        if now >= rp.next {
            rp.next := now + C.RepeatRateMs
            a := ACTIONS[rp.act]
            KeyAction(a[1], a[2], name " " rp.act " (repeat)")
        }
    }
}

; Stops anything that is in motion and releases the mouse button if we hold it.
StopMotion(why) {
    if S.drag.state || S.mouseHeld || S.rep.Count || S.lsOn || S.trig["L"].on || S.trig["R"].on
        ReleaseAll(why)
}

ReleaseAll(why) {
    if S.drag.state = 1 || S.mouseHeld {
        Send "{LButton up}"
        LogLine("released left mouse button (" why ")")
    }
    S.mouseHeld := false
    S.drag.state := 0
    for k in ["Shift", "Ctrl", "Alt"]
        if GetKeyState(k) && !GetKeyState(k, "P") {
            Send "{" k " up}"
            LogLine("released stuck " k " (" why ")")
        }
    S.lsAcc := 0, S.lsOn := false
    S.rep := Map()
    for side in ["L", "R"]
        t := S.trig[side], t.on := false, t.pend := false, t.dbl := false
}

; -----------------------------------------------------------------------------
;  Zoner window and pane detection
; -----------------------------------------------------------------------------
RootOf(h) => DllCall("GetAncestor", "ptr", h, "uint", 2, "ptr")
IsWin(h) => h && DllCall("IsWindow", "ptr", h)
IsVis(h) => h && DllCall("IsWindowVisible", "ptr", h)

; True when the active window is one of Zoner's two working windows
; (not a dialog, not another program).
ZonerTargetActive() {
    static lastA := 0, lastT := 0, lastRes := false
    a := WinExist("A")
    if a = lastA && A_TickCount - lastT < 300
        return lastRes
    res := false
    if a {
        try {
            if WinGetProcessName(a) = "zps.exe" {
                L := GetLayout()
                res := a = L.main || a = L.photoWin || a = L.listWin
                if !res {                        ; maybe a new window, rescan once
                    L := GetLayout(true)
                    res := a = L.main || a = L.photoWin || a = L.listWin
                }
            }
        }
    }
    lastA := a, lastT := A_TickCount, lastRes := res
    return res
}

GetLayout(force := false) {
    if force || A_TickCount - LC.t > 2000 || !IsWin(LC.main)
        || (LC.photo && !IsWin(LC.photo)) || (LC.list && !IsWin(LC.list))
        Rescan()
    L := {ok: LC.main != 0, main: LC.main, photo: 0, photoWin: 0, list: 0, listWin: 0, dual: false, fs: false}
    if !L.ok
        return L
    if IsVis(LC.photo)
        L.photo := LC.photo, L.photoWin := RootOf(LC.photo)
    if IsVis(LC.list)
        L.list := LC.list, L.listWin := RootOf(LC.list)
    L.dual := (L.listWin && L.listWin != L.main) ? true : false
    try L.fs := !(WinGetStyle(L.main) & 0xC00000)    ; F12 removes the caption
    return L
}

Rescan() {
    LC.t := A_TickCount
    main := 0, photo := 0, photoArea := 0, browser := 0, list := 0
    for w in WinGetList("ahk_exe zps.exe") {
        try ctls := WinGetControlsHwnd(w)
        catch
            continue
        for hc in ctls {
            try {
                cls := WinGetClass(hc)
                if cls = "ZPS_WND_EXTPANEL" {
                    t := ControlGetText(hc)
                    if t = "MasterTabBar" && !main
                        main := w
                    else if t = "BrowserT" && IsVis(hc)
                        browser := hc
                } else if cls = "Zoner::HAWL::WindowT" && IsVis(hc) {
                    WinGetPos , , &cw, &ch, hc
                    if cw * ch > photoArea
                        photo := hc, photoArea := cw * ch
                }
            }
        }
    }
    if !main && photo
        main := RootOf(photo)
    ; the thumbnail area = the largest AfxWnd140u inside the BrowserT panel
    if browser {
        try {
            WinGetPos &bx, &by, &bw, &bh, browser
            best := 0
            for hc in WinGetControlsHwnd(RootOf(browser)) {
                if WinGetClass(hc) != "AfxWnd140u" || !IsVis(hc)
                    continue
                WinGetPos &x, &y, &w, &h, hc
                if x >= bx && y >= by && x + w <= bx + bw && y + h <= by + bh && w * h > best
                    list := hc, best := w * h
            }
        }
    }
    if main != LC.main || photo != LC.photo || list != LC.list
        LogLine(Format("layout scan: main {} | photo {} | list {}", HwndDesc(main), CtlDesc(photo), CtlDesc(list)))
    LC.main := main, LC.photo := photo, LC.browser := browser, LC.list := list
}

; -----------------------------------------------------------------------------
;  Keys
; -----------------------------------------------------------------------------
; Makes the right Zoner window active and puts focus on the right pane,
; then sends the keys. target = "photo" or "list".
KeyAction(keys, target, why) {
    L := GetLayout()
    if !L.ok {
        LogLine(why " -> no Zoner window found")
        return
    }
    if target = "list" && L.list
        win := L.listWin, ctl := L.list
    else if L.photo
        win := L.photoWin, ctl := L.photo
    else if L.list
        win := L.listWin, ctl := L.list
    else
        win := L.main, ctl := 0
    if !FocusTarget(win, ctl) {
        LogLine(why " -> FAILED to activate " HwndDesc(win))
        return
    }
    Send keys
    MouseGetPos &mx, &my
    LogLine(Format("{} -> {} to {} pane {} | cursor {},{}", why, keys, HwndDesc(win), CtlDesc(ctl), mx, my))
}

FocusTarget(win, ctl) {
    if !WinActive("ahk_id " win) {
        try WinActivate "ahk_id " win
        if !WinWaitActive("ahk_id " win, , 0.6)
            return false
    }
    if ctl && C.FocusPane {
        f := 0
        try f := ControlGetFocus("ahk_id " win)
        if f != ctl && !(f && DllCall("IsChild", "ptr", ctl, "ptr", f))
            try ControlFocus ctl
    }
    return true
}

; -----------------------------------------------------------------------------
;  Display mode toggle (View tap). Reads the real state every time.
; -----------------------------------------------------------------------------
ToggleDisplay() {
    L := GetLayout(true)
    if !L.ok {
        LogLine("toggle: Zoner main window not found")
        return
    }
    LogLine("toggle: current state dual=" L.dual " fullscreen=" L.fs)
    if L.dual || L.fs {
        if L.fs {
            FocusTarget(L.main, 0)
            Send "{F12}"
            LogLine("toggle: F12 sent, fullscreen off=" WaitState("fs", false))
        }
        L := GetLayout(true)
        if L.dual {
            FocusTarget(L.main, 0)
            Send "{F10}"
            LogLine("toggle: F10 sent, second monitor off=" WaitState("dual", false))
        }
    } else {
        FocusTarget(L.main, 0)
        Send "{F10}"
        if WaitState("dual", true) {
            Sleep 200
            L := GetLayout(true)
            FocusTarget(L.main, 0)
            Send "{F12}"
            LogLine("toggle: entered second monitor, fullscreen on=" WaitState("fs", true))
        } else
            LogLine("toggle: F10 sent but the second monitor window did not appear")
    }
}

WaitState(what, want) {
    stop := A_TickCount + C.ToggleWaitMs
    while A_TickCount < stop {
        Sleep 60
        L := GetLayout(true)
        if (what = "dual" ? L.dual : L.fs) = want
            return true
    }
    return false
}

; -----------------------------------------------------------------------------
;  Mouse: points, wheel, drag
; -----------------------------------------------------------------------------
PanePoint(L, ctl, kind) {
    key := (L.dual ? "Dual" : "Single") kind
    cal := C.Points.Has(key) ? C.Points[key] : 0
    if ctl && !(C.UseCalibrated && cal) {
        WinGetPos &x, &y, &w, &h, ctl
        if w > 50 && h > 50
            return {x: x + w // 2, y: y + h // 2, ctl: ctl, rect: {l: x, t: y, r: x + w, b: y + h}, src: "auto"}
    }
    if cal {
        rc := {l: cal.x - 300, t: cal.y - 300, r: cal.x + 300, b: cal.y + 300}
        if ctl {
            WinGetPos &x, &y, &w, &h, ctl
            rc := {l: x, t: y, r: x + w, b: y + h}
        }
        return {x: cal.x, y: cal.y, ctl: ctl, rect: rc, src: "calibrated " key}
    }
    return 0
}

; Safety check: the point really is over the intended Zoner pane.
PointOk(pt) {
    h := DllCall("WindowFromPoint", "int64", (pt.x & 0xFFFFFFFF) | (pt.y << 32), "ptr")
    if !h
        return false
    if pt.ctl
        return h = pt.ctl || DllCall("IsChild", "ptr", pt.ctl, "ptr", h)
    try return WinGetProcessName(RootOf(h)) = "zps.exe"
    return false
}

Warn(key, msg) {             ; log a repeated warning at most every 2 s
    if !S.lastWarn.Has(key) || A_TickCount - S.lastWarn[key] > 2000 {
        S.lastWarn[key] := A_TickCount
        LogLine(msg)
    }
}

SaveCursor() {
    if C.RestoreCursor && !S.savedCur {
        MouseGetPos &x, &y
        S.savedCur := {x: x, y: y}
    }
}

MoveTo(x, y) {
    MouseMove x, y, 0
    S.lastSet := {x: x, y: y}
    S.lastMouseAct := A_TickCount
}

CursorRestore() {
    if !S.savedCur || S.drag.state = 1 || A_TickCount - S.lastMouseAct < C.RestoreDelayMs
        return
    SetDpi()
    MouseGetPos &x, &y
    if S.lastSet && (Abs(x - S.lastSet.x) > 3 || Abs(y - S.lastSet.y) > 3) {
        S.savedCur := 0          ; the real mouse was moved meanwhile, leave it there
        return
    }
    MouseMove S.savedCur.x, S.savedCur.y, 0
    S.savedCur := 0
}

WheelAt(pt, up, cnt, why, quiet := false) {
    if !PointOk(pt) {
        Warn("wheel" why, why " -> skipped, point " pt.x "," pt.y " is not over the target pane")
        return false
    }
    SaveCursor()
    MoveTo(pt.x, pt.y)
    Send up ? "{WheelUp " cnt "}" : "{WheelDown " cnt "}"
    if !quiet
        LogLine(Format("{} -> wheel {} x{} at {},{} ({}) over {}", why, up ? "up" : "down", cnt, pt.x, pt.y, pt.src, CtlDesc(pt.ctl)))
    return true
}

Zoom(zoomIn, why) {
    if C.ZoomMethod = "keys" {
        KeyAction(zoomIn ? "{NumpadAdd}" : "{NumpadSub}", "photo", why (zoomIn ? " zoom in" : " zoom out"))
        return
    }
    L := GetLayout()
    pt := PanePoint(L, L.photo, "Photo")
    if !pt {
        Warn("zoom", why " zoom -> no photo pane visible")
        return
    }
    WheelAt(pt, zoomIn, 1, why (zoomIn ? " zoom in" : " zoom out"))
}

; Triggers. With a double press binding, the first squeeze holds its action for
; DoublePressMs: a second squeeze inside that window runs the double press
; action instead (and nothing else), otherwise the held action is sent late and
; holding keeps repeating as usual.
HandleTriggers(p, now) {
    th := C.TrigThreshold / 255
    for side in ["R", "L"] {
        v := (side = "R" ? p.rt : p.lt) / 255
        t := S.trig[side]
        act := side = "R" ? C.TriggerR : C.TriggerL
        dact := Trim(side = "R" ? C.DoubleR : C.DoubleL)
        hasDbl := dact != "" && dact != "none"
        if t.pend && now - t.pendT >= C.DoublePressMs {
            t.pend := false
            RunBinding(act, side "T")
        }
        if v < th {
            t.on := false, t.dbl := false
            continue
        }
        if !t.on {
            t.on := true, t.next := now + C.TrigDelayMs
            if t.pend {
                t.pend := false, t.dbl := true
                RunBinding(dact, side "T double press")
            } else if hasDbl {
                t.pend := true, t.pendT := now
            } else
                RunBinding(act, side "T")
            continue
        }
        if t.dbl || t.pend
            continue
        if now >= t.next {
            k := (v - th) / (1 - th)
            rate := C.TrigMinRate + (C.TrigMaxRate - C.TrigMinRate) * k
            t.next := now + 1000 / rate
            RunBinding(act, side "T (held " Round(v * 100) "%)")
        }
    }
}

; A left click at the photo pane centre (Zoner: zoom in by a set amount, or
; zoom to fit when already zoomed). Goes through SafeDown, so it can never join
; a recent pan press into a double-click (which would leave the preview).
PhotoClick(why) {
    if S.drag.state = 1
        EndDrag("click")
    L := GetLayout()
    pt := PanePoint(L, L.photo, "Photo")
    if !pt || !PointOk(pt) {
        Warn("click", why " -> no photo pane under the photo point, click skipped")
        return
    }
    SaveCursor()
    gx := pt.x, gy := pt.y
    SafeDown(&gx, &gy, pt.rect)
    Send "{LButton up}"
    S.lastMouseAct := A_TickCount
    LogLine(Format("{} -> click at {},{} ({}) over {}", why, gx, gy, pt.src, CtlDesc(pt.ctl)))
}

; Left stick: scroll the photo list with the wheel, without touching the selection.
HandleLeftStick(p, dt) {
    v := StickVec(p.lx, p.ly, C.LS_Deadzone, C.LS_Curve)
    if !v.mag {
        if S.lsOn
            LogLine("left stick -> scroll end, " S.lsCount " notches")
        S.lsOn := false, S.lsAcc := 0, S.lsCount := 0
        return
    }
    L := GetLayout()
    ; dual: vertical grid, stick down = scroll down.
    ; single: horizontal filmstrip, stick right or down = scroll towards later photos.
    dir := L.dual ? -v.y : (Abs(v.x) >= Abs(v.y) ? v.x : -v.y)
    if !dir
        return
    if !S.lsOn
        S.lsOn := true, S.lsAcc := 0.99      ; first notch comes right away
    S.lsAcc += (L.dual ? C.LS_DualMax : C.LS_SingleMax) * Abs(dir) * dt / 1000
    cnt := Floor(S.lsAcc)
    if cnt < 1
        return
    S.lsAcc -= cnt
    pt := PanePoint(L, L.list, "List")
    if !pt {
        Warn("list", "left stick -> no list pane visible")
        return
    }
    first := S.lsCount = 0
    if WheelAt(pt, dir < 0, cnt, "left stick scroll start (" (L.dual ? "grid" : "filmstrip") ")", !first)
        S.lsCount += cnt
}

; Right stick: pan the photo with a left-button drag inside the photo pane.
; The button goes down only past the deadzone, the cursor always moves at least
; KickPx before release (never a plain click), and the cursor never leaves the pane.
; At the pane edge it re-grabs on the far side and keeps going (PanWrap=1, the
; default), or with PanWrap=0 stops (state 2) until the stick is centred again.
HandleRightStick(p, dt) {
    v := StickVec(p.rx, p.ry, C.RS_Deadzone, C.RS_Curve)
    d := S.drag
    sgn := C.RS_Invert ? -1 : 1
    if d.state = 2 {
        if v.mag
            d.zero := 0
        else if ++d.zero >= 2 {
            d.state := 0
            LogLine("pan: stick centred, ready for the next pan")
        }
        return
    }
    if !d.state {
        if !v.mag
            return
        L := GetLayout()
        pt := PanePoint(L, L.photo, "Photo")
        if !pt || !PointOk(pt) {
            Warn("pan", "right stick -> no photo pane under the photo point, pan skipped")
            return
        }
        SaveCursor()
        gx := pt.x, gy := pt.y
        SafeDown(&gx, &gy, pt.rect)
        S.mouseHeld := true
        d.state := 1, d.fx := gx, d.fy := gy, d.cx := pt.x, d.cy := pt.y
        d.moved := 0, d.zero := 0, d.rect := pt.rect
        d.dirx := sgn * v.x / v.mag, d.diry := -sgn * v.y / v.mag
        LogLine(Format("right stick -> pan start, button down at {},{} ({}) in {}", gx, gy, pt.src, CtlDesc(pt.ctl)))
        DragStep(d.dirx * C.RS_KickPx, d.diry * C.RS_KickPx)
        return
    }
    if !v.mag {
        if ++d.zero >= 2
            EndDrag("stick centred")
        return
    }
    d.zero := 0
    d.dirx := sgn * v.x / v.mag, d.diry := -sgn * v.y / v.mag
    step := C.RS_MaxPxPerSec * dt / 1000
    DragStep(sgn * v.x * step, -sgn * v.y * step)
}

DragStep(dx, dy) {
    d := S.drag, rc := d.rect, m := C.RS_EdgeMargin
    nx := d.fx + dx, ny := d.fy + dy
    if (nx < rc.l + m || nx > rc.r - m || ny < rc.t + m || ny > rc.b - m) && !C.RS_Wrap {
        ; Reached the pane edge: stop here and wait for the stick to be centred.
        nx := Min(Max(nx, rc.l + m), rc.r - m), ny := Min(Max(ny, rc.t + m), rc.b - m)
        MoveTo(Round(nx), Round(ny))
        d.moved += Abs(nx - d.fx) + Abs(ny - d.fy)
        d.fx := nx, d.fy := ny, d.moved := Max(d.moved, C.RS_KickPx)
        EndDrag("edge reached")
        d.state := 2, d.zero := 0
        return
    }
    if nx < rc.l + m || nx > rc.r - m || ny < rc.t + m || ny > rc.b - m {
        ; Reached the pane edge: let go and grab again on the far side of the
        ; centre, so the pan can keep going the same way.
        Send "{LButton up}"
        reach := 0.35 * Min(rc.r - rc.l, rc.b - rc.t)
        gx := Round(d.cx - d.dirx * reach), gy := Round(d.cy - d.diry * reach)
        SafeDown(&gx, &gy, rc)
        d.fx := gx, d.fy := gy, d.moved := 0
        nx := d.fx + dx, ny := d.fy + dy
        LogLine("pan: edge reached, re-grab at " gx "," gy)
    }
    MoveTo(Round(nx), Round(ny))
    d.moved += Abs(nx - d.fx) + Abs(ny - d.fy)
    d.fx := nx, d.fy := ny
}

; Presses the left button at x,y, but never where the press could join the
; previous one into a double-click (a double-click makes Zoner leave the
; preview). If needed the press point is moved sideways.
SafeDown(&x, &y, rc) {
    static dblT := DllCall("GetDoubleClickTime"), cx := SysGet(36), cy := SysGet(37), flip := 1
    if A_TickCount - S.lastDownT < dblT + 150
        && Abs(x - S.lastDownX) <= 4 * cx + 8 && Abs(y - S.lastDownY) <= 4 * cy + 8 {
        off := 8 * Max(cx, cy) + 24
        flip := -flip
        ny := y + flip * off
        if ny < rc.t + 10 || ny > rc.b - 10
            ny := y - flip * off
        y := ny
        LogLine("pan: press point moved " off " px so it cannot become a double-click")
    }
    MoveTo(x, y)
    Send "{LButton down}"
    S.lastDownT := A_TickCount, S.lastDownX := x, S.lastDownY := y
}

EndDrag(why) {
    d := S.drag
    if d.state != 1
        return
    if d.moved < C.RS_KickPx
        DragStep(d.dirx * C.RS_KickPx, d.diry * C.RS_KickPx)
    Send "{LButton up}"
    S.mouseHeld := false
    d.state := 0
    S.lastMouseAct := A_TickCount
    LogLine("right stick -> pan end, button up at " Round(d.fx) "," Round(d.fy) " (" why ")")
}

Calibrate(kind) {
    MouseGetPos &x, &y
    L := GetLayout(true)
    key := (L.dual ? "Dual" : "Single") kind
    IniWrite x "," y, INI_PATH, "Points", key
    C.Points[key] := {x: x, y: y}
    LogLine("calibrated " key " = " x "," y)
    TrayTip key " point saved (" x "," y ")", "ZonerControl"
}

; -----------------------------------------------------------------------------
;  Test mode: ZonerControl_test.txt, one command per line, file is consumed.
;    press <btn>[+<btn>] [ms]   tap buttons (default 80 ms)
;    down <btn> / up <btn>      hold / release
;    stick L|R <x> <y> [ms]     -1..1, y up positive. With ms it re-centres after
;    trigger L|R <0-255> [ms]
;    wait <ms>
;    state [label]              log layout, points, active window, cursor
;    zero                       release all simulated input
;    activate main|photo|list   bring that Zoner window to the front
;    reload                     restart the script (after editing it)
;    shortcut                   create the desktop launcher
;    quit                       exit the script
; -----------------------------------------------------------------------------
TestPoll() {
    if S.testBusy || !FileExist(TEST_PATH)
        return
    try txt := FileRead(TEST_PATH, "UTF-8")
    catch
        return
    try FileDelete TEST_PATH
    if Trim(txt, " `t`r`n") = ""
        return
    S.testBusy := true
    try {
        for line in StrSplit(txt, "`n", "`r") {
            line := Trim(line)
            if line = "" || SubStr(line, 1, 1) = ";"
                continue
            LogLine("TEST >> " line)
            TestCmd(line)
        }
    } catch as e
        LogLine("TEST error: " e.Message " (line " e.Line ")")
    S.testBusy := false
    LogLine("TEST done")
}

TestCmd(line) {
    a := StrSplit(RegExReplace(line, "\s+", " "), " ")
    sm := S.sim
    switch a[1] {
        case "press":
            m := MaskOf(a[2])
            sm.b |= m
            Sleep a.Length >= 3 ? Integer(a[3]) : 80
            sm.b &= ~m
            Sleep 40
        case "down":
            sm.b |= MaskOf(a[2])
            Sleep 30
        case "up":
            sm.b &= ~MaskOf(a[2])
            Sleep 30
        case "stick":
            x := Number(a[3]), y := Number(a[4])
            if a[2] = "L"
                sm.lx := x, sm.ly := y
            else
                sm.rx := x, sm.ry := y
            if a.Length >= 5 {
                Sleep Integer(a[5])
                if a[2] = "L"
                    sm.lx := 0, sm.ly := 0
                else
                    sm.rx := 0, sm.ry := 0
                Sleep 60
            }
        case "trigger":
            v := Integer(a[3])
            if a[2] = "L"
                sm.lt := v
            else
                sm.rt := v
            if a.Length >= 4 {
                Sleep Integer(a[4])
                if a[2] = "L"
                    sm.lt := 0
                else
                    sm.rt := 0
                Sleep 40
            }
        case "wait":
            Sleep Integer(a[2])
        case "state":
            LogState(a.Length >= 2 ? a[2] : "")
        case "zero":
            sm.b := 0, sm.lt := 0, sm.rt := 0, sm.lx := 0, sm.ly := 0, sm.rx := 0, sm.ry := 0
        case "quit":
            ExitApp
        case "shortcut":
            MakeShortcut()
        case "icons":
            UpdateShortcutIcons()
        case "reload":
            S.testBusy := false
            Reload
        case "activate":            ; test only: bring a Zoner window to the front
            L := GetLayout(true)
            w := a[2] = "list" ? L.listWin : a[2] = "photo" ? L.photoWin : L.main
            if w {
                WinActivate "ahk_id " w
                WinWaitActive "ahk_id " w, , 1
            }
            LogLine("TEST active now " HwndDesc(WinExist("A")))
        default:
            LogLine("TEST unknown command: " line)
    }
}

MaskOf(names) {
    m := 0
    for n in StrSplit(names, "+")
        if BTN.Has(n)
            m |= BTN[n]
        else
            LogLine("TEST unknown button: " n)
    return m
}

LogState(label) {
    L := GetLayout(true)
    MouseGetPos &mx, &my
    pp := PanePoint(L, L.photo, "Photo"), lp := PanePoint(L, L.list, "List")
    mm := "-"
    try mm := WinGetMinMax(L.main)
    LogLine(Format("STATE {} | active {} | dual={} fs={} paused={} minmax={} pad={} | main {} | photo {} | list {} | photoPt {} | listPt {} | cursor {},{} | LButton={}"
        , label, HwndDesc(WinExist("A")), L.dual, L.fs, S.paused, mm, S.padIdx, HwndDesc(L.main), CtlDesc(L.photo), CtlDesc(L.list)
        , pp ? pp.x "," pp.y : "-", lp ? lp.x "," lp.y : "-", mx, my, GetKeyState("LButton")))
}

; -----------------------------------------------------------------------------
;  Helpers
; -----------------------------------------------------------------------------
SetDpi() => DllCall("SetThreadDpiAwarenessContext", "ptr", -4, "ptr")   ; physical pixels on every monitor

BtnNames(mask, prefix) {
    out := ""
    for name, bit in BTN
        if mask & bit
            out .= prefix name " "
    return out
}

HwndDesc(h) {
    if !h
        return "-"
    try return Format("0x{:X} '{}'", h, WinGetTitle(h))
    return Format("0x{:X}", h)
}

CtlDesc(h) {
    if !h
        return "-"
    try {
        WinGetPos &x, &y, &w, &h2, h
        return Format("0x{:X} [{}] {},{} {}x{}", h, WinGetClass(h), x, y, w, h2)
    }
    return Format("0x{:X}", h)
}

; Log lines are buffered and written every 100 ms, so a moment when the file
; is busy (another program reading it) never loses a line.
LogLine(msg) {
    static started := false
    if !C.HasProp("DebugLog") || !C.DebugLog
        return
    S.logBuf.Push(FormatTime(, "HH:mm:ss") "." Format("{:03}", A_MSec) " " msg)
    if !started {
        started := true
        SetTimer FlushLog, 100
    }
}

FlushLog() {
    static n := 0
    if !S.logBuf.Length
        return
    txt := ""
    for line in S.logBuf
        txt .= line "`n"
    try {
        FileAppend txt, LOG_PATH, "UTF-8"
        S.logBuf := []
    } catch
        return                       ; file busy, try again next time
    if ++n >= 300 {
        n := 0
        try if FileGetSize(LOG_PATH) > 3000000
            FileMove LOG_PATH, LOG_PATH ".old", 1
    }
}
