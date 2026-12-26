// Waveshare ScreenKey (SK18) as a soundboard: every key plays a sound.
// Held sideways, the leftmost column is "< Prev" / "STOP" / "Next >" and the key right of Next
// switches to your favourites; upright, the bottom row has the controls and Favs sits above Next.
// Tap a sound to play it; hold it to add it to / remove it from the favourites.
// Unplugged (or frozen), it tries to connect a few times, then waits until a device is plugged in.
// Keys light up while playing. Colours, labels and the key shape are set in the plugin settings.
// When the computer locks, the ScreenKey shows a lock screen (the OS lock screen picture, or
// your wallpaper) with the time one piece per key (9 | 06 | PM),
// following your system clock's 12/24-hour and seconds settings. Keys do nothing until you unlock.
//
// The whole device driver is in this file: the app only lends it a serial port (the
// "serial:1d6b:0104" permission = this USB device only) and a canvas to draw the screen on.
// Protocol (from Waveshare's C++ driver): packets of
//   A1 A5 5A 5E | id u32 | cmd u32 | size u32 | crc32(size) u32 | data | crc32(data) u32
// (little endian); cmd 101 = JSON ({"method":"getInfo"}, keyStateChanged, setBacklight),
// cmd 100 = a JPEG of the whole screen.
const NAME = "Waveshare ScreenKey";
const DESCRIPTION = "Use a Waveshare SK18 ScreenKey as a sound pad. Plug it in; it connects automatically.";
const VERSION = "2.8";
const AUTHORS = ["bird guy.cs", "Claude"];
// this USB device's serial port only, and the wallpaper for the lock screen
const PERMISSIONS = ["serial:1d6b:0104", "wallpaper"];

fn default_style() {
    #{
        // screen and key shape
        background: "#000000",
        border: "#3A3A3A",
        pressed: "#FFFFFF",
        roundness: 12.0,      // % of the key size
        border_width: 2.0,
        padding: 6.0,         // empty space around each key, pixels
        offset_x: 0.0,        // nudge everything right (+) / left (-)
        offset_y: 0.0,        // nudge everything down (+) / up (-)
        text_size: 100.0,     // %
        // colours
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

fn default_lock() {
    #{
        follow_system: true,  // lock the ScreenKey when the computer locks
        image: "",            // a picture you chose; blank = the system's lock screen / wallpaper
        clock: true,
        clock_24h: "system",  // "system" = like your computer's clock, or true / false
        seconds: "system",    // "system", true or false
        dim: 35.0,            // % darker, so the clock stays readable
    }
}

