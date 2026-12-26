// Adds an echo to the soundboard sounds (and to what you hear in your headphones).
const NAME = "Echo (soundboard)";
const DESCRIPTION = "Adds an echo to soundboard sounds. Off until you tick Enable.";
const VERSION = "1.1";
const AUTHORS = ["bird guy.cs", "Claude"];

fn init() {
    this.enabled = false;
    this.mix = 0.35;
    this.fb = 0.4;
    this.fx = echo(250.0, this.fb, this.mix);
}

fn process_sounds(samples) {
    if !this.enabled { return samples; }
    this.fx.process(samples)
}

fn ui() {
    [
        #{ kind: "checkbox", id: "enabled", label: "Enable echo", value: this.enabled },
        #{ kind: "slider", id: "mix", label: "Echo level", min: 0.0, max: 1.0, value: this.mix },
        #{ kind: "slider", id: "fb", label: "Feedback", min: 0.0, max: 0.9, value: this.fb },
    ]
}

fn on_ui(id, value) {
    if id == "enabled" { this.enabled = value; }
    else if id == "mix" { this.mix = value; this.fx.set_mix(value); }
    else if id == "fb" { this.fb = value; this.fx.set_feedback(value); }
}
