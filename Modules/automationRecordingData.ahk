; Shared recording codec and gesture boundaries. No GUI, hooks or input injection.
; Six-column legacy events remain valid. Optional seventh field is a hex-encoded
; native control anchor on a mouse-down event only. Eight-column events add
; an executable basename (or ? for unknown), with an empty anchor permitted.
UA_AR_Parse(raw, width, height) {
    if Type(raw) != "String" || StrLen(raw) > 2000000 || width < 1 || height < 1
        throw Error("Invalid recording data.")
    events := []
    for line in StrSplit(Trim(raw, Chr(13) Chr(10)), Chr(10), Chr(13)) {
        p := StrSplit(line, "|")
        if p.Length < 6 || p.Length > 8 || !RegExMatch(p[2], "^[kmbw]$")
            throw Error("Invalid recording event.")
        for i in [1,3,4,5,6] {
            if !RegExMatch(p[i], "^-?\d{1,9}$")
                throw Error("Invalid event value.")
            p[i] := Integer(p[i])
        }
        if p[1] < 0 || p[1] > 600000
            throw Error("Invalid event delay.")
        if p[2] = "k" {
            if p[3] < 1 || p[3] > 255 || p[4] < 0 || p[4] > 511 || !(p[5] = 0 || p[5] = 1)
                throw Error("Invalid key event.")
        } else {
            if p[3] < 0 || p[3] >= width || p[4] < 0 || p[4] >= height
                throw Error("Mouse point outside recording geometry.")
            if p[2] = "b" && (p[5] < 1 || p[5] > 5 || !(p[6] = 0 || p[6] = 1))
                throw Error("Invalid mouse button.")
            if p[2] = "w" && (!(p[5] = 0 || p[5] = 1) || p[6] = 0 || Abs(p[6]) > 12000)
                throw Error("Invalid scroll event.")
        }
        if p.Length >= 7 && p[7] != "" && (!(p[2] = "b" && p[6] = 1) || !RegExMatch(p[7], "^[0-9A-Fa-f]{2,4096}$") || Mod(StrLen(p[7]),2))
            throw Error("Invalid native control anchor.")
        if p.Length = 8 && !UA_AR_ValidApp(p[8])
            throw Error("Invalid application tag.")
        events.Push(p)
        if events.Length > 20000
            throw Error("Recording too large.")
    }
    if !events.Length
        throw Error("Recording is empty.")
    events[1][1] := 0
    return events
}

UA_AR_Identity(event) {
    return event[2] = "k" ? "k:" event[3] ":" event[4] : event[2] = "b" ? "b:" event[5] : ""
}

UA_AR_Down(event) => event[2] = "k" ? event[5] : event[6]

; Remove incomplete gestures without retaining unmatched presses or releases.
; Shared by pause boundaries and the final recorder export.
UA_AR_Balance(events) {
    pending := Map(), keep := Map(), buttonCount := 0
    for idx, event in events {
        identity := UA_AR_Identity(event)
        if identity = "" {
            if event[2] = "w" || (event[2] = "m" && buttonCount)
                keep[idx] := true
            continue
        }
        if UA_AR_Down(event) {
            if !pending.Has(identity) {
                pending[identity] := []
                if event[2] = "b"
                    buttonCount++
            }
            pending[identity].Push(idx)
        } else if pending.Has(identity) {
            for prior in pending[identity]
                keep[prior] := true
            keep[idx] := true
            pending.Delete(identity)
            if event[2] = "b"
                buttonCount--
        }
    }
    output := [], carried := 0, held := Map()
    for idx, event in events {
        carried += event[1]
        if !keep.Has(idx)
            continue
        ; Remove drag points whose original button-down was discarded.
        if event[2] = "m" && !held.Count
            continue
        if event[2] = "b" {
            if event[6]
                held[event[5]] := true
            else if held.Has(event[5])
                held.Delete(event[5])
        }
        copy := event.Clone()
        copy[1] := output.Length ? Min(600000, carried) : 0
        output.Push(copy), carried := 0
    }
    return output
}

UA_AR_Serialize(events) {
    result := ""
    for event in events {
        line := ""
        for field in event
            line .= (line = "" ? "" : "|") field
        result .= line Chr(10)
    }
    return result
}

; A group ends only when every key and mouse button has been released.
; This keeps chords, drags and modified clicks indivisible in the editor.
UA_AR_Groups(events) {
    groups := [], held := Map(), batch := []
    for event in events {
        batch.Push(event.Clone())
        identity := UA_AR_Identity(event)
        if identity != "" {
            if UA_AR_Down(event)
                held[identity] := true
            else if held.Has(identity)
                held.Delete(identity)
            else
                throw Error("Recording contains an unmatched release.")
        }
        if !held.Count {
            groups.Push(batch), batch := []
        }
    }
    if batch.Length
        throw Error("Recording contains an unfinished gesture.")
    return groups
}

UA_AR_Flatten(groups) {
    events := []
    for group in groups
        for event in group
            events.Push(event.Clone())
    if events.Length
        events[1][1] := 0
    return events
}


