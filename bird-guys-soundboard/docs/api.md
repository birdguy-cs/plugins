# Bird Guy's Soundboard plugins

A plugin is one `.rhai` script in the soundboard's plugins folder ([Rhai](https://rhai.rs) language).
Open **Plugins** in the app to enable / disable them, see errors, use their controls, and reload
after editing a file. Restarting is not needed.

Every plugin keeps its own state in the `this` map; it persists between calls:

```rhai
fn init() { this.count = 0; }
```

## Metadata

```rhai
const NAME = "My plugin";
const DESCRIPTION = "What it does";
const VERSION = "1.0";
const AUTHORS = ["Your Name"];          // required: a plugin that doesn't say who wrote it is not loaded
const PERMISSIONS = ["serial:2341:0043"]; // only if it needs something outside the soundboard (below)
```

## Sandbox and permissions

A plugin only sees the functions listed here. It can't open files, start programs, use the
network or load other scripts, and a script that runs too long is stopped. Without asking, it can
run its controls, keep its own settings, play / stop sounds, run audio effects, draw on canvases,
and read the clock and whether the computer is locked.

Anything outside the soundboard needs a permission. List it in `PERMISSIONS`; the user is asked
in the Plugins window (with what it lets the plugin do) and can take it back later. Until then the
functions that need it fail with an error saying so. Ask for as little as you can: a user is more
likely to allow `"serial:VID:PID"` than `"serial"`.

| permission | lets the plugin |
|---|---|
| `"serial:VID:PID"` | use the serial port of one kind of USB device (hex ids, e.g. `"serial:1d6b:0104"`) |
| `"serial"` | use any serial port |
| `"wallpaper"` | get the lock screen picture / wallpaper (`wallpaper()`) |
| `"vr"` | the `vr_*` functions |
| `"folders"` | `add_folder(path)`: add a folder to the sound list |
| `"internet:<site>"` | web requests to that site and its subdomains, e.g. `"internet:api.example.com"` |
| `"internet"` | web requests to any public site (never this computer or the local network) |

`has_permission(p)` tells you whether it was allowed; `on_permissions_changed()` is called when
the user answers. Plugins that come with the soundboard, unchanged, are trusted (allowed what they
ask for). A changed copy is not: it asks like any other plugin. Files: a plugin can only read
a picture the user picked for it in a `"file"` widget (`load_image(path)`).

A new plugin that wasn't installed with Get Plugins doesn't run at all until the user has seen a warning naming its
`AUTHORS` and chosen "Enable it" (its `NAME` / `AUTHORS` / `PERMISSIONS` are read from the file
without running it, so keep those as plain `const` values). The approval is for that exact file:
if it changes, the user is warned again and the new version has to ask again for every
permission.

## Limits (a broken plugin can't take the soundboard down)

- Each plugin runs in its own process, locked down by the operating system (no files, network
  or programs; its card shows what it got). Everything it does outside goes through the app.
- Each call has a time budget and is stopped past it: 1 s (events, `on_tick`, `on_ui`,
  `on_shutdown`), 150 ms for `ui()` / `sidebar()`, 4 ms for `process_mic` / `process_sounds` (the
  audio goes on unchanged if a plugin is slower). Do big jobs in pieces across ticks. A plugin
  process that stops answering for 8 s is ended.
- A crash inside a call, or 20 errors within 10 s, switches the plugin off (the error shows in
  its card; switching it back on or reloading tries again). An audio effect that fails is switched
  off at once.
- At most 5000 queued events per plugin (the oldest are dropped) and 500 queued commands
  (`play`, volumes...) for all plugins; strings 64 KB, arrays / BLOBs 4 M items, canvases 512 MB
  for all plugins together, saved settings 1 MB, 16 MB waiting to be written per serial port.
  Drawing is clipped to the canvas, text is at most 1000 px and 2000 characters.
- No `eval` and no `import`: the code that runs is the code in the file.

## Events (all optional)

