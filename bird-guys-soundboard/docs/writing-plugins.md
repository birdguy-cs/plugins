# Writing plugins for Bird Guy's Soundboard

This is the developer guide: how plugins work, how to write one, and how the sandbox and
permissions keep users safe. The full function reference is
[`api.md`](api.md).

- [How plugins work](#how-plugins-work)
- [Your first plugin](#your-first-plugin)
- [Lifecycle](#lifecycle)
- [Threads and timing](#threads-and-timing)
- [Sandbox, trust and permissions](#sandbox-trust-and-permissions)
- [Talking to a device (serial + canvas)](#talking-to-a-device-serial--canvas)
- [Limits](#limits)
- [Debugging](#debugging)
- [Publishing a plugin](#publishing-a-plugin)

## How plugins work

A plugin is one [Rhai](https://rhai.rs) script (`.rhai`) in the plugins folder:

| OS | folder |
|---|---|
| Linux | `~/.config/BirdGuysSoundboard/plugins/` |
| Windows | `%APPDATA%\BirdGuysSoundboard\plugins\` |
| macOS | `~/Library/Application Support/BirdGuysSoundboard/plugins/` |

**Plugins → Open Plugins Folder** opens it. After editing a file press **Reload Plugins**; no
restart needed.

The app calls functions in your script when things happen (`init`, `on_tick`,
`on_sound_started`, `on_serial_data`...). Your script calls the app's functions (`play`,
`canvas`, `serial_write`...). Anything the script remembers lives in the `this` map, which
persists between calls.

The app knows nothing about particular devices. The Waveshare ScreenKey support, for example, is
entirely in `screenkey.rhai`: the app only lends it a serial port and a canvas to draw on. A
plugin for another device works the same way.

## Your first plugin

Save this as `hello.rhai` in the plugins folder and press **Reload Plugins**:

```rhai
const NAME = "Hello";
const DESCRIPTION = "A button that plays a random sound, and counts.";
const VERSION = "1.0";
const AUTHORS = ["Your Name"];      // required

fn init() {
    this.count = store_get("count", 0);  // saved settings survive restarts
}

fn sidebar() {
    [ #{ kind: "button", id: "go", label: `Random (${this.count})` } ]
}

fn on_ui(id, value) {
    if id == "go" {
        let s = shown_sounds();
        if s.len() > 0 { play(s[random(s.len())]); }
        this.count += 1;
        store_set("count", this.count);
    }
}
```

Because it wasn't installed with **Get Plugins**, you'll first see the **New plugin found** warning. Choose
**Enable it**: until then none of its code runs. A button then appears in the sidebar.

## Lifecycle

| when | called |
|---|---|
| loaded (start-up, Reload, enabled after review) | top-level code, then `init()` |
| switched on in the Plugins window | `on_enable()` |
| every `set_tick_ms(ms)` (default 500 ms) | `on_tick()` |
| things happen | `on_sound_started(name)`, `on_serial_data(h, blob)`, `on_session_locked()`, ... |
| a widget is used | `on_ui(id, value)` |
| about to stop | `on_shutdown(reason)`, then the app closes the plugin's serial ports |
| switched off | `on_shutdown("disabled")`, then `on_disable()` |

`on_shutdown(reason)` is your chance to leave things tidy. `reason` is:

- `"disabled"`: the user switched the plugin off
- `"reload"`: the plugins are being reloaded (a new copy starts right after)
- `"app_exit"`: the app is closing: Quit, closing the window, Ctrl-C, log-out or system shutdown

Whatever you `serial_write` in `on_shutdown` still goes out: the app waits up to 1.5 s for it
before closing the port. The ScreenKey plugin uses this to show "Soundboard closed" instead of
leaving dead sound keys on the screen.

## Threads and timing

Each plugin runs in its own process, one call at a time: `init`, `on_tick`, events, `on_ui`,
`on_shutdown`, and `ui()` / `sidebar()` (the app asks for your widgets in the background and
shows the last ones it got, so the window never waits for a plugin). It keeps running while the
window is hidden in the tray, so a device plugin keeps working.

Audio effects (`process_mic(samples)` / `process_sounds(samples)`) are sent to your process for
every buffer: they must be quick (4 ms). If your plugin is busy, or slow, the audio goes on
unchanged rather than stall.

`on_tick` defaults to every 500 ms. Call `set_tick_ms(20)` (16 - 60000 ms) for things like key-hold
timing. Do heavy work in pieces across ticks rather than in one long call.

## Sandbox, trust and permissions

### What every plugin can do

The normal soundboard features: show controls, keep its own settings (`store_get` /
`store_set`), see your sound folders, their sound files, your favourites and what's playing, play
and stop those sounds, change volumes, run audio effects, draw on canvases, and read the clock
(`local_time`, `clock_settings`) and whether the computer is locked (`session_locked`).

`play()` and `set_favorite()` only take sounds that are in your sound folders (or already
favourites): paths are resolved first, so `..` and symbolic links can't point outside them.

### What no plugin can do

Start programs, open files (except a picture the user picks for it), use the internet or the local
network without permission, open anything but a real serial port, load other scripts (no `import`,
no `eval`), or see other plugins' settings. There are no functions for these: Rhai scripts can
only call what the app registers, and Rhai is memory-safe Rust, so a script can't corrupt memory
or call into the system directly.

### Permissions

Anything that reaches outside the soundboard needs a permission. Declare what you need:

```rhai
const PERMISSIONS = ["serial:2341:0043"];   // the serial port of one USB device (VID:PID, hex)
```

| permission | gives |
|---|---|
| `"serial:VID:PID"` | the serial port(s) of one kind of USB device |
| `"serial"` | any serial port (users are rightly warier of this one) |
| `"wallpaper"` | `wallpaper()`: the lock screen picture / wallpaper |
| `"vr"` | the `vr_*` functions (SteamVR / OpenXR panels) |
| `"folders"` | `add_folder()`: add folders to the user's sound list |
| `"internet:<site>"` | web requests to that site and its subdomains only |
| `"internet"` | web requests to any public site; this computer and the local network stay off limits |

The user sees each request in the plugin's card, with a plain explanation of what it allows, and
can **Allow** or **Deny**. They can change their mind later (**Ask again**). Until a permission
is allowed, the functions that need it fail with an error saying which permission is missing, so
check first and say what you're waiting for:

```rhai
fn on_tick() {
    if !has_permission("serial:2341:0043") {
        this.status = "waiting for permission to use the device (Plugins window)";
        return;
    }
    ...
}

fn on_permissions_changed() { this.retry_now = true; }
```

Ask for as little as you can: a user is more likely to allow `"serial:VID:PID"` than `"serial"`.

### Internet

```rhai
const PERMISSIONS = ["internet:api.example.com"];

fn fetch() { this.req = http_get("https://api.example.com/sounds.json"); }

fn on_http_response(id, r) {
    if id != this.req { return; }
    if r.error != "" { log(`failed: ${r.error}`); return; }
    let data = parse_json(r.text);
}
```

Requests run in the background (at most 4 at once, 20 s, 1 MB out, 4 MB back). Only http / https.
Redirects aren't followed automatically, so every address the plugin reaches is checked against
its permission. With plain `"internet"`, addresses are checked after DNS, so a site can't point a
plugin at `127.0.0.1`, `192.168.x.x` or cloud metadata addresses.

### Trust

- **Plugins from Get Plugins, unchanged, are trusted**: they get what they ask for without prompts. "Unchanged"
  means byte for byte: edit one and it becomes an ordinary plugin that asks again.
- **Every other plugin starts untrusted.** The first time the app sees it, nothing of it runs: the
  app reads `NAME`, `AUTHORS`, `DESCRIPTION` and `PERMISSIONS` from the text (so keep these as plain
  `const` values) and shows a **New plugin found** warning. Only **Enable it** runs the plugin.
- **The approval is for that exact file.** If it changes (an update, or someone swapping the file),
  the user gets a **Plugin changed** warning, and the new version starts with no permissions: it has
  to ask for each one again.
- **`AUTHORS` is required.** A plugin that doesn't say who wrote it is not loaded. Users are told
  that if they can't trust the author, they can't trust the plugin. Remember that the author line is
  just text in the file, so it only means something if users get the plugin from a source they trust.

Users also see a general warning about plugins the first time they open the Plugins window.

### Files

A plugin can't browse files. Give the user a `"file"` widget; the picture they pick becomes
readable by your plugin through `load_image(path)`:

```rhai
#{ kind: "file", id: "pic", label: "Background", value: this.pic }

fn on_ui(id, value) {
    if id == "pic" { this.pic = value; this.bg = if value == "" { () } else { load_image(value) }; }
}
```

## Talking to a device (serial + canvas)

The ScreenKey plugin ([`screenkey.rhai`](../plugins/screenkey.rhai)) is the complete worked example. The pattern:

```rhai
const PERMISSIONS = ["serial:1d6b:0104"];

fn connect() {
    for p in serial_ports() {                       // only ports you're allowed to open
        if p.vid == 0x1d6b && p.pid == 0x0104 {
            this.dev = serial_open(p.name, 115200);  // throws if not allowed / busy
            return;
        }
    }
}

fn on_serial_data(h, data) {                         // bytes arrived (a BLOB)
    this.rx.append(data);
    // ... cut complete messages out of this.rx: find_bytes(), parse_le_int(), crc32(),
    //     data.as_string() + parse_json() for JSON
}

fn on_serial_closed(h, why) { this.dev = (); }        // unplugged, or an error

fn on_serial_ports_changed() {                       // a device plugged in / out:
    if this.dev == () { this.connect(); }            // try now, no need to poll
}

fn draw() {
    let c = canvas(720, 1280, "#000000");
    c.round_rect(20, 20, 200, 200, 24, "#1565C0");
    c.label("Hello", 20, 20, 200, 200, "#FFFFFF", 1.0);
    if serial_pending(this.dev) == 0 {               // don't queue frames faster than it takes them
        serial_write(this.dev, c.rotated(270).jpeg(88));
    }
}
```

`serial_write` returns at once (a writer thread sends the bytes). Build binary packets with
Rhai's BLOB functions (`blob()`, `push`, `append`, `write_le(start, len, value)`, `extract`) plus
`crc32(blob)` and `find_bytes(blob, pattern, start)`.

## Limits

A broken or misbehaving plugin is contained:

| limit | |
|---|---|
| time per call | 1 s, 150 ms for `ui()` / `sidebar()`, 4 ms for audio effects (the app waits at most 6 ms). Past that the call is stopped. A plugin process that stops answering for 8 s is ended. |
| errors | 20 errors within 10 s, or any crash, switches the plugin off. A failing audio effect is switched off at once. |
| queues | 5000 events per plugin (oldest dropped), 500 commands (`play`, volumes...) for all plugins |
| memory | strings 64 KB, arrays / BLOBs 4 M items, canvases 512 MB for all plugins, settings 1 MB, 16 MB queued per serial port |
| drawing | clipped to the canvas; text at most 1000 px and 2000 characters (so no single call can run long) |

The user sees why in the plugin's card and the plugin log. Switching the plugin back on (or
**Reload Plugins**) tries again.

## Debugging

- `log("...")` / `print(...)` write to the **Plugin log** at the bottom of the Plugins window.
- The plugin's card shows its last error, with the function and line.
- Errors stop only the call that failed, not the plugin (until there are too many).
- `try { ... } catch (e) { log(`${e}`); }` handles errors you expect (a port that won't open...).

## Publishing a plugin

- Fill in `NAME`, `DESCRIPTION`, `VERSION` and `AUTHORS`.
- Ask for the narrowest permissions that work, and say in `DESCRIPTION` why you need them.
- Handle "not allowed yet" and "device not plugged in" gracefully, and tidy up in `on_shutdown`.
- Tell users where the plugin comes from, so they can judge whether to trust it.

No plugin comes with the app. **Plugins → Get Plugins** lists and installs the ones in the
[plugin repo](../README.md): its `index.json` holds
each file's SHA-256, and a download that doesn't match is refused. Those plugins are trusted while
the file is unchanged: installing one allows the permissions shown in the list. The repo's README
says how to add or update one.
