// VR soundboard: a sound pad on your wrist in VR. Point your other controller's laser at a key
// and pull the trigger: a tap plays the sound, holding it adds it to / removes it from the
// favourites. Bottom row = Prev / STOP / Next. Works with OpenXR runtimes that allow overlays (Monado,
// WiVRn, Envision) and with SteamVR (also a Quest through Steam Link / ALVR / Virtual Desktop);
// on SteamVR there is also a "Soundboard" tab in the dashboard (system / menu button).
// Nothing runs while no VR runtime is running, and none is ever started for you: the
// soundboard connects by itself when SteamVR, Monado or WiVRn starts.
const NAME = "VR (OpenXR / SteamVR)";
const DESCRIPTION = "Soundboard on your wrist in VR: point your other controller's laser at a key and pull the trigger. OpenXR overlays (Monado / WiVRn) or SteamVR (with a dashboard tab).";
const VERSION = "2.6";
const AUTHORS = ["bird guy.cs", "Claude"];
// needs the user's OK (bundled + unmodified = trusted, so allowed automatically)
const PERMISSIONS = ["vr"];

fn default_settings() {
    #{
        hand: "left",
        look_to_show: true,   // only show the wrist panel when you turn it towards you
        dashboard_only: false, // SteamVR: hide it in games, show it only with the dashboard open
        size_cm: 16.0,
        x_cm: 0.0,
        y_cm: 6.0,
        z_cm: 8.0,
        pitch: -45.0,
        yaw: 0.0,
        roll: 0.0,
    }
}

// how the keys look (the same options as the ScreenKey plugin)
fn default_style() {
    #{
        background: "#000000",
        border: "#3A3A3A",
        pressed: "#FFFFFF",
        roundness: 14.0,      // % of the key size
        border_width: 2.0,
        padding: 6.0,         // empty space around each key, pixels
        text_size: 100.0,     // %
        rainbow: true,        // each sound gets its own colour from the palette
        sound_color: "#1565C0",
        text_color: "#FFFFFF",
        playing_color: "#2ECC71",
        nav_color: "#37474F",
        stop_color: "#B71C1C",
        empty_color: "#101010",
        color_favs: true,     // favourite sounds use fav_color
        fav_color: "#F9A825",
        hold_ms: 600.0,       // hold a sound this long to (un)favourite it
    }
}

// saved values over the defaults (only keys the defaults have)
fn merged(defaults, saved) {
    let out = defaults;
    if type_of(saved) == "map" {
        for k in saved.keys() {
            if k in out { out[k] = saved[k]; }
        }
    }
    out
}