| function | called when |
|---|---|
| `init()` | the plugin is loaded / reloaded |
| `on_shutdown(reason)` | it is about to stop: `"disabled"` (switched off), `"reload"` or `"app_exit"` (the app is closing: Quit, Ctrl-C, log-out / shutdown). Say goodbye to your device here: what you `serial_write` still goes out (the app waits up to 1.5 s) before its ports close |
| `on_sound_started(name)` | a sound starts playing (`name` = file name) |
| `on_favorites_changed()` | a sound was added to / removed from the favourites (by the app or a plugin) |
| `on_sound_stopped(name)` | a sound finishes or is stopped |
| `on_capture_started()` / `on_capture_stopped()` | mic capture starts / stops |
| `on_output_started()` / `on_output_stopped()` | the output starts / stops |

## Audio effects (all optional)

```rhai
fn process_mic(samples)    { samples }   // your microphone (after noise suppression + gate)
fn process_sounds(samples) { samples }   // the soundboard sounds (also what you hear in headphones)
```

`samples` is an array of floats, interleaved stereo (L, R, L, R, ...), 48 kHz, range -1.0 to 1.0,
960 frames (1920 values) per call. **Return an array of the same length.** Plugins run in the
order of their file names. If a plugin errors, its effects are switched off until you re-enable it.

Built-in DSP helpers (fast, native):

| | |
|---|---|
| `lowpass(freq, q)`, `highpass(freq, q)`, `bandpass(freq, q)`, `notch(freq, q)` | make a filter |
| `peak(freq, q, gain_db)`, `lowshelf(freq, gain_db)`, `highshelf(freq, gain_db)` | make an EQ band |
| `filter.process(samples)` | run a filter / EQ band, returns the new samples |
| `echo(ms, feedback, mix)` | make an echo; `.process(samples)`, `.set_mix(x)`, `.set_feedback(x)` |
| `gain(samples, g)` | multiply by `g` |
| `soft_clip(samples, drive)` | tanh soft clipper |
| `sample_rate()` | 48000 |

| `voice_fx()` | a whole voice effects chain (below) |
| `chain([...])` | your own effect from building blocks (below) |

### Building an effect: `chain([...])`

List the effects you want in order. The app runs the whole chain natively, in stereo:

```rhai
fn init() {
    this.fx = chain([
        #{ fx: "filter", name: "cut", kind: "highpass", freq: 300.0 },
        #{ fx: "echo", delay: 0.3, decay: 0.5 },
        #{ fx: "reverb", room_size: 90.0, wet_db: -6.0 },
        #{ fx: "limiter" },
    ]);
    set_effect("mic", this.fx);   // or "sounds"; set_effect("mic", ()) takes it off again
}
fn on_ui(id, value) { this.fx.set("echo", "decay", value); }   // while it plays
```

With `set_effect` the app runs the chain by itself, so it never waits for your script (a
`process_mic` / `process_sounds` call is skipped while the script is busy, e.g. drawing its
controls). This is the best way to do effects. To mix a chain with your own code, call
`fx.process(samples)` in `process_mic` / `process_sounds` instead; if you use both, the
`set_effect` chain runs first.

`fx.set(name, knob, value)` changes a knob, `fx.get(name, knob)` reads it, `fx.reset()` silences
echoes and tails, and `fx_blocks()` is a map of every effect with its knobs and defaults. An effect's
`name` is its `fx` unless you give one. Numbers out of range are limited; a wrong name is an error.
A copy of a chain is the same chain: make a second `chain` for a second sound.

Every effect also has `on` (true / false) and `mix` (0 = original, 1 = only the effect).

| `fx` | knobs |
|---|---|
| `gain` | `db` (-60 = silent .. 40), `pan` (-1 left .. 1 right) |
| `filter` | `kind` (`lowpass`, `highpass`, `bandpass`, `notch`, `peak`, `lowshelf`, `highshelf`), `freq` (Hz), `q`, `gain_db` (peak / shelves) |
| `echo` | `delay` (seconds, up to 5), `decay` (0 .. 0.95), `ping_pong` (`off`, `on`) |
| `reverb` | `room_size`, `reverberance`, `damping`, `tone_low`, `tone_high`, `width` (0 .. 100), `pre_delay` (ms, up to 200), `wet_db`, `dry_db` (-60 = off .. 10): the controls of Audacity's Reverb |
| `wobble` | `delay_ms`, `depth_ms`, `rate_hz`, `feedback`: vibrato; with `mix: 0.5` a chorus, or a flanger with a short delay and feedback |
| `tremolo` | `kind` (`volume`, `ring` = robot, `pan`), `rate_hz`, `depth` (0 .. 1) |
| `pitch` | `semitones` (-24 .. 24) |
| `compressor` | `threshold_db`, `ratio`, `attack_ms`, `release_ms`, `makeup_db` |
| `gate` | `threshold_db`, `attack_ms`, `release_ms` |
| `distort` | `kind` (`soft`, `hard`, `broken`, `fuzz`), `drive_db`, `output_db` |
| `crush` | `bits`, `downsample` |
| `width` | `width` (0 mono, 1 unchanged, 2 extra wide) |
| `limiter` | `ceiling_db` |
| `parallel` | `chains: [[...], [...]]`: each gets the same input, and their outputs are added up |