UA_AR_ValidApp(name) {
    return name = "?" || (StrLen(name) <= 260 && RegExMatch(name, 'i)^[^\\/:*?<>|"\r\n]+\.exe$'))
}

UA_AR_App(event) => event.Length >= 8 ? StrLower(event[8]) : "?"

UA_AR_GroupApps(group) {
    seen := Map(), names := []
    for event in group {
        app := UA_AR_App(event)
        if !seen.Has(app) {
            seen[app] := true
            names.Push(app)
        }
    }
    return names
}

UA_AR_GroupTypes(group) {
    kinds := Map(), hasMove := false, hasButton := false
    for event in group {
        if event[2] = "k"
            kinds["keyboard"] := true
        else if event[2] = "w"
            kinds["scroll"] := true
        else if event[2] = "m"
            hasMove := true
        else if event[2] = "b"
            hasButton := true
    }
    if hasButton
        kinds[hasMove ? "drag" : "click"] := true
    return kinds
}

UA_AR_FilterGroups(groups, excluded, allowed) {
    output := []
    for group in groups {
        keep := true
        for app in UA_AR_GroupApps(group)
            if excluded.Has(app) {
                keep := false
                break
            }
        if keep
            for kind in UA_AR_GroupTypes(group)
                if !allowed.Get(kind, true) {
                    keep := false
                    break
                }
        if keep
            output.Push(group)
    }
    return output
}

UA_AR_AllowedAll() => Map("keyboard", true, "click", true, "drag", true, "scroll", true)

UA_AR_ExcludeMap(raw) {
    result := Map()
    for name in StrSplit(raw, [",", ";", Chr(10), Chr(13)]) {
        name := StrLower(Trim(name))
        if name = ""
            continue
        if !UA_AR_ValidApp(name)
            throw Error("Use executable names, e.g. chrome.exe, notepad.exe.")
        result[name] := true
        if result.Count > 50
            throw Error("Maximum 50 excluded applications.")
    }
    return result
}


; Timing optimizer shared by temporary replay and the editor. Never changes
; input order, coordinates, anchors, application tags, or intra-gesture timing.
UA_AR_Optimize(groups, profile := "smart") {
    if !(profile = "original" || profile = "smart" || profile = "fast")
        throw Error("Unknown playback timing profile.")
    output := [], originalMs := 0, optimizedMs := 0, changed := 0
    previous := 0
    for group in groups {
        copy := []
        for event in group {
            copy.Push(event.Clone())
            originalMs += event[1]
        }
        if !output.Length
            copy[1][1] := 0
        else if profile != "original" {
            old := copy[1][1]
            cap := UA_AR_IdleCap(previous, group, profile)
            if cap && old > cap {
                copy[1][1] := cap
                changed++
            }
        }
        for event in copy
            optimizedMs += event[1]
        output.Push(copy)
        previous := group
    }
    return Map("groups", output, "originalMs", originalMs, "optimizedMs", optimizedMs, "changed", changed)
}

UA_AR_SimpleClick(group) {
    if group.Length != 2
        return false
    a := group[1], b := group[2]
    return a[2] = "b" && b[2] = "b" && a[6] = 1 && b[6] = 0 && a[5] = b[5]
        && Abs(a[3] - b[3]) <= 3 && Abs(a[4] - b[4]) <= 3
}

UA_AR_IdleCap(previous, current, profile) {
    before := UA_AR_GroupApps(previous), after := UA_AR_GroupApps(current)
    ; Known application transitions and mixed-application gestures may be
    ; waiting for another window. Do not shorten them in either profile.
    if before.Length != 1 || after.Length != 1 || before[1] != after[1]
        return 0
    known := before[1] != "?"
    ; A sufficiently separated click pair likely includes pointer travel.
    ; Never compress nearby clicks (could turn separate clicks into a double-click).
    if UA_AR_SimpleClick(previous) && UA_AR_SimpleClick(current) {
        dx := previous[2][3] - current[1][3], dy := previous[2][4] - current[1][4]
        if dx*dx + dy*dy >= 32*32 && (known || profile = "fast")
            return profile = "fast" ? 300 : 750
        return 0
    }
    ; Fast mode also trims long idle gaps before a click or ordinary key tap
    ; in the same known app, but not after chords, scrolling or a drag.
    if profile = "fast" && known && UA_AR_SimpleKey(previous) && (UA_AR_SimpleKey(current) || UA_AR_SimpleClick(current))
        return 650
    return 0
}

UA_AR_SimpleKey(group) {
    if group.Length != 2
        return false
    a := group[1], b := group[2]
    ; Restrict to printable letter/number keys, not Enter, Tab, modifiers,
    ; navigation or function keys that commonly cause application transitions.
    return a[2] = "k" && b[2] = "k" && a[5] = 1 && b[5] = 0 && a[3] = b[3] && a[4] = b[4]
        && ((a[3] >= 0x30 && a[3] <= 0x39) || (a[3] >= 0x41 && a[3] <= 0x5A))
}

UA_AR_TimingSummary(result) {
    return Format("{:.2f}s → {:.2f}s · {} shortened gaps", result["originalMs"]/1000, result["optimizedMs"]/1000, result["changed"])
}
