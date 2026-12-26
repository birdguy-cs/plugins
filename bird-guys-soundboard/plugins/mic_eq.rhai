// Mic EQ: full control over how your microphone sounds. It gets your mic after noise suppression
// and the noise gate, so it can add back as much noise, crunch or bass as you like.
// All the audio work runs natively (voice_fx); this script only holds the knobs.
const NAME = "Mic EQ";
const DESCRIPTION = "Shape your mic: 5-band EQ, filters, compressor, distortion, bit crusher, pitch, robot, hiss / hum / crackle, dropouts and presets. Off until you tick Enable.";
const VERSION = "2.0";
const AUTHORS = ["bird guy.cs", "Claude"];

// ---------------------------------------------------------------- presets
// Each preset starts from flat (every knob at its default) and changes only what it lists.
fn presets() {
    #{
        "Flat (off)": #{},
        "Clean": #{ highpass_hz: 80.0, low_mid_db: -2.0, presence_db: 3.0, comp_threshold_db: -22.0, comp_ratio: 3.0, output_db: 2.0 },
        "Broadcast": #{ highpass_hz: 70.0, bass_db: 4.0, bass_hz: 120.0, low_mid_db: -3.0, presence_db: 4.0, treble_db: 3.0, comp_threshold_db: -28.0, comp_ratio: 5.0, output_db: 5.0 },
        "Bass boosted": #{ input_db: 6.0, bass_db: 24.0, bass_hz: 90.0, low_mid_db: 6.0, drive_db: 10.0, limiter: 0.0, output_db: 4.0 },
        "Blown out": #{ input_db: 18.0, bass_db: 12.0, drive_db: 40.0, dist_type: 1.0, presence_db: 6.0, limiter: 0.0, output_db: 6.0 },
        "Telephone": #{ highpass_hz: 400.0, lowpass_hz: 3400.0, mid_db: 6.0, bits: 10.0, downsample: 6.0, drive_db: 6.0, hiss_db: -52.0 },
        "Walkie-talkie": #{ highpass_hz: 600.0, lowpass_hz: 2800.0, mid_db: 6.0, drive_db: 22.0, dist_type: 1.0, comp_threshold_db: -30.0, comp_ratio: 8.0, hiss_db: -36.0, crackle: 0.3, output_db: -2.0 },
        "Bad mic": #{ highpass_hz: 250.0, lowpass_hz: 5000.0, low_mid_db: 6.0, presence_db: -6.0, bits: 8.0, downsample: 3.0, hiss_db: -40.0, hum: 0.12, crackle: 0.25, dropouts: 0.35 },
        "Noisy": #{ hiss_db: -30.0, hum: 0.3, crackle: 0.5 },
        "Megaphone": #{ highpass_hz: 700.0, lowpass_hz: 4500.0, mid_db: 9.0, mid_hz: 1500.0, drive_db: 20.0, comp_threshold_db: -25.0, comp_ratio: 6.0 },
        "Muffled": #{ lowpass_hz: 600.0, bass_db: 6.0, treble_db: -12.0 },
        "Robot": #{ ring_hz: 50.0, ring_mix: 1.0, pitch: -2.0, bits: 12.0, presence_db: 4.0 },
        "Chipmunk": #{ pitch: 8.0, presence_db: 2.0 },
        "Deep voice": #{ pitch: -6.0, bass_db: 5.0, treble_db: -3.0 },
    }
}

fn preset_order() {
    ["Flat (off)", "Clean", "Broadcast", "Bass boosted", "Blown out", "Telephone", "Walkie-talkie",
     "Bad mic", "Noisy", "Megaphone", "Muffled", "Robot", "Chipmunk", "Deep voice"]
}

fn dist_names() { ["Soft", "Hard", "Broken", "Fuzz"] }

// ---------------------------------------------------------------- helpers

fn build_fx(p) {
    let fx = voice_fx();
    for k in p.keys() { fx.set(k, p[k]); }
    fx
}

fn num(v) {
    if type_of(v) == "bool" { if v { 1.0 } else { 0.0 } }
    else if type_of(v) == "i64" { v.to_float() }
    else { v }
}

fn slider(p, id, label, min, max) {
    #{ kind: "slider", id: id, label: label, min: min, max: max, value: p[id] }
}

// ---------------------------------------------------------------- events