At most 64 effects per chain.

`voice_fx()` runs a full chain natively: input gain -> pitch -> 5-band EQ -> compressor ->
distortion -> bit crusher / sample-rate reducer -> ring modulator -> hiss / crackle / hum ->
high / low pass -> dropouts -> output gain -> dry / wet -> limiter. Its output is mono (on both
channels). `fx.set(name, value)` changes a knob (false if there is no such knob), `fx.get(name)`
reads it, `fx.process(samples)` runs it, `fx.reset()` clears its audio state, and
`voice_fx_params()` is a map of every knob name with its default (all defaults = no change):

| knob | |
|---|---|
| `input_db`, `output_db` | gain in dB |
| `pitch` | semitones, -24 .. 24 |
| `bass_db` / `bass_hz`, `treble_db` / `treble_hz` | low / high shelf |
| `low_mid_db` / `low_mid_hz`, `mid_db` / `mid_hz`, `presence_db` / `presence_hz` | peaking bands |
| `highpass_hz` (0 = off), `lowpass_hz` (20000 = off) | 12 dB/oct x2 filters |
| `comp_threshold_db` (0 = off), `comp_ratio` | compressor |
| `drive_db`, `dist_type` (0 soft, 1 hard, 2 broken, 3 fuzz) | distortion |
| `bits` (16 = off), `downsample` (1 = off) | lo-fi |
| `ring_hz`, `ring_mix` | ring modulator (robot voice) |
| `hiss_db` (-90 = off), `hum` / `hum_hz`, `crackle`, `dropouts` | added noise / bad connection |
| `mix` (0 dry .. 1 wet), `limiter` (1 on, 0 off) | output |

Create filters in `init()` and keep them in `this`, since they hold state:
`this.hp = highpass(90.0, 0.707);` then `this.hp.process(samples)`.

## Controlling the soundboard

| function | |
|---|---|
| `play(path)` | play a sound: one of the files in your sound folders, or a favourite (anything else is refused) |
| `stop_all()` / `stop(name)` | stop sounds |
| `set_volume(pct)` / `get_volume()` | master volume, 0-100 |
| `set_monitor_volume(pct)` | headphone volume, 0-100 |
| `set_capture_volume(pct)` | mic volume, 0-100 |
| `set_mic_monitor(on)` | also play your own mic (after noise suppression and effects) in the headphone monitor |
| `playing()` | array of the names currently playing |
| `folders()` | array of your sound folders |
| `sounds(folder)` | array of sound file paths in a folder, newest first |
| `favorites()` | array of favourite sound paths (most recently added first) |
| `shown_sounds()` | the sounds in the app's "Available Sounds" list right now (the selected folder, or the favourites) |
| `selected_folder()` | the folder selected in the app, `""` if none |
| `is_favorite(path)` | true if the sound is a favourite |
| `set_favorite(path, on)` | add (`true`, only your own sounds) or remove (`false`) a favourite |
| `toggle_favorite(path)` | flips it; returns `true` if it is now a favourite |
| `add_folder(path)` | add a sound folder (needs `"folders"`) |
| `random(n)` | random integer 0 .. n-1 |
| `now_ms()` | milliseconds since 1970 |
| `log(text)` / `print(text)` | write to the plugin log |

## Persistent settings

`store_get(key, default)` and `store_set(key, value)` save bool / int / float / string values (and arrays / maps of them) for
this plugin (in `<plugin>.state.json` next to the script), so settings survive restarts.

## Timer and enable / disable