fn init() {
    set_tick_ms(20);          // key holds, connecting and redraws are timed from on_tick
    this.port = store_get("port", "");
    this.folder = store_get("folder", 0);
    this.backlight = store_get("backlight", 80);
    this.auto = store_get("auto", true);
    this.rotation = norm_rot(int(store_get("rotation", 90)));

    // style = defaults + whatever was saved
    let saved = store_get("style", #{});
    let st = default_style();
    if type_of(saved) == "map" {
        for k in saved.keys() { st[k] = saved[k]; }
    }
    this.style = st;
    let saved_lock = store_get("lock", #{});
    let lk = default_lock();
    if type_of(saved_lock) == "map" {
        for k in saved_lock.keys() { lk[k] = saved_lock[k]; }
    }
    this.lockscreen = lk;
    this.manual_lock = false;
    // per-sound overrides: file name -> #{ color, label }
    let c = store_get("custom", #{});
    this.custom = if type_of(c) == "map" { c } else { #{} };

    this.view = "folder";   // or "favs"
    this.page = 0;
    this.sounds = [];
    this.edit = 0;
    this.pick = false;
    this.dirty = true;
    this.colors = ["#1565C0", "#6A1B9A", "#2E7D32", "#C62828", "#00838F", "#EF6C00", "#AD1457", "#4E342E"];

    // device
    this.dev = ();            // serial handle while open
    this.state = "idle";      // idle / init / connected
    this.status = "disconnected";
    this.last_connect = -100000;
    this.tries = 0;           // connection attempts since the last plug-in / success
    this.rx = blob();
    this.pkt_id = 0;
    this.info = default_info();
    this.got_info = false;
    this.faces = #{};         // "row,col" -> #{ text, bg, fg }, as the device is held
    this.downs = #{};         // keys held down: "row,col" -> #{ since, fired }
    this.screen_dirty = true;
    this.last_frame = 0;
    this.locked = false;
    this.lock_bg = ();        // the lock screen picture, fitted to the screen
    this.lock_bg_rot = -1;
    this.clock_text = "";
    this.load_sounds();
}

fn on_enable() {
    this.last_connect = -100000;
    this.tries = 0;
    this.dirty = true;
}

fn on_disable() {
    this.disconnect("switched off");
}

// The app tells us before it closes, or when this plugin is switched off / reloaded: blank the
// screen instead of leaving sound keys that no longer do anything. (What we send here still goes
// out: the app waits for it before closing the port.)
fn on_shutdown(reason) {
    if this.state != "connected" || reason == "reload" { return; }   // a reload reconnects at once
    let rot = this.rotation;
    let lw = if rot == 90 || rot == 270 { this.info.height } else { this.info.width };
    let lh = if rot == 90 || rot == 270 { this.info.width } else { this.info.height };
    let img = canvas(lw, lh, "#000000");
    this.send(100, img.rotated((360 - rot) % 360).jpeg(88));
    // backlight all the way down (not saved: connecting again sets the user's level back)
    this.send_json(`{"method":"setBacklight","parameters":{"level":0}}`);
}

fn on_permissions_changed() {
    this.last_connect = -100000;   // try again now
}

// ---- small helpers

fn int(v) {
    if type_of(v) == "f64" { v.round().to_int() } else if type_of(v) == "i64" { v } else { 0 }
}

fn norm_rot(deg) {
    ((deg % 360 + 360) % 360) / 90 * 90
}

fn hex2(s) { parse_int(s, 16) }

// a colour made lighter, like a pressed key
fn lighten(c, amount) {
    if c.len() != 7 { return c; }
    let ch = [];
    for i in [1, 3, 5] {
        let v = hex2(c.sub_string(i, 2)) + amount;
        ch.push(if v > 255 { 255 } else { v });
    }
    rgb(ch[0], ch[1], ch[2])
}

fn key_id(r, c) { `${r},${c}` }

// "#RRGGBB" from 0-255 channels
fn rgb(r, g, b) {
    let out = "#";
    for v in [r, g, b] {
        let h = v.to_hex().to_upper();
        if h.len() < 2 { h = "0" + h; }
        out += h;
    }
    out
}

// ---- the device's screen layout

// the SK18 exactly as it reports itself, used until / unless it answers getInfo
fn default_info() {
    let rects = [];
    for row in 0..6 {
        for col in 0..3 {
            rects.push(#{ row: row, col: col, x: 63 + 218 * col, y: 10 + 218 * row, w: 158, h: 158, key: true });
        }
    }
    #{ model: "SK18", width: 720, height: 1280, rows: 6, cols: 3, rects: rects }
}

fn parse_info(v) {
    let r = if "result" in v { v.result } else if "parameters" in v { v.parameters } else { return (); };
    if type_of(r) != "map" { return (); }
    let panel = if "devicePanel" in r && type_of(r.devicePanel) == "map" { r.devicePanel } else { #{} };
    let width = if "deviceWidth" in r { r.deviceWidth } else if "screenWidth" in panel { panel.screenWidth } else { return (); };
    let height = if "deviceHeight" in r { r.deviceHeight } else if "screenHeight" in panel { panel.screenHeight } else { return (); };
    let rows = if "rectRows" in panel { panel.rectRows } else if "rectRows" in r { r.rectRows } else { 0 };
    let cols = if "rectCols" in panel { panel.rectCols } else if "rectCols" in r { r.rectCols } else { 0 };
    let rects = [];
    if "rects" in panel && type_of(panel.rects) == "array" {
        for it in panel.rects {
            let g = |k| if k in it { int(it[k]) } else { 0 };
            rects.push(#{
                row: g.call("row"), col: g.call("col"), x: g.call("x"), y: g.call("y"),
                w: g.call("width"), h: g.call("height"),
                key: if "isKey" in it { it.isKey } else { true },
            });
        }
    }
    if rows == 0 || cols == 0 {
        for it in rects {
            if it.row + 1 > rows { rows = it.row + 1; }
            if it.col + 1 > cols { cols = it.col + 1; }
        }
    }
    if rects.len() == 0 && rows > 0 && cols > 0 {
        // no geometry reported: split the screen evenly
        let cw = width / cols;
        let ch = height / rows;
        for row in 0..rows {
            for col in 0..cols {
                rects.push(#{ row: row, col: col, x: col * cw + 4, y: row * ch + 4, w: cw - 8, h: ch - 8, key: true });
            }
        }
    }
    #{
        model: if "deviceModel" in r { r.deviceModel } else { "ScreenKey" },
        width: int(width), height: int(height), rows: int(rows), cols: int(cols), rects: rects,
    }
}

// Rotation: how far the device is turned clockwise from its native portrait orientation. The
// sound pad works in "logical" rows / cols, laid out the way the device is held.
fn rows() {
    if this.rotation == 90 || this.rotation == 270 { this.info.cols } else { this.info.rows }
}
fn cols() {
    if this.rotation == 90 || this.rotation == 270 { this.info.rows } else { this.info.cols }
}

// physical key -> logical [row, col]
fn to_logical(pr, pc) {
    let nr = this.info.rows;
    let nc = this.info.cols;
    switch this.rotation {
        90 => [pc, nr - 1 - pr],
        180 => [nr - 1 - pr, nc - 1 - pc],
        270 => [nc - 1 - pc, pr],
        _ => [pr, pc],
    }
}

// physical screen rect -> [x, y, w, h] on the screen as the device is held
fn logical_rect(r) {
    let w = this.info.width;
    let h = this.info.height;
    switch this.rotation {
        90 => [h - r.y - r.h, r.x, r.h, r.w],
        180 => [w - r.x - r.w, h - r.y - r.h, r.w, r.h],
        270 => [r.y, w - r.x - r.w, r.h, r.w],
        _ => [r.x, r.y, r.w, r.h],
    }
}

// ---- serial connection

fn header() {
    let b = blob();
    b.push(0xA1); b.push(0xA5); b.push(0x5A); b.push(0x5E);
    b
}

fn le32(v) {
    let b = blob(4, 0);
    b.write_le(0, 4, v);
    b
}

fn send(cmd, data) {
    if this.dev == () { return; }
    this.pkt_id += 1;
    let p = header();
    p.append(le32(this.pkt_id));
    p.append(le32(cmd));
    p.append(le32(data.len()));
    p.append(le32(crc32(le32(data.len()))));
    p.append(data);
    p.append(le32(crc32(data)));
    try {
        serial_write(this.dev, p);
    } catch (e) {
        this.disconnect(`write failed: ${e}`);
    }
}

fn send_json(text) { this.send(101, text.to_blob()); }

// the ScreenKey's port: the one picked by hand, or the first with its USB id
fn find_port() {
    let wanted = this.port.split("  (")[0];
    wanted.trim();
    if wanted != "" { return wanted; }   // typed in by hand (serial_open still checks the permission)
    for p in serial_ports() {
        let text = (p.manufacturer + " " + p.product).to_lower();
        if (p.vid == 0x1d6b && p.pid == 0x0104) || text.contains("allwinner") || text.contains("waveshare") || text.contains("screenkey") || text.contains("sk18") {
            return p.name;
        }
    }
    ()
}

fn connect() {
    this.last_connect = now_ms();
    this.tries += 1;
    if !has_permission("serial:1d6b:0104") && !has_permission("serial") {
        this.status = "waiting for permission to use the ScreenKey's serial port (Plugins window)";
        return;
    }
    let name = this.find_port();
    if name == () {
        this.status = if this.port == "" { "no ScreenKey found. Is it plugged in?" } else { `${this.port} not found` };
        this.waiting_note();
        return;
    }
    try {
        this.dev = serial_open(name, 115200);
    } catch (e) {
        this.status = `error: ${e} (on Linux: is your user in the dialout/uucp group, or is the udev rule installed?)`;
        this.waiting_note();
        return;
    }
    this.port_name = name;
    this.rx = blob();
    this.got_info = false;
    this.info = default_info();
    this.state = "init";
    this.init_start = now_ms();
    this.init_step = 0;
    this.status = `initialising ${name}`;
    log(`opened ${name}`);
}

fn disconnect(why) {
    if this.dev != () {
        serial_close(this.dev);
        log(`disconnected: ${why}`);
    }
    this.dev = ();
    this.state = "idle";
    this.status = if why == "" { "disconnected" } else { why };
    this.downs = #{};
}

fn on_serial_closed(h, why) {
    if h == this.dev { this.disconnect(`device disconnected (${why})`); }
}

// a serial device was plugged in or out: start trying again (now, if not connected)
fn on_serial_ports_changed() {
    this.tries = 0;
    if this.state == "idle" { this.last_connect = -100000; }
}

// Waveshare's init: 1 MB of '0', 50 ms, getInfo, resend at 1 s, wait up to 5 s; then once more.
// It carries on with the default SK18 layout if the device never answers.
fn init_tick() {
    let t = now_ms() - this.init_start;
    if this.init_step == 0 {
        this.init_step = 1;
        try { serial_write(this.dev, blob(1048576, 0x30)); } catch (e) { this.disconnect(`${e}`); return; }
        return;
    }
    if this.init_step == 1 && t >= 50 {
        this.init_step = 2;
        this.send_json(`{"method":"getInfo"}`);
        this.status = `waiting for ${this.port_name} to answer`;
    }
    if this.init_step == 2 && t >= 1050 && !this.got_info {
        this.init_step = 3;
        this.send_json(`{"method":"getInfo"}`);
    }
    if this.init_step == 3 && t >= 6050 && !this.got_info {
        this.init_step = 4;
        this.send_json(`{"method":"getInfo"}`);
    }
    if this.got_info || t >= 8050 {
        this.state = "connected";
        this.last_info_req = now_ms();
        this.on_connected();
    }
}

// connection attempts (3 s apart) before waiting for a device to be plugged in
fn max_tries() { 10 }

// out of tries: say what happens next
fn waiting_note() {
    if this.tries >= max_tries() { this.status += ". Waiting for it to be plugged in (or press Connect)."; }
}

fn on_connected() {
    this.tries = 0;
    log(`connected: ${this.info.model}` + if this.got_info { "" } else { " (default layout, no getInfo reply yet)" });
    this.send_json(`{"method":"setBacklight","parameters":{"level":${int(this.backlight)}}}`);
    this.load_sounds();
    this.dirty = true;
    this.screen_dirty = true;
}

fn on_serial_data(h, data) {
    if h != this.dev { return; }
    this.rx.append(data);
    // pull out complete, CRC-checked frames, resyncing on garbage
    loop {
        let pos = find_bytes(this.rx, header(), 0);
        if pos < 0 {
            let keep = if this.rx.len() > 3 { 3 } else { this.rx.len() };
            this.rx = this.rx.extract(this.rx.len() - keep, keep);
            break;
        }
        if pos > 0 { this.rx = this.rx.extract(pos, this.rx.len() - pos); }
        if this.rx.len() < 20 { break; }
        let cmd = this.rx.parse_le_int(8, 4);
        let size = this.rx.parse_le_int(12, 4);
        if size > 16777216 || crc32(le32(size)) != this.rx.parse_le_int(16, 4) {
            this.rx = this.rx.extract(1, this.rx.len() - 1);   // false header
            continue;
        }
        if this.rx.len() < 24 + size { break; }
        let data = this.rx.extract(20, size);
        if crc32(data) != this.rx.parse_le_int(20 + size, 4) {
            this.rx = this.rx.extract(1, this.rx.len() - 1);
            continue;
        }
        this.rx = this.rx.extract(24 + size, this.rx.len() - 24 - size);
        if cmd == 101 { this.handle_json(data.as_string()); }
    }
}

fn handle_json(text) {
    // tolerate padding around the object
    let a = text.index_of("{");
    if a < 0 { return; }
    let t = text.sub_string(a);
    while t.len() > 0 && !t.ends_with("}") { t.pop(); }
    let v = ();
    try { v = parse_json(t); } catch { return; }
    if type_of(v) != "map" { return; }
    let method = if "method" in v { v.method } else { "" };
    let ack = if "ack_method" in v { v.ack_method } else { "" };
    if ack == "getInfo" || (method == "getInfo" && "result" in v) {
        let i = this.parse_info(v);
        if i != () {
            this.info = i;
            this.got_info = true;
            this.screen_dirty = true;
            this.dirty = true;
            log(`getInfo: ${i.model} ${i.width}x${i.height}, ${i.cols}x${i.rows} keys`);
        }
    } else if method == "keyStateChanged" && "parameters" in v {
        let p = v.parameters;
        if "row" in p && "col" in p && "pressed" in p {
            let k = this.to_logical(int(p.row), int(p.col));
            this.key_event(k[0], k[1], p.pressed);
        }
    }
}

// a key went down / up (logical row / col)
fn key_event(row, col, pressed) {
    let id = key_id(row, col);
    if this.locked {
        this.downs.remove(id);   // locked: keys do nothing
        return;
    }
    if pressed {
        this.downs[id] = #{ since: now_ms(), fired: false };
        this.screen_dirty = true;
        this.on_key_down(row, col);
    } else {
        // a release whose press we didn't see (it went down while locked) does nothing
        if !(id in this.downs) { return; }
        let was_held = this.downs[id].fired;
        this.downs.remove(id);
        this.screen_dirty = true;
        this.on_key_up(row, col, was_held);
    }
}

// ---- timer

fn on_tick() {
    let now = now_ms();
    if this.state == "idle" {
        // a few tries (the port can show up before the device is ready), then wait for the app
        // to say a device was plugged in (on_serial_ports_changed) instead of polling forever
        if this.auto && this.tries < max_tries() && now - this.last_connect > 3000 { this.connect(); }
        return;
    }
    if this.state == "init" {
        this.init_tick();
        return;
    }
    // keep asking until the device tells us its real layout
    if !this.got_info && now - this.last_info_req >= 3000 {
        this.last_info_req = now;
        this.send_json(`{"method":"getInfo"}`);
    }
    // holds
    for id in this.downs.keys() {
        let d = this.downs[id];
        if !d.fired && now - d.since >= int(this.style.hold_ms) {
            this.downs[id].fired = true;
            let rc = id.split(",");
            this.on_key_hold(parse_int(rc[0]), parse_int(rc[1]));
        }
    }
    // lock screen
    let want = this.manual_lock || (this.lockscreen.follow_system && session_locked());
    if want != this.locked {
        this.locked = want;
        this.downs = #{};
        this.lock_bg = ();
        this.lock_bg_rot = -1;
        this.screen_dirty = true;
        log(if want { "lock screen on" } else { "lock screen off" });
    }
    if this.locked {
        let t = this.clock_parts().reduce(|s, p| s + " " + p, "");
        if t != this.clock_text {
            this.clock_text = t;
            this.screen_dirty = true;
        }
    } else if this.dirty {
        this.dirty = false;
        this.redraw();
    }
    // send the screen when it changed (and every 2 s in case a frame was lost), unless the
    // device is still busy with the last one
    if (this.screen_dirty && now - this.last_frame >= 60) || now - this.last_frame >= 2000 {
        if serial_pending(this.dev) == 0 {
            this.screen_dirty = false;
            this.last_frame = now;
            let img = if this.locked { this.render_lock() } else { this.render() };
            this.send(100, img.jpeg(88));
        }
    }
}

fn on_session_locked() { }      // noticed in on_tick (asking for it keeps the lock watch running)

// ---- drawing the screen

fn set_key(r, c, text, bg, fg) {
    let id = key_id(r, c);
    let f = #{ text: text, bg: bg, fg: fg };
    if !(id in this.faces) || this.faces[id] != f {
        this.faces[id] = f;
        this.screen_dirty = true;
    }
}

// one key, drawn upright in its own tile, then turned the way the device is held
fn draw_key(img, r, face, down) {
    let s = this.style;
    let rot = this.rotation;
    let tw = if rot == 90 || rot == 270 { r.h } else { r.w };
    let th = if rot == 90 || rot == 270 { r.w } else { r.h };
    let tile = canvas(tw, th, s.background);
    let small = if tw < th { tw } else { th };
    let pad = int(s.padding);
    let maxpad = small / 2 - 8;
    if maxpad < 0 { maxpad = 0; }
    if pad > maxpad { pad = maxpad; }
    if pad < 0 { pad = 0; }
    let bx = pad + int(s.offset_x);
    let by = pad + int(s.offset_y);
    let bw = tw - 2 * pad;
    let bh = th - 2 * pad;
    let bsmall = if bw < bh { bw } else { bh };
    let radius = (bsmall * s.roundness / 100.0).to_int();
    let t = int(s.border_width) + if down { 4 } else { 0 };
    if t > bsmall / 3 { t = bsmall / 3; }
    if t > 0 { tile.round_rect(bx, by, bw, bh, radius, if down { s.pressed } else { s.border }); }
    let body = if down { lighten(face.bg, 70) } else { face.bg };
    let rin = radius - t / 2;
    if rin < 0 { rin = 0; }
    tile.round_rect(bx + t, by + t, bw - 2 * t, bh - 2 * t, rin, body);
    tile.label(face.text, bx, by, bw, bh, face.fg, s.text_size / 100.0);
    img.draw(tile.rotated((360 - rot) % 360), r.x, r.y);
}

fn render() {
    let img = canvas(this.info.width, this.info.height, this.style.background);
    for r in this.info.rects {
        if !r.key || r.w <= 0 || r.h <= 0 { continue; }
        let k = this.to_logical(r.row, r.col);
        let id = key_id(k[0], k[1]);
        let face = if id in this.faces { this.faces[id] } else { #{ text: "", bg: "#181818", fg: "#FFFFFF" } };
        this.draw_key(img, r, face, id in this.downs);
    }
    img
}

// the clock, one piece per key: hour, minute, (second), (AM/PM)
fn clock_parts() {
    let l = this.lockscreen;
    if !l.clock { return []; }
    let t = local_time();
    if !("hour" in t) { return []; }
    let sys = clock_settings();
    let h24 = if type_of(l.clock_24h) == "bool" { l.clock_24h } else if sys.h24 != () { sys.h24 } else { true };
    let secs = if type_of(l.seconds) == "bool" { l.seconds } else if sys.seconds != () { sys.seconds } else { false };
    let two = |v| if v < 10 { `0${v}` } else { `${v}` };
    let out = [];
    if h24 {
        out.push(two.call(t.hour));
    } else {
        let h = t.hour % 12;
        out.push(`${if h == 0 { 12 } else { h }}`);
    }
    out.push(two.call(t.minute));
    if secs { out.push(two.call(t.second)); }
    if !h24 { out.push(if t.hour < 12 { "AM" } else { "PM" }); }
    out
}

fn lock_picture(w, h) {
    let l = this.lockscreen;
    let pic = ();
    if l.image != "" {
        try { pic = load_image(l.image); } catch (e) { log(`lock screen picture: ${e}`); }
    }
    if pic == () && has_permission("wallpaper") {
        try { pic = wallpaper(); } catch (e) { log(`${e}`); }
    }
    let img = canvas(w, h, "#000000");
    if pic != () {
        img.draw_cover(pic, 0, 0, w, h);
    } else {
        // no picture: a dark blue gradient
        for y in 0..16 {
            let k = 1.0 - y / 16.0;
            img.rect(0, y * h / 16, w, h / 16 + 1, rgb((26.0 * k).to_int(), (35.0 * k + 4.0).to_int(), (58.0 * k + 10.0).to_int()));
        }
    }
    img.darken(l.dim / 100.0);
    img
}

fn render_lock() {
    let rot = this.rotation;
    let lw = if rot == 90 || rot == 270 { this.info.height } else { this.info.width };
    let lh = if rot == 90 || rot == 270 { this.info.width } else { this.info.height };
    if this.lock_bg == () || this.lock_bg_rot != rot {
        this.lock_bg = this.lock_picture(lw, lh);
        this.lock_bg_rot = rot;
    }
    let img = this.lock_bg.copy();

    // which key shows what: the clock rows, centred
    let rows = this.rows();
    let cols = this.cols();
    let parts = this.clock_parts();
    let layout = #{};
    let chunks = [];
    let i = 0;
    while i < parts.len() {
        chunks.push(parts.extract(i, if parts.len() - i < cols { parts.len() - i } else { cols }));
        i += cols;
    }
    let row = (rows - chunks.len()) / 2;
    if row < 0 { row = 0; }
    for ch in chunks {
        let start = (cols - ch.len()) / 2;
        for j in 0..ch.len() { layout[key_id(row, start + j)] = ch[j]; }
        row += 1;
    }

    // plain text on the picture (a shadow keeps it readable), in the middle of each key
    let s = this.style;
    for kb in this.key_boxes() {
        if kb.id in layout {
            img.fit_text(layout[kb.id], kb.x, kb.y, kb.w, kb.h, "#FFFFFF", s.text_size / 100.0, true);
        }
    }
    img.rotated((360 - rot) % 360)
}

// every key's box on the (unrotated) screen, placed exactly like the sound keys (padding + offsets):
// the screen only shows through where the keys are, so text has to sit inside these
fn key_boxes() {
    let s = this.style;
    let out = [];
    for r in this.info.rects {
        if !r.key || r.w <= 0 || r.h <= 0 { continue; }
        let k = this.to_logical(r.row, r.col);
        let lr = this.logical_rect(r);
        let small = if lr[2] < lr[3] { lr[2] } else { lr[3] };
        let pad = int(s.padding);
        let maxpad = small / 2 - 8;
        if maxpad < 0 { maxpad = 0; }
        if pad > maxpad { pad = maxpad; }
        if pad < 0 { pad = 0; }
        out.push(#{
            id: key_id(k[0], k[1]),
            x: lr[0] + pad + int(s.offset_x),
            y: lr[1] + pad + int(s.offset_y),
            w: lr[2] - 2 * pad,
            h: lr[3] - 2 * pad,
        });
    }
    out
}


// ---- the sound pad

fn save_style() {
    store_set("style", this.style);
    this.dirty = true;
    this.screen_dirty = true;
}

fn save_lock() {
    store_set("lock", this.lockscreen);
    this.lock_bg = ();
    this.screen_dirty = true;
}

// lock screen clock choices go "system" -> true -> false -> "system"
fn choice_name(v, yes, no) {
    if type_of(v) != "bool" { "like the computer" } else if v { yes } else { no }
}

fn next_choice(v) {
    if type_of(v) != "bool" { true } else if v { false } else { "system" }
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
    this.page = 0;
    if this.edit >= this.sounds.len() { this.edit = 0; }
    this.dirty = true;
}

// Sideways (more columns than rows): the controls are the leftmost column,
// Prev at the top, STOP in the middle, Next at the bottom.
// Upright: the controls are the bottom row, Prev on the left, STOP in the middle, Next on the right.
fn sideways() {
    this.cols() > this.rows()
}

// what a key does: "prev", "stop", "next", "favs", "" (blank control key) or "sound"
fn key_role(r, c) {
    let rows = this.rows();
    let cols = this.cols();
    if this.sideways() {
        if c == 1 && r == rows - 1 { return "favs"; }
        if c != 0 { return "sound"; }
        if r == 0 { return "prev"; }
        if r == rows - 1 { return "next"; }
        if r == rows / 2 { return "stop"; }
        return "";
    }
    if r == rows - 2 && c == cols - 1 { return "favs"; }
    if r != rows - 1 { return "sound"; }
    if c == 0 { return "prev"; }
    if c == cols - 1 { return "next"; }
    if c == cols / 2 { return "stop"; }
    ""
}

// sound keys, reading order (left to right, top to bottom), as [row, col] pairs
fn slots() {
    let out = [];
    for r in 0..this.rows() {
        for c in 0..this.cols() {
            if this.key_role(r, c) == "sound" { out.push([r, c]); }
        }
    }
    out
}

fn pages() {
    let n = this.slots().len();
    if n <= 0 { return 1; }
    let p = (this.sounds.len() + n - 1) / n;
    if p < 1 { 1 } else { p }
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
    this.dirty = true;
}

fn redraw() {
    if this.state != "connected" { return; }
    let rows = this.rows();
    let cols = this.cols();
    if rows < 2 || cols < 2 { return; }
    let slots = this.slots();
    let n = slots.len();
    let now_playing = playing();
    let s = this.style;

    for i in 0..n {
        let r = slots[i][0];
        let c = slots[i][1];
        let idx = this.page * n + i;
        if idx < this.sounds.len() {
            let path = this.sounds[idx];
            let color = this.sound_color(path, idx);
            if now_playing.contains(file_name(path)) { color = s.playing_color; }
            this.set_key(r, c, this.sound_label(path), color, s.text_color);
        } else {
            this.set_key(r, c, "", s.empty_color, s.text_color);
        }
    }

    for r in 0..rows {
        for c in 0..cols {
            let role = this.key_role(r, c);
            if role == "prev" {
                this.set_key(r, c, "< Prev", s.nav_color, s.text_color);
            } else if role == "next" {
                this.set_key(r, c, "Next >", s.nav_color, s.text_color);
            } else if role == "favs" {
                if this.view == "favs" {
                    this.set_key(r, c, "All\nsounds", s.fav_color, "#000000");
                } else {
                    this.set_key(r, c, "Favs", s.fav_color, "#000000");
                }
            } else if role == "stop" {
                this.set_key(r, c, "STOP\n" + (this.page + 1) + "/" + this.pages(), s.stop_color, s.text_color);
            } else if role == "" {
                this.set_key(r, c, "", s.empty_color, s.text_color);
            }
        }
    }
}

fn on_sound_started(name) { this.dirty = true; }
fn on_sound_stopped(name) { this.dirty = true; }

fn on_favorites_changed() {
    if this.view == "favs" {
        let page = this.page;
        this.sounds = favorites();
        this.page = if page < this.pages() { page } else { this.pages() - 1 };
    }
    this.dirty = true;
}

// the sound path under a key, or "" if none
fn sound_at(row, col) {
    let slots = this.slots();
    for i in 0..slots.len() {
        if slots[i][0] == row && slots[i][1] == col {
            let idx = this.page * slots.len() + i;
            if idx < this.sounds.len() { return this.sounds[idx]; }
            return "";
        }
    }
    ""
}

// control keys act as soon as they are pressed
fn on_key_down(row, col) {
    let role = this.key_role(row, col);
    if role == "prev" || role == "next" {
        let p = this.pages();
        if role == "prev" { this.page = (this.page + p - 1) % p; } else { this.page = (this.page + 1) % p; }
        this.dirty = true;
        return;
    }
    if role == "stop" {
        stop_all();
        return;
    }
    if role == "favs" {
        this.view = if this.view == "favs" { "folder" } else { "favs" };
        this.load_sounds();
    }
}

// sound keys: a tap plays (on release), a hold toggles the favourite
fn on_key_hold(row, col) {
    if this.key_role(row, col) != "sound" { return; }
    let path = this.sound_at(row, col);
    if path == "" { return; }
    toggle_favorite(path);
    this.dirty = true;
}

fn on_key_up(row, col, was_held) {
    if was_held || this.key_role(row, col) != "sound" { return; }
    let path = this.sound_at(row, col);
    if path == "" { return; }
    if this.pick {
        let i = this.sounds.index_of(path);   // choose it in "Customize a sound"
        if i >= 0 { this.edit = i; }
    } else {
        play(path);
    }
}

// ---- controls in the Plugins window

fn ui() {
    let list = folders();
    let folder_name = "(no folders)";
    if list.len() > 0 { folder_name = list[this.folder % list.len()]; }
    let found = "";
    for p in serial_ports() { found += p.name + (if p.product != "" { ` (${p.product})` } else { "" }) + "   "; }
    if found == "" { found = "(none)"; }
    let s = this.style;
    let status = if this.state == "connected" {
        `connected: ${this.info.model} (${this.cols()} x ${this.rows()} keys, rotated ${this.rotation}°` +
            (if this.locked { ", locked" } else { "" }) + (if this.got_info { ")" } else { ", default layout)" })
    } else { this.status };

    let w = [
        #{ kind: "label", text: "Status: " + status },
        #{ kind: "label", text: "ScreenKey ports: " + found },
        #{ kind: "text", id: "port", label: "Port (blank = auto-detect)", value: this.port },
        #{ kind: "row", children: [
            #{ kind: "button", id: "connect", label: "Connect" },
            #{ kind: "button", id: "disconnect", label: "Disconnect" },
        ] },
        #{ kind: "checkbox", id: "auto", label: "Reconnect automatically", value: this.auto },
        #{ kind: "row", children: [
            #{ kind: "label", text: "Rotation: " + this.rotation + "°" },
            #{ kind: "button", id: "rotate", label: "Rotate" },
        ] },
        #{ kind: "slider", id: "backlight", label: "Backlight", min: 0.0, max: 100.0, value: this.backlight },
        #{ kind: "separator" },
        #{ kind: "label", text: "Sounds from: " + (if this.view == "favs" { "Favourites" } else { folder_name }) },
        #{ kind: "row", children: [
            #{ kind: "button", id: "prev_folder", label: "< Folder" },
            #{ kind: "button", id: "next_folder", label: "Folder >" },
            #{ kind: "button", id: "reload", label: "Reload sounds" },
            #{ kind: "button", id: "toggle_view", label: if this.view == "favs" { "Show folder" } else { "Show favourites" } },
        ] },
    ];
    w += [
        #{ kind: "separator" },
        #{ kind: "heading", text: "Key position" },
        #{ kind: "slider", id: "padding", label: "Space around keys", min: 0.0, max: 40.0, value: s.padding },
        #{ kind: "slider", id: "offset_x", label: "Move left / right", min: -40.0, max: 40.0, value: s.offset_x },
        #{ kind: "slider", id: "offset_y", label: "Move up / down", min: -40.0, max: 40.0, value: s.offset_y },
    ];
    w += [
        #{ kind: "heading", text: "Key look" },
        #{ kind: "slider", id: "roundness", label: "Roundness %", min: 0.0, max: 50.0, value: s.roundness },
        #{ kind: "slider", id: "border_width", label: "Border width", min: 0.0, max: 12.0, value: s.border_width },
        #{ kind: "slider", id: "text_size", label: "Text size %", min: 50.0, max: 200.0, value: s.text_size },
        #{ kind: "checkbox", id: "rainbow", label: "Give each sound its own colour", value: s.rainbow },
        #{ kind: "checkbox", id: "color_favs", label: "Show favourites in their own colour", value: s.color_favs },
        #{ kind: "row", children: [
            #{ kind: "color", id: "fav_color", label: "Favourites", value: s.fav_color },
        ] },
        #{ kind: "slider", id: "hold_ms", label: "Hold to favourite (ms)", min: 200.0, max: 2000.0, value: s.hold_ms },
        #{ kind: "row", children: [
            #{ kind: "color", id: "sound_color", label: "Sound keys", value: s.sound_color },
            #{ kind: "color", id: "playing_color", label: "Playing", value: s.playing_color },
            #{ kind: "color", id: "text_color", label: "Text", value: s.text_color },
        ] },
        #{ kind: "row", children: [
            #{ kind: "color", id: "nav_color", label: "Prev / Next", value: s.nav_color },
            #{ kind: "color", id: "stop_color", label: "Stop", value: s.stop_color },
            #{ kind: "color", id: "empty_color", label: "Empty keys", value: s.empty_color },
        ] },
        #{ kind: "row", children: [
            #{ kind: "color", id: "background", label: "Background", value: s.background },
            #{ kind: "color", id: "border", label: "Border", value: s.border },
            #{ kind: "color", id: "pressed", label: "Pressed border", value: s.pressed },
        ] },
        #{ kind: "button", id: "reset_style", label: "Reset look to defaults" },
    ];
    let l = this.lockscreen;
    w += [
        #{ kind: "separator" },
        #{ kind: "heading", text: "Lock screen" },
        #{ kind: "checkbox", id: "lock_follow_system", label: "Lock the ScreenKey when the computer locks", value: l.follow_system },
        #{ kind: "label", text: "Computer locked now: " + (if session_locked() { "yes" } else { "no" }) +
                               "    ScreenKey locked: " + (if this.locked { "yes" } else { "no" }) },
        #{ kind: "file", id: "lock_image", label: "Picture (none = the system's lock screen / wallpaper)", value: l.image },
        #{ kind: "checkbox", id: "lock_clock", label: "Show the clock", value: l.clock },
        #{ kind: "row", children: [
            #{ kind: "button", id: "lock_cycle_24h", label: "Clock: " + choice_name(l.clock_24h, "24-hour", "12-hour") },
            #{ kind: "button", id: "lock_cycle_seconds", label: "Seconds: " + choice_name(l.seconds, "shown", "hidden") },
        ] },
        #{ kind: "slider", id: "lock_dim", label: "Darken picture %", min: 0.0, max: 90.0, value: l.dim },
        #{ kind: "button", id: "lock_test", label: if this.manual_lock { "Unlock the ScreenKey" } else { "Lock the ScreenKey now (test)" } },
    ];
    w += [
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
    w.push(#{ kind: "checkbox", id: "pick", label: "Pick by pressing its key on the ScreenKey (instead of playing)", value: this.pick });
    w.push(#{ kind: "text", id: "edit_label", label: "Label (blank = file name)", value: label });
    w.push(#{ kind: "row", children: [
        #{ kind: "color", id: "edit_color", label: "Colour", value: color },
        #{ kind: "button", id: "edit_reset", label: "Reset this sound" },
        #{ kind: "button", id: "edit_fav", label: if is_favorite(path) { "Unfavourite" } else { "Favourite" } },
    ] });
    w
}

