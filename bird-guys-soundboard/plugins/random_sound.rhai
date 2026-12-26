// Adds a button that plays a random sound from the folder selected in the app
// (or from your favourites while the favourites list is shown).
const NAME = "Random Sound";
const DESCRIPTION = "A button (in the sidebar and here) that plays a random sound from the selected folder.";
const VERSION = "1.3";
const AUTHORS = ["bird guy.cs", "Claude"];

fn play_random() {
    let list = shown_sounds();
    if list.len() > 0 {
        play(list[random(list.len())]);
    } else if selected_folder() == "" {
        log("select a folder (or the favourites) first");
    } else {
        log("no sounds in " + selected_folder());
    }
}

fn ui() {
    [ #{ kind: "button", id: "random", label: "Play random sound" } ]
}

fn sidebar() {
    [ #{ kind: "button", id: "random", label: "Random" } ]
}

fn on_ui(id, value) {
    if id == "random" { play_random(); }
}

fn on_sound_started(name) {
    log("started: " + name);
}