`on_tick()` is called about twice a second; `set_tick_ms(ms)` changes that (16 - 60000 ms).
Plugins run on their own thread, so they keep running while the window is hidden.
`on_enable()` / `on_disable()` are called when the user flips the plugin's switch (its serial
ports are closed when it is switched off or reloaded).

## The computer

| function | |
|---|---|
| `session_locked()` | the computer's session is locked (Linux, Windows, macOS). Events: `on_session_locked()` / `on_session_unlocked()` |
| `local_time()` | `#{ year, month, day, weekday (0 = Sunday), hour, minute, second }` |
| `clock_settings()` | how the computer's clock is set: `#{ h24, seconds }` (bools, `()` if unknown) |
| `wallpaper()` | the lock screen picture (or wallpaper) as a canvas, `()` if none. Needs `"wallpaper"` |
| `load_image(path)` | a picture the user picked in a `"file"` widget, as a canvas |

## Serial ports (`"serial"` / `"serial:VID:PID"`)

| function | |
|---|---|
| `serial_ports()` | the ports this plugin may open: maps with `name`, `usb`, `vid`, `pid`, `manufacturer`, `product`, `serial_number` |
| `serial_open(name)` / `serial_open(name, baud)` | open (115200 by default); returns a handle. Throws if not allowed / busy |
| `serial_write(h, blob)` / `serial_write(h, text)` | queue bytes; returns at once |
| `serial_pending(h)` | bytes queued and not written yet (skip a frame while it is > 0) |
| `serial_is_open(h)` / `serial_close(h)` | |

Events: `on_serial_data(h, blob)` (bytes arrived), `on_serial_closed(h, reason)` (unplugged, an
error, or the device stopped taking data for 5 s), `on_serial_ports_changed()` (a port this plugin
may open appeared or went away: connect then instead of polling `serial_ports()` all the time).
Byte helpers next to Rhai's own BLOB functions (`blob(n, v)`, `append`, `extract`,
`parse_le_int`, `write_le`, `as_string`, `to_blob`) and `parse_json` / `map.to_json()`:
`crc32(blob)`, `find_bytes(blob, pattern, start)` (index or -1).

## Internet (`"internet"` / `"internet:<site>"`)

| function | |
|---|---|
| `http_get(url)` | start a GET; returns a request id |
| `http_request(#{ method, url, headers, body })` | `method`: GET POST PUT PATCH DELETE HEAD; `headers`: a map; `body`: string or BLOB (1 MB max) |

The answer comes later as `on_http_response(id, r)`: `r.status` (0 if it failed), `r.error`
(`""` if fine), `r.headers` (map, lower-case names), `r.body` (BLOB, 4 MB max) and `r.text` (the
body as a string, when it is text under 60 KB). Only `http://` / `https://`, at most 4 requests at
once, 20 s each. Redirects aren't followed (you get the 3xx and its `location` header; a request
to the new place is checked like any other). With plain `"internet"`, this computer and the local
network (127.x, 10.x, 192.168.x, 169.254.x, ...) can't be reached.

## Canvas (drawing, no permission needed)

`let c = canvas(w, h)` or `canvas(w, h, "#202020")` (up to 4096 a side). Colours are `"#RRGGBB"`;
numbers can be ints or floats; the last `a` argument (optional) is the opacity 0.0 - 1.0.
A canvas is a handle: `let b = a;` shares the pixels, `a.copy()` makes a new one.

| method | |
|---|---|
| `c.width` / `c.height` | |
| `c.fill(col)`, `c.darken(0.3)` | |
| `c.rect(x, y, w, h, col[, a])`, `c.round_rect(x, y, w, h, radius, col[, a])` | |
| `c.circle(cx, cy, r, col)`, `c.ring(cx, cy, r_outer, r_inner, col)` | |
| `c.text(text, x, y, col, size)` | one line at `size` px; `text_width(text, size)` measures |
| `c.label(text, x, y, w, h, col, scale)` | wrapped, shrunk to fit and centred in the box (`\n` = new line) |
| `c.fit_text(text, x, y, w, h, col[, scale, shadow])` | one line, as big as fits, centred |
| `c.draw(other, x, y)`, `c.draw_cover(other, x, y, w, h)` | paste another canvas (scaled to cover the box) |
| `c.rotated(deg)` (90 / 180 / 270, clockwise), `c.crop(x, y, w, h)` | new canvases |
| `c.jpeg(quality)`, `c.png()` | encoded, as a BLOB (e.g. for `serial_write`) |

