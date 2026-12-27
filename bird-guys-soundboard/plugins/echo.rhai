// Echo and room reverb for the soundboard sounds, your microphone, or both. Each has its own full set
// of controls, the same ones as Audacity's Reverb and Echo effects.
// The app runs the audio work itself (chain + set_effect); this script only holds the knobs.
const NAME = "Echo";
const DESCRIPTION = "Puts soundboard sounds, your mic, or both in a room: room size, reverberance, damping, tone, wet / dry, echo delay and presets, like Audacity. Separate settings for each. Off until you switch one on.";
const VERSION = "2.0";
const AUTHORS = ["bird guy.cs", "Claude"];

// ---------------------------------------------------------------- presets
// Each starts from the defaults and changes only what it lists. -60 dB = off.
fn presets() {
    #{
        "Small bright room": #{ room_size: 30.0, reverberance: 50.0, damping: 50.0, tone_low: 50.0, tone_high: 100.0 },
        "Small dark room": #{ room_size: 30.0, reverberance: 50.0, damping: 50.0, tone_low: 100.0, tone_high: 0.0 },
        "Medium room": #{ room_size: 75.0, reverberance: 40.0, damping: 50.0, tone_high: 70.0, width: 70.0 },
        "Large room": #{ room_size: 85.0, reverberance: 40.0, damping: 50.0, tone_high: 80.0, wet_db: 0.0, dry_db: -6.0, width: 90.0 },
        "Bathroom": #{ room_size: 16.0, pre_delay: 8.0, reverberance: 80.0, damping: 0.0, tone_low: 0.0, tone_high: 100.0, wet_db: -6.0, dry_db: 0.0 },
        "Church hall": #{ room_size: 90.0, pre_delay: 32.0, reverberance: 60.0, damping: 50.0, tone_high: 50.0, wet_db: 0.0, dry_db: -12.0 },
        "Cathedral": #{ room_size: 90.0, pre_delay: 16.0, reverberance: 90.0, damping: 50.0, tone_high: 0.0, wet_db: 0.0, dry_db: -20.0 },
        "Slapback": #{ wet_db: -60.0, dry_db: 0.0, delay: 0.12, decay: 0.3 },
        "Echo": #{ wet_db: -60.0, dry_db: 0.0, delay: 0.35, decay: 0.5 },
        "Canyon": #{ room_size: 100.0, pre_delay: 60.0, reverberance: 70.0, wet_db: -8.0, dry_db: 0.0, delay: 0.6, decay: 0.5 },
    }
}

fn preset_order() {
    ["Small bright room", "Small dark room", "Medium room", "Large room", "Bathroom",
     "Church hall", "Cathedral", "Slapback", "Echo", "Canyon"]
}

// ---------------------------------------------------------------- one side (sounds / mic)

// which effect in the chain has this knob
fn block_of(knob) { if knob == "delay" || knob == "decay" { "echo" } else { "reverb" } }

fn preset_params(name) {
    let p = fx_blocks().reverb;
    p.delay = 0.25;
    p.decay = 0.0;
    let changes = presets()[name];
    for k in changes.keys() { p[k] = changes[k]; }
    p
}

fn load_side(name) {
    let side = #{
        on: store_get(name + "_on", false),
        preset: store_get(name + "_preset", "Medium room"),
        p: preset_params("Medium room"),
        dirty: false,
    };
    let saved = store_get(name + "_room", #{});
    for k in saved.keys() {
        if k in side.p { side.p[k] = saved[k].to_float(); }
    }
    side.fx = chain([#{ fx: "echo" }, #{ fx: "reverb" }, #{ fx: "limiter" }]);
    side.fx.load_knobs(side.p);
    side
}

fn save_side(name, side) {
    store_set(name + "_on", side.on);
    store_set(name + "_preset", side.preset);
    store_set(name + "_room", side.p);
}

// `this` is one side, `name` which
fn change(name, key, value) {
    if key == "on" {
        this.on = value;
        this.fx.reset(); // start silent, not with the end of an old echo
        if value { set_effect(name, this.fx); } else { set_effect(name, ()); }
    } else if key.starts_with("preset:") {
        let preset = key.sub_string(7);
        if !(preset in presets()) { return; }
        this.p = preset_params(preset);
        this.fx.load_knobs(this.p);
        this.preset = preset;
    } else if key in this.p {
        this.p[key] = value;
        this.fx.set(block_of(key), key, value);
        this.preset = "Custom";
    } else { return; }
    this.dirty = true;
}

// `this` is a chain: give it all of a side's knobs
fn load_knobs(p) {
    for k in p.keys() { this.set(block_of(k), k, p[k]); }
}

// ---------------------------------------------------------------- controls

fn controls(name, title, side) {
    let w = [#{ kind: "checkbox", id: name + "/on", label: title, value: side.on }];
    if !side.on { return w; }
    w.push(#{ kind: "heading", text: "Presets   (now: " + side.preset + ")" });
    let row = [];
    for n in preset_order() { row.push(#{ kind: "button", id: name + "/preset:" + n, label: n }); }
    w.push(#{ kind: "row", children: row });

    let p = side.p;
    let slider = |id, label, min, max| #{ kind: "slider", id: name + "/" + id, label: label, min: min, max: max, value: p[id] };
    w += [
        #{ kind: "heading", text: "Room" },
        slider.call("room_size", "Room size (%)", 0.0, 100.0),
        slider.call("pre_delay", "Pre-delay (ms)", 0.0, 200.0),
        slider.call("reverberance", "Reverberance (%)", 0.0, 100.0),
        slider.call("damping", "Damping (%)", 0.0, 100.0),
        slider.call("tone_low", "Tone low (%)", 0.0, 100.0),
        slider.call("tone_high", "Tone high (%)", 0.0, 100.0),
        slider.call("wet_db", "Wet gain (dB, -60 = off)", -60.0, 10.0),
        slider.call("dry_db", "Dry gain (dB, -60 = off)", -60.0, 10.0),
        slider.call("width", "Stereo width (%)", 0.0, 100.0),
        #{ kind: "heading", text: "Repeating echo" },
        slider.call("delay", "Delay time (seconds)", 0.01, 2.0),
        slider.call("decay", "Decay factor (0 = off)", 0.0, 0.95),
    ];
    w
}

fn ui() {
    controls("sounds", "Echo on soundboard sounds", this.sounds)
        + [#{ kind: "separator" }]
        + controls("mic", "Echo on my mic", this.mic)
}

// ---------------------------------------------------------------- events

fn init() {
    this.sounds = load_side("sounds");
    this.mic = load_side("mic");
    if this.sounds.on { set_effect("sounds", this.sounds.fx); }
    if this.mic.on { set_effect("mic", this.mic.fx); }
}

fn on_ui(id, value) {
    if id.starts_with("sounds/") { this.sounds.change("sounds", id.sub_string(7), value); }
    else if id.starts_with("mic/") { this.mic.change("mic", id.sub_string(4), value); }
}

// saved here, not on every step of a slider
fn on_tick() {
    if this.sounds.dirty { this.sounds.dirty = false; save_side("sounds", this.sounds); }
    if this.mic.dirty { this.mic.dirty = false; save_side("mic", this.mic); }
}

fn on_shutdown(reason) {
    if this.sounds.dirty { save_side("sounds", this.sounds); }
    if this.mic.dirty { save_side("mic", this.mic); }
}