fn on_ui(id, value) {
    let style_colors = ["sound_color", "playing_color", "text_color", "nav_color", "stop_color",
                        "empty_color", "background", "border", "pressed", "fav_color"];
    let style_numbers = ["padding", "offset_x", "offset_y", "roundness", "border_width", "text_size", "hold_ms"];

    if style_colors.contains(id) || style_numbers.contains(id) || id == "rainbow" || id == "color_favs" {
        this.style[id] = value;
        this.save_style();
        return;
    }
    if id == "reset_style" {
        this.style = default_style();
        this.save_style();
        return;
    }
    if id == "lock_cycle_24h" || id == "lock_cycle_seconds" {
        let key = if id == "lock_cycle_24h" { "clock_24h" } else { "seconds" };
        this.lockscreen[key] = next_choice(this.lockscreen[key]);
        this.save_lock();
        return;
    }
    if id == "lock_test" {
        this.manual_lock = !this.manual_lock;
        return;
    }
    if id.starts_with("lock_") {
        this.lockscreen[id.sub_string(5)] = value;
        this.save_lock();
        return;
    }
    if id == "port" {
        this.port = value;
        store_set("port", value);
        return;
    }
    if id == "connect" {
        this.disconnect("");
        this.tries = 0;
        this.auto = true;
        store_set("auto", true);
        this.connect();
        return;
    }
    if id == "disconnect" {
        this.auto = false;
        store_set("auto", false);
        this.disconnect("");
        return;
    }
    if id == "auto" {
        this.auto = value;
        store_set("auto", value);
        return;
    }
    if id == "backlight" {
        this.backlight = value;
        store_set("backlight", value);
        if this.state == "connected" {
            this.send_json(`{"method":"setBacklight","parameters":{"level":${int(value)}}}`);
        }
        return;
    }
    if id == "prev_folder" || id == "next_folder" {
        this.view = "folder";
        let n = folders().len();
        if n > 0 {
            if id == "next_folder" {
                this.folder = (this.folder + 1) % n;
            } else {
                this.folder = (this.folder + n - 1) % n;
            }
            store_set("folder", this.folder);
            this.load_sounds();
        }
        return;
    }
    if id == "rotate" {
        this.rotation = (this.rotation + 90) % 360;
        store_set("rotation", this.rotation);
        this.faces = #{};
        this.downs = #{};
        this.page = 0;
        this.dirty = true;
        this.screen_dirty = true;
        return;
    }
    if id == "toggle_view" {
        this.view = if this.view == "favs" { "folder" } else { "favs" };
        this.load_sounds();
        return;
    }
    if id == "reload" {
        this.load_sounds();
        return;
    }
    if id == "edit_prev" || id == "edit_next" {
        let n = this.sounds.len();
        if n > 0 {
            if id == "edit_next" { this.edit = (this.edit + 1) % n; } else { this.edit = (this.edit + n - 1) % n; }
        }
        return;
    }
    if id == "pick" {
        this.pick = value;
        return;
    }
    if id == "edit_label" {
        this.set_custom("label", value);
        return;
    }
    if id == "edit_color" {
        this.set_custom("color", value);
        return;
    }
    if id == "edit_fav" && this.sounds.len() > 0 {
        toggle_favorite(this.sounds[this.edit]);
        this.dirty = true;
        return;
    }
    if id == "edit_reset" && this.sounds.len() > 0 {
        this.custom.remove(file_name(this.sounds[this.edit]));
        store_set("custom", this.custom);
        this.dirty = true;
    }
}