fn init() {
    let saved = store_get("settings", #{});
    this.s = merged(default_settings(), saved);
    // before 2.2 the colours were saved with the panel settings
    let st = store_get("style", ());
    this.style = merged(default_style(), if type_of(st) == "map" { st } else { saved });
    // per-sound overrides: file name -> #{ color, label }
    let c = store_get("custom", #{});
    this.custom = if type_of(c) == "map" { c } else { #{} };
    this.edit = 0;
    this.pick = false;
    this.down = ();           // the sound key held down: #{ surface, row, col, at, held }
    this.autostart = store_get("autostart", true);
    this.folder = store_get("folder", 0);
    this.view = "folder";   // or "favs"
    this.page = #{ hand: 0, dash: 0 };
    this.sounds = [];
    this.colors = ["#1565C0", "#6A1B9A", "#2E7D32", "#C62828", "#00838F", "#EF6C00", "#AD1457", "#4E342E"];

    vr_set_grid("hand", 4, 3);
    vr_set_grid("dash", 5, 6);
    this.apply();
    this.load_sounds();
    this.started = false;
}

// init() also runs for disabled plugins, so connect on the first tick (enabled plugins only).
// vr_start() connects only if SteamVR is already running; it never starts SteamVR or polls.
fn on_tick() {
    if !this.started {
        this.started = true;
        vr_set_autostart(this.autostart);
        vr_start();
    }
    // held long enough: (un)favourite instead of playing
    if type_of(this.down) == "map" && !this.down.held && now_ms() - this.down.at >= this.style.hold_ms {
        this.down.held = true;
        let path = this.sound_at(this.down.surface, this.down.row, this.down.col);
        if path != "" { toggle_favorite(path); }
    }
}

fn on_enable() {
    this.started = true;
    vr_set_autostart(this.autostart);
    vr_start();
}

fn on_disable() {
    vr_set_autostart(false);   // SteamVR should not launch the soundboard for a disabled plugin
    vr_stop();
}

// ---- helpers

fn apply() {
    let s = this.s;
    vr_hand(#{
        hand: s.hand, look_to_show: s.look_to_show, dashboard_only: s.dashboard_only, size_cm: s.size_cm,
        x_cm: s.x_cm, y_cm: s.y_cm, z_cm: s.z_cm,
        pitch: s.pitch, yaw: s.yaw, roll: s.roll,
    });
    let st = this.style;
    vr_style(#{ background: st.background, border: st.border, pressed_border: st.pressed,
                radius: st.roundness / 100.0, border_width: st.border_width, padding: st.padding,
                text_scale: st.text_size / 100.0 });
}

fn save() {
    store_set("settings", this.s);
    store_set("style", this.style);
    this.apply();
    this.redraw();
}

fn custom_for(path) {
    let name = file_name(path);
    if name in this.custom { this.custom[name] } else { #{} }
}

fn sound_label(path) {
    let c = this.custom_for(path);
    if "label" in c && c.label != "" { c.label } else { file_stem(path) }
}

fn sound_color(path, idx) {
    let c = this.custom_for(path);
    if "color" in c && c.color != "" { return c.color; }
    if this.style.color_favs && is_favorite(path) { return this.style.fav_color; }
    if this.style.rainbow { this.colors[idx % this.colors.len()] } else { this.style.sound_color }
}

fn set_custom(field, value) {
    if this.sounds.len() == 0 { return; }
    let name = file_name(this.sounds[this.edit]);
    let c = this.custom_for(this.sounds[this.edit]);
    c[field] = value;
    this.custom[name] = c;
    store_set("custom", this.custom);
    this.redraw();
}

fn load_sounds() {
    if this.view == "favs" {
        this.sounds = favorites();
    } else {
        let list = folders();
        if list.len() == 0 {
            this.sounds = [];
        } else {
            if this.folder >= list.len() || this.folder < 0 { this.folder = 0; }
            this.sounds = sounds(list[this.folder]);
        }
    }
    this.page = #{ hand: 0, dash: 0 };
    if this.edit >= this.sounds.len() { this.edit = 0; }
    this.redraw();
}

// what a key does: "prev", "next", "stop", "favs", "folder_prev", "folder_next" or "sound"
fn key_role(surface, r, c) {
    let rows = vr_rows(surface);
    if r != rows - 1 { return "sound"; }
    if surface == "hand" {
        return ["prev", "stop", "next"][c];
    }
    ["prev", "folder_prev", "stop", "favs", "folder_next", "next"][c]
}

fn per_page(surface) {
    (vr_rows(surface) - 1) * vr_cols(surface)
}

fn pages(surface) {
    let n = this.per_page(surface);
    let p = (this.sounds.len() + n - 1) / n;
    if p < 1 { 1 } else { p }
}

fn sound_index(surface, r, c) {
    this.page[surface] * this.per_page(surface) + r * vr_cols(surface) + c
}

fn sound_at(surface, r, c) {
    let idx = this.sound_index(surface, r, c);
    if idx < this.sounds.len() { this.sounds[idx] } else { "" }
}

fn redraw() {
    let s = this.style;
    let now_playing = playing();
    for surface in ["hand", "dash"] {
        let rows = vr_rows(surface);
        let cols = vr_cols(surface);
        for r in 0..rows {
            for c in 0..cols {
                let role = this.key_role(surface, r, c);
                if role == "sound" {
                    let path = this.sound_at(surface, r, c);
                    if path == "" {
                        vr_set_key(surface, r, c, "", s.empty_color, s.text_color);
                    } else {
                        let color = this.sound_color(path, this.sound_index(surface, r, c));
                        if now_playing.contains(file_name(path)) { color = s.playing_color; }
                        vr_set_key(surface, r, c, this.sound_label(path), color, s.text_color);
                    }
                } else if role == "stop" {
                    vr_set_key(surface, r, c, "STOP\n" + (this.page[surface] + 1) + "/" + this.pages(surface), s.stop_color, s.text_color);
                } else if role == "prev" {
                    vr_set_key(surface, r, c, "< Prev", s.nav_color, s.text_color);
                } else if role == "next" {
                    vr_set_key(surface, r, c, "Next >", s.nav_color, s.text_color);
                } else if role == "folder_prev" {
                    vr_set_key(surface, r, c, "< Folder", s.nav_color, s.text_color);
                } else if role == "folder_next" {
                    vr_set_key(surface, r, c, "Folder >", s.nav_color, s.text_color);
                } else if role == "favs" {
                    vr_set_key(surface, r, c, if this.view == "favs" { "All\nsounds" } else { "Favs" }, s.fav_color, "#000000");
                }
            }
        }
    }
}

fn change_folder(step) {
    let n = folders().len();
    if n == 0 { return; }
    this.view = "folder";
    this.folder = (this.folder + n + step) % n;
    store_set("folder", this.folder);
    this.load_sounds();
}

// ---- events

// sound keys: a tap plays (on release), a hold toggles the favourite (see on_tick);
// control keys act as soon as they are pressed
fn on_vr_key(surface, row, col, pressed) {
    let role = this.key_role(surface, row, col);
    if role == "sound" {
        if pressed {
            this.down = #{ surface: surface, row: row, col: col, at: now_ms(), held: false };
            return;
        }
        let d = this.down;
        this.down = ();
        if type_of(d) != "map" || d.held || d.surface != surface || d.row != row || d.col != col { return; }
        let path = this.sound_at(surface, row, col);
        if path == "" { return; }
        if this.pick {
            let i = this.sounds.index_of(path);   // choose it in "Customize a sound"
            if i >= 0 { this.edit = i; }
        } else {
            play(path);
        }
        return;
    }
    if !pressed { return; }
    if role == "stop" { stop_all(); return; }
    if role == "prev" || role == "next" {
        let p = this.pages(surface);
        let step = if role == "prev" { p - 1 } else { 1 };
        this.page[surface] = (this.page[surface] + step) % p;
        this.redraw();
        return;
    }
    if role == "folder_prev" { this.change_folder(-1); return; }
    if role == "folder_next" { this.change_folder(1); return; }
    if role == "favs" {
        this.view = if this.view == "favs" { "folder" } else { "favs" };
        this.load_sounds();
    }
}

fn on_vr_connected() { this.load_sounds(); }
fn on_sound_started(name) { this.redraw(); }
fn on_sound_stopped(name) { this.redraw(); }
fn on_favorites_changed() {
    if this.view == "favs" {
        this.sounds = favorites();
        for surface in ["hand", "dash"] {
            if this.page[surface] >= this.pages(surface) { this.page[surface] = this.pages(surface) - 1; }
        }
        if this.edit >= this.sounds.len() { this.edit = 0; }
    }
    this.redraw();
}

// ---- controls in the Plugins window

fn ui() {
    let s = this.s;
    let st = this.style;
    let list = folders();
    let folder_name = "(no folders)";
    if list.len() > 0 { folder_name = list[this.folder % list.len()]; }

    let w = [
        #{ kind: "label", text: "Status: " + vr_status() },
        #{ kind: "row", children: [
            #{ kind: "button", id: "connect", label: "Connect" },
            #{ kind: "button", id: "disconnect", label: "Disconnect" },
        ] },
        #{ kind: "checkbox", id: "autostart", label: "SteamVR starts the soundboard (set up on the first SteamVR connection)", value: this.autostart },
        #{ kind: "separator" },
        #{ kind: "label", text: "Sounds from: " + (if this.view == "favs" { "Favourites" } else { folder_name }) },
        #{ kind: "row", children: [
            #{ kind: "button", id: "prev_folder", label: "< Folder" },
            #{ kind: "button", id: "next_folder", label: "Folder >" },
            #{ kind: "button", id: "reload", label: "Reload sounds" },
            #{ kind: "button", id: "toggle_view", label: if this.view == "favs" { "Show folder" } else { "Show favourites" } },
        ] },
        #{ kind: "separator" },
        #{ kind: "heading", text: "Wrist panel" },
        #{ kind: "row", children: [
            #{ kind: "label", text: "On the " + s.hand + " hand" },
            #{ kind: "button", id: "swap_hand", label: "Switch hand" },
        ] },
        #{ kind: "checkbox", id: "dashboard_only", label: "SteamVR: hide it in games, only show it with the dashboard open",
            value: s.dashboard_only },
        #{ kind: "label", text: "In games the soundboard never takes your trigger: the game still gets it when you press a key. You can move \"Press a key\" to another button in SteamVR's controller bindings for the soundboard." },
        #{ kind: "checkbox", id: "look_to_show", label: "Only show it when I look at it", value: s.look_to_show },
        #{ kind: "slider", id: "size_cm", label: "Width (cm)", min: 6.0, max: 40.0, value: s.size_cm },
        #{ kind: "slider", id: "x_cm", label: "Left / right (cm)", min: -20.0, max: 20.0, value: s.x_cm },
        #{ kind: "slider", id: "y_cm", label: "Down / up (cm)", min: -20.0, max: 20.0, value: s.y_cm },
        #{ kind: "slider", id: "z_cm", label: "Forward / back (cm)", min: -20.0, max: 30.0, value: s.z_cm },
        #{ kind: "slider", id: "pitch", label: "Tilt", min: -180.0, max: 180.0, value: s.pitch },
        #{ kind: "slider", id: "yaw", label: "Turn", min: -180.0, max: 180.0, value: s.yaw },
        #{ kind: "slider", id: "roll", label: "Roll", min: -180.0, max: 180.0, value: s.roll },
        #{ kind: "button", id: "reset_panel", label: "Reset panel position" },
        #{ kind: "separator" },
        #{ kind: "heading", text: "Key look" },
        #{ kind: "slider", id: "padding", label: "Space around keys", min: 0.0, max: 40.0, value: st.padding },
        #{ kind: "slider", id: "roundness", label: "Roundness %", min: 0.0, max: 50.0, value: st.roundness },
        #{ kind: "slider", id: "border_width", label: "Border width", min: 0.0, max: 12.0, value: st.border_width },
        #{ kind: "slider", id: "text_size", label: "Text size %", min: 50.0, max: 200.0, value: st.text_size },
        #{ kind: "checkbox", id: "rainbow", label: "Give each sound its own colour", value: st.rainbow },
        #{ kind: "checkbox", id: "color_favs", label: "Show favourites in their own colour", value: st.color_favs },
        #{ kind: "row", children: [
            #{ kind: "color", id: "fav_color", label: "Favourites", value: st.fav_color },
        ] },
        #{ kind: "slider", id: "hold_ms", label: "Hold to favourite (ms)", min: 200.0, max: 2000.0, value: st.hold_ms },
        #{ kind: "row", children: [
            #{ kind: "color", id: "sound_color", label: "Sound keys", value: st.sound_color },
            #{ kind: "color", id: "playing_color", label: "Playing", value: st.playing_color },
            #{ kind: "color", id: "text_color", label: "Text", value: st.text_color },
        ] },
        #{ kind: "row", children: [
            #{ kind: "color", id: "nav_color", label: "Prev / Next", value: st.nav_color },
            #{ kind: "color", id: "stop_color", label: "Stop", value: st.stop_color },
            #{ kind: "color", id: "empty_color", label: "Empty keys", value: st.empty_color },
        ] },
        #{ kind: "row", children: [
            #{ kind: "color", id: "background", label: "Background", value: st.background },
            #{ kind: "color", id: "border", label: "Border", value: st.border },
            #{ kind: "color", id: "pressed", label: "Pressed border", value: st.pressed },
        ] },
        #{ kind: "button", id: "reset_style", label: "Reset look to defaults" },
        #{ kind: "separator" },
        #{ kind: "heading", text: "Customize a sound" },
    ];

    if this.sounds.len() == 0 {
        w.push(#{ kind: "label", text: "(no sounds in this folder)" });
        return w;
    }
    if this.edit >= this.sounds.len() { this.edit = 0; }
    let path = this.sounds[this.edit];
    let c = this.custom_for(path);
    let label = if "label" in c { c.label } else { "" };
    let color = this.sound_color(path, this.edit);

    w.push(#{ kind: "row", children: [
        #{ kind: "button", id: "edit_prev", label: "<" },
        #{ kind: "label", text: (this.edit + 1) + "/" + this.sounds.len() + ": " + file_name(path) },
        #{ kind: "button", id: "edit_next", label: ">" },
    ] });
    w.push(#{ kind: "checkbox", id: "pick", label: "Pick by pressing its key in VR (instead of playing)", value: this.pick });
    w.push(#{ kind: "text", id: "edit_label", label: "Label (blank = file name)", value: label });
    w.push(#{ kind: "row", children: [
        #{ kind: "color", id: "edit_color", label: "Colour", value: color },
        #{ kind: "button", id: "edit_reset", label: "Reset this sound" },
        #{ kind: "button", id: "edit_fav", label: if is_favorite(path) { "Unfavourite" } else { "Favourite" } },
    ] });
    w
}