fn init() {
    this.enabled = store_get("enabled", false);
    this.monitor = store_get("monitor", false);
    this.show_freqs = store_get("show_freqs", false);
    this.preset = store_get("preset", "Flat (off)");
    this.p = voice_fx_params();
    let saved = store_get("settings", #{});
    for k in saved.keys() {
        if k in this.p { this.p[k] = num(saved[k]); }
    }
    this.fx = build_fx(this.p);
    this.dirty = false;
    set_mic_monitor(this.enabled && this.monitor);
}

fn process_mic(samples) {
    if !this.enabled { return samples; }
    this.fx.process(samples)
}

fn on_tick() {
    if this.dirty {
        this.dirty = false;
        store_set("settings", this.p);
        store_set("preset", this.preset);
    }
}

fn on_enable() { set_mic_monitor(this.enabled && this.monitor); }
fn on_disable() { set_mic_monitor(false); }
fn on_shutdown(reason) {
    set_mic_monitor(false);
    store_set("settings", this.p);
    store_set("preset", this.preset);
}

fn ui() {
    let p = this.p;
    let w = [
        #{ kind: "checkbox", id: "enabled", label: "Enable mic effects", value: this.enabled },
        #{ kind: "checkbox", id: "monitor", label: "Hear my mic in the headphone monitor (to tune it; use headphones)", value: this.monitor },
        #{ kind: "label", text: "Your mic reaches this after noise suppression and the noise gate." },
        #{ kind: "separator" },
        #{ kind: "heading", text: "Presets   (now: " + this.preset + ")" },
    ];
    let row = [];
    for name in preset_order() {
        row.push(#{ kind: "button", id: "preset:" + name, label: name });
        if row.len() == 5 { w.push(#{ kind: "row", children: row }); row = []; }
    }
    if row.len() > 0 { w.push(#{ kind: "row", children: row }); }

    w += [
        #{ kind: "separator" },
        #{ kind: "heading", text: "Level" },
        slider(p, "input_db", "Input gain (dB)", -24.0, 24.0),
        slider(p, "output_db", "Output gain (dB)", -24.0, 24.0),
        slider(p, "mix", "Effect amount (0 = dry, 1 = full)", 0.0, 1.0),
        #{ kind: "checkbox", id: "limiter", label: "Safety limiter (rounds off peaks; turn off for real clipping)", value: p.limiter >= 0.5 },

        #{ kind: "separator" },
        #{ kind: "heading", text: "EQ" },
        slider(p, "bass_db", "Bass (dB)", -24.0, 24.0),
        slider(p, "low_mid_db", "Low mids / boxiness (dB)", -24.0, 24.0),
        slider(p, "mid_db", "Mids / nasal (dB)", -24.0, 24.0),
        slider(p, "presence_db", "Presence / clarity (dB)", -24.0, 24.0),
        slider(p, "treble_db", "Treble / air (dB)", -24.0, 24.0),
        #{ kind: "checkbox", id: "show_freqs", label: "Adjust band frequencies", value: this.show_freqs },
    ];
    if this.show_freqs {
        w += [
            slider(p, "bass_hz", "Bass at (Hz)", 30.0, 400.0),
            slider(p, "low_mid_hz", "Low mids at (Hz)", 150.0, 1000.0),
            slider(p, "mid_hz", "Mids at (Hz)", 500.0, 3000.0),
            slider(p, "presence_hz", "Presence at (Hz)", 1500.0, 8000.0),
            slider(p, "treble_hz", "Treble from (Hz)", 3000.0, 16000.0),
        ];
    }
    w += [
        slider(p, "highpass_hz", "Cut lows below (Hz, 0 = off)", 0.0, 2000.0),
        slider(p, "lowpass_hz", "Cut highs above (Hz, 20000 = off)", 300.0, 20000.0),

        #{ kind: "separator" },
        #{ kind: "heading", text: "Compressor" },
        slider(p, "comp_threshold_db", "Threshold (dB, 0 = off)", -60.0, 0.0),
        slider(p, "comp_ratio", "Ratio", 1.0, 20.0),

        #{ kind: "separator" },
        #{ kind: "heading", text: "Distortion and lo-fi" },
        slider(p, "drive_db", "Drive (dB)", 0.0, 48.0),
    ];
    let names = dist_names();
    let drow = [#{ kind: "label", text: "Type: " + names[p.dist_type.to_int()] }];
    for i in 0..names.len() { drow.push(#{ kind: "button", id: "dist:" + i, label: names[i] }); }
    w.push(#{ kind: "row", children: drow });
    w += [
        slider(p, "bits", "Bit depth (16 = clean)", 1.0, 16.0),
        slider(p, "downsample", "Sample-rate reduction (1 = off)", 1.0, 40.0),

        #{ kind: "separator" },
        #{ kind: "heading", text: "Noise" },
        slider(p, "hiss_db", "Hiss (dB, -90 = off)", -90.0, -10.0),
        slider(p, "hum", "Mains hum / buzz", 0.0, 1.0),
        slider(p, "hum_hz", "Hum pitch (Hz; 50 EU, 60 US)", 40.0, 120.0),
        slider(p, "crackle", "Crackle / pops", 0.0, 1.0),
        slider(p, "dropouts", "Bad connection (dropouts)", 0.0, 1.0),

        #{ kind: "separator" },
        #{ kind: "heading", text: "Voice" },
        slider(p, "pitch", "Pitch (semitones)", -12.0, 12.0),
        slider(p, "ring_hz", "Robot / ring mod (Hz)", 0.0, 1000.0),
        slider(p, "ring_mix", "Robot amount", 0.0, 1.0),
    ];
    w
}

fn on_ui(id, value) {
    if id == "enabled" {
        this.enabled = value;
        store_set("enabled", value);
        this.fx.reset();
        set_mic_monitor(this.enabled && this.monitor);
    } else if id == "monitor" {
        this.monitor = value;
        store_set("monitor", value);
        set_mic_monitor(this.enabled && this.monitor);
    } else if id == "show_freqs" {
        this.show_freqs = value;
        store_set("show_freqs", value);
    } else if id.starts_with("preset:") {
        let name = id.sub_string(7);
        let all = presets();
        if name in all {
            let p = voice_fx_params();
            let changes = all[name];
            for k in changes.keys() { p[k] = changes[k]; }
            this.p = p;
            this.fx = build_fx(p);
            this.preset = name;
            this.dirty = true;
        }
    } else if id.starts_with("dist:") {
        this.p.dist_type = parse_int(id.sub_string(5)).to_float();
        this.fx.set("dist_type", this.p.dist_type);
        this.preset = "Custom";
        this.dirty = true;
    } else if id in this.p {
        let v = num(value);
        this.p[id] = v;
        this.fx.set(id, v);
        this.preset = "Custom";
        this.dirty = true;
    }
}