`screenkey.rhai` (in Get Plugins) is a complete device driver built from these: it talks to a
Waveshare ScreenKey over its serial port, draws the keys (and a lock screen) on a canvas and
sends it as JPEG.

## VR (OpenXR / SteamVR)

Needs the `"vr"` permission. A wrist panel in VR, a grid of keys: point the other controller's laser at a key and pull the trigger (SteamVR's own laser on SteamVR, one drawn by the plugin on OpenXR runtimes).
Works with OpenXR runtimes that allow overlays (Monado, WiVRn, Envision) and with SteamVR (which
also covers a Quest through Steam Link, ALVR or Virtual Desktop). On SteamVR there is also a
"Soundboard" tab in the dashboard (click with the laser). Surfaces are `"hand"` (the wrist panel)
and `"dash"` (the SteamVR dashboard tab). No runtime is ever started for you and nothing polls:
`vr_start()` connects if one is running; afterwards SteamVR launches the soundboard itself (or
tells the running one), and Monado / WiVRn are noticed when their socket appears (Linux).

| function | |
|---|---|
| `vr_start()` / `vr_stop()` | connect (if a VR runtime is running) / disconnect and stay off |
| `vr_connected()` / `vr_status()` | state / readable status (names the runtime) |
| `vr_set_autostart(on)` | let SteamVR start / reconnect the soundboard (default `true`) |
| `vr_set_grid(surface, rows, cols)` | key grid size (defaults: hand 4 x 3, dash 5 x 6) |
| `vr_rows(surface)` / `vr_cols(surface)` | |
| `vr_set_key(surface, row, col, text)` / `vr_set_key(surface, row, col, text, bg, fg)` | label a key |
| `vr_clear(surface)` | blank every key |
| `vr_style(#{...})` | key look; any of: `background`, `border`, `pressed_border` (colours), `radius` (0.0-0.5, fraction of key size), `border_width`, `padding`, `offset_x` / `offset_y` (px), `text_scale` (1.0 = normal) |
| `vr_hand(#{...})` | any of: `hand` (`"left"` / `"right"`), `size_cm` (panel width), `x_cm` / `y_cm` / `z_cm` (offset from the controller: right, up, towards you), `pitch` / `yaw` / `roll` (degrees), `look_to_show` (only show it while it faces you), `dashboard_only` (SteamVR: hide it in games, show it only while the dashboard is open; default off: it shows in games, with the plugin's own laser and the trigger shared with the game) |

Events: `on_vr_key(surface, row, col, pressed)`, `on_vr_connected()`, `on_vr_disconnected()`.
`vr.rhai` (in Get Plugins) is a complete sound pad.

## UI

Define `ui()` to get a controls section in the **Plugins** window, and/or `sidebar()` to put
widgets in the sidebar. Both return an array of widgets (maps with a `kind`). When the user
interacts with a widget, `on_ui(id, value)` is called.

```rhai
fn ui() {
    [
        #{ kind: "heading", text: "My controls" },
        #{ kind: "label", text: "Hello" },
        #{ kind: "button", id: "go", label: "Go" },
        #{ kind: "checkbox", id: "on", label: "Enabled", value: this.on },
        #{ kind: "slider", id: "amount", label: "Amount", min: 0.0, max: 1.0, value: this.amount },
        #{ kind: "text", id: "name", label: "Name", value: this.name },
        #{ kind: "color", id: "tint", label: "Tint", value: "#1565C0" },   // on_ui gets "#RRGGBB"
        #{ kind: "file", id: "pic", label: "Picture", value: this.pic },    // on_ui gets the path; load_image(path) may open it
        #{ kind: "separator" },
        #{ kind: "space", size: 10.0 },
        #{ kind: "row", children: [ #{ kind: "button", id: "a", label: "A" }, #{ kind: "button", id: "b", label: "B" } ] },
    ]
}

fn on_ui(id, value) {
    if id == "on" { this.on = value; }          // checkbox -> bool
    if id == "amount" { this.amount = value; }  // slider -> float
    if id == "name" { this.name = value; }      // text -> string
    if id == "go" { play("/path/to/sound.mp3"); }  // button -> ()
}
```

See "Sandbox and permissions" above for what scripts can't do.