fn on_ui(id, value) {
    if id == "connect" { vr_start(); return; }
    if id == "disconnect" { vr_stop(); return; }
    if id == "autostart" {
        this.autostart = value;
        store_set("autostart", value);
        vr_set_autostart(value);
        return;
    }
    if id == "prev_folder" { this.change_folder(-1); return; }
    if id == "next_folder" { this.change_folder(1); return; }
    if id == "reload" { this.load_sounds(); return; }
    if id == "toggle_view" {
        this.view = if this.view == "favs" { "folder" } else { "favs" };
        this.load_sounds();
        return;
    }
    if id == "swap_hand" {
        this.s.hand = if this.s.hand == "left" { "right" } else { "left" };
        this.save();
        return;
    }
    if id == "reset_panel" {
        this.s = default_settings();
        this.save();
        return;
    }
    if id == "reset_style" {
        this.style = default_style();
        this.save();
        return;
    }
    if id == "edit_prev" || id == "edit_next" {
        let n = this.sounds.len();
        if n > 0 {
            if id == "edit_next" { this.edit = (this.edit + 1) % n; } else { this.edit = (this.edit + n - 1) % n; }
        }
        return;
    }
    if id == "pick" { this.pick = value; return; }
    if id == "edit_label" { this.set_custom("label", value); return; }
    if id == "edit_color" { this.set_custom("color", value); return; }
    if id == "edit_fav" && this.sounds.len() > 0 {
        toggle_favorite(this.sounds[this.edit]);
        return;
    }
    if id == "edit_reset" && this.sounds.len() > 0 {
        this.custom.remove(file_name(this.sounds[this.edit]));
        store_set("custom", this.custom);
        this.redraw();
        return;
    }
    if id in this.style {
        this.style[id] = value;
        this.save();
        return;
    }
    if id in this.s {
        this.s[id] = value;
        this.save();
    }
}
