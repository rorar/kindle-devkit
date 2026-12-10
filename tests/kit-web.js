/* tests/kit-web.js - tests of appkit.js (touch, buttons, loading screen) in
 * node, with a small stand-in for the page and a virtual clock.
 *
 *   node tests/kit-web.js package/appkit/web/appkit.js [APP.JS INDEX.HTML]
 *
 * With APP.JS and INDEX.HTML it also loads the app page of kindle-devkit on
 * top of the kit and checks its reset, quick action and remember controls.
 *
 * Prints one line per check and ends with code 1 if a check fails.
 */
"use strict";
var vm = require("vm");
var fs = require("fs");

var source = fs.readFileSync(process.argv[2], "utf8");
var pass = 0, failed = 0;

function check(name, ok) {
    if (ok) { pass++; console.log("ok   - kit: " + name); } else { failed++; console.log("FAIL - kit: " + name); }
}

// page builds a fresh page with the kit loaded and returns its parts.
// opts.session sets AK_SESSION; opts.i18n sets AK_I18N; opts.app {js, html}
// creates the elements with an id of html and runs js after the kit.
function page(opts) {
    opts = opts || {};
    var clock = 1000000, timers = [], seq = 0, ids = {}, scrolls = [], requests = [];
    var docCapture = {}, docBubble = {}, winListeners = {};

    function Elem(tag, id) {
        this.tagName = tag;
        this.id = id || "";
        this.className = "";
        this.listeners = {};
        this.attrs = {};
        this.textContent = "";
        this.html = "";
        this.all = [];
        this.scrollTop = 0;
        this.clientHeight = 0;
        if (id) { ids[id] = this; }
    }
    // innerHTML builds child elements with id, class, other attributes and
    // parentNode, enough for getElementsByTagName and the scroll box.
    Object.defineProperty(Elem.prototype, "innerHTML", {
        get: function () { return this.html; },
        set: function (v) {
            var re = /<(\/?)([a-zA-Z]+)([^>]*)>/g, ar, m, a, el, stack = [this];
            this.html = v;
            this.all = [];
            while ((m = re.exec(v)) !== null) {
                if (m[1]) { if (stack.length > 1) { stack.pop(); } continue; }
                el = new Elem(m[2].toUpperCase());
                ar = /([a-zA-Z-]+)="([^"]*)"/g;
                while ((a = ar.exec(m[3])) !== null) {
                    if (a[1] === "id") { el.id = a[2]; ids[a[2]] = el; }
                    else if (a[1] === "class") { el.className = a[2]; }
                    else { el.attrs[a[1]] = a[2].replace(/&quot;/g, '"').replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&"); }
                }
                el.parentNode = stack[stack.length - 1];
                this.all.push(el);
                if (!/^(IMG|BR|INPUT)$/.test(el.tagName)) { stack.push(el); }
            }
        }
    });
    Elem.prototype.addEventListener = function (type, fn) { (this.listeners[type] = this.listeners[type] || []).push(fn); };
    Elem.prototype.getAttribute = function (n) { return this.attrs.hasOwnProperty(n) ? this.attrs[n] : null; };
    Elem.prototype.setAttribute = function (n, v) { this.attrs[n] = String(v); };
    Elem.prototype.appendChild = function (c) { if (c.id) { ids[c.id] = c; } };
    Elem.prototype.getElementsByTagName = function (tag) {
        return this.all.filter(function (e) { return e.tagName === tag.toUpperCase(); });
    };
    Elem.prototype.dispatchEvent = function (ev) { dispatch(this, ev); };

    function run(list, ev) { var i; for (i = 0; list && i < list.length; i++) { list[i](ev); } }
    function dispatch(target, ev) {
        ev.target = target;
        run(docCapture[ev.type], ev);
        run(target.listeners[ev.type], ev);
        run(docBubble[ev.type], ev);
        run(winListeners[ev.type], ev);
    }

    var body = new Elem("BODY", "body");
    var document = {
        body: body,
        getElementById: function (id) { return ids[id] || null; },
        createElement: function (tag) { return new Elem(tag.toUpperCase()); },
        addEventListener: function (type, fn, capture) {
            var m = capture ? docCapture : docBubble;
            (m[type] = m[type] || []).push(fn);
        },
        createEvent: function () {
            return { initMouseEvent: function (type) { this.type = type; this.screenX = 0; this.screenY = 0; this.which = 1; },
                     preventDefault: function () { this.defaultPrevented = true; } };
        }
    };
    var window = {
        pageYOffset: 0, innerHeight: 1000, AK_SESSION: opts.session || null, AK_I18N: opts.i18n || { en: {} },
        scrollTo: function (x, y) { scrolls.push(y); window.pageYOffset = y; },
        addEventListener: function (type, fn) { (winListeners[type] = winListeners[type] || []).push(fn); }
    };
    function FakeDate() { this.t = clock; }
    FakeDate.prototype.getTime = function () { return this.t; };
    // XMLHttpRequest records each request; the test answers with
    // requests[i].answer(status, object).
    function FakeXHR() { this.readyState = 0; }
    FakeXHR.prototype.open = function (method, url) { this.url = url; };
    FakeXHR.prototype.send = function () { requests.push(this); };
    FakeXHR.prototype.answer = function (status, obj) {
        this.readyState = 4;
        this.status = status;
        this.responseText = obj === null ? "" : JSON.stringify(obj);
        this.onreadystatechange();
    };
    var ctx = {
        window: window, document: document, Date: FakeDate, XMLHttpRequest: FakeXHR,
        encodeURIComponent: encodeURIComponent, unescape: unescape,
        setTimeout: function (fn, ms) { seq++; timers.push({ id: seq, at: clock + (ms || 0), fn: fn }); return seq; },
        clearTimeout: function (id) { timers = timers.filter(function (t) { return t.id !== id; }); }
    };
    vm.createContext(ctx);
    vm.runInContext(source + "\nthis.AK = AK;", ctx);
    if (opts.app) {
        var idre = /<([a-zA-Z]+)[^>]*\bid="([^"]+)"/g, im;
        while ((im = idre.exec(opts.app.html)) !== null) { if (!ids[im[2]]) { new Elem(im[1].toUpperCase(), im[2]); } }
        vm.runInContext(opts.app.js, ctx);
    }

    function advance(ms) {
        var end = clock + ms, next;
        for (;;) {
            timers.sort(function (a, b) { return a.at - b.at || a.id - b.id; });
            next = timers[0];
            if (!next || next.at > end) { break; }
            timers.shift();
            clock = next.at;
            next.fn();
        }
        clock = end;
    }
    function mouse(type, target, x, y, extra) {
        var ev = { type: type, screenX: x, screenY: y, which: type === "mouseup" ? 0 : 1, prevented: false,
                   preventDefault: function () { ev.prevented = true; } }, k;
        for (k in extra || {}) { if (extra.hasOwnProperty(k)) { ev[k] = extra[k]; } }
        dispatch(target, ev);
        return ev;
    }
    // tap(id) presses an element like a finger and lets the press run.
    function tap(id) {
        var el = ids[id];
        if (!el) { return false; }
        mouse("mousedown", el, 100, 500);
        mouse("mouseup", el, 100, 500);
        advance(300);
        return true;
    }
    return { AK: ctx.AK, Elem: Elem, body: body, window: window, scrolls: scrolls, advance: advance,
             mouse: mouse, ids: ids, requests: requests, tap: tap };
}

// ------------------------------------------------------------ buttons

(function () {
    var p = page(), b = new p.Elem("BUTTON", "b"), n = 0, down;
    p.AK.bindPress(b, function () { n++; });
    down = p.mouse("mousedown", b, 100, 500);
    check("mousedown on a button prevents focus and click", down.prevented);
    check("a pressed button is marked", /pressed/.test(b.className));
    p.advance(500);
    check("a button does nothing before the finger lifts", n === 0);
    p.mouse("mouseup", b, 102, 505);
    p.advance(200);
    check("a tap runs the button once on mouseup", n === 1 && !/pressed/.test(b.className));
    check("a tap does not scroll", p.scrolls.length === 0);
}());

(function () {
    var p = page(), b = new p.Elem("BUTTON", "b"), n = 0;
    p.AK.bindPress(b, function () { n++; });
    p.mouse("mousedown", b, 100, 800);
    p.mouse("mousemove", b, 100, 780);
    check("a move below 30 px keeps the press", /pressed/.test(b.className) && p.scrolls.length === 0);
    p.mouse("mousemove", b, 100, 700);
    check("a move of 30 px or more scrolls with the finger", p.scrolls[0] === 100);
    check("a swipe unmarks the button", !/pressed/.test(b.className));
    p.mouse("mouseup", b, 100, 600);
    p.advance(300);
    check("a swipe that starts on a button does not press it", n === 0);
    check("on mouseup the page stands where the finger left it", p.window.pageYOffset === 200);
}());

(function () {
    var p = page(), b = new p.Elem("BUTTON", "b"), n = 0;
    p.AK.bindPress(b, function () { n++; });
    p.AK.setActive(b, false);
    p.mouse("mousedown", b, 0, 0);
    p.mouse("mouseup", b, 0, 0);
    p.advance(300);
    check("an inactive button ignores taps", n === 0);
    p.AK.setActive(b, true);
    check("the test hook press() taps like a finger", p.AK.press(b) && (p.advance(300), n === 1));
}());

// ------------------------------------------------------------ scrolling

(function () {
    var p = page();
    p.mouse("mousedown", p.body, 100, 900);
    p.mouse("mousemove", p.body, 100, 850);
    p.mouse("mousemove", p.body, 100, 800);
    p.mouse("mousemove", p.body, 100, 750);
    check("the page moves at most every 100 ms", p.scrolls.length === 1 && p.scrolls[0] === 50);
    p.advance(100);
    check("after 100 ms the page catches up with the finger", p.scrolls.length === 2 && p.scrolls[1] === 150);
    p.mouse("mouseup", p.body, 100, 700);
    check("mouseup puts the page where the finger is", p.window.pageYOffset === 200);
    p.mouse("mousedown", p.body, 100, 300);
    p.mouse("mousemove", p.body, 100, 600);
    p.mouse("mouseup", p.body, 100, 700);
    check("the page does not scroll above the top", p.window.pageYOffset === 0);
}());

(function () {
    var p = page(), ev;
    p.mouse("mousedown", p.body, 100, 800);
    ev = p.mouse("mousewheel", p.body, 100, 800, { wheelDeltaY: -120 });
    check("the wheel tick of a swipe is cancelled", ev.prevented);
    p.mouse("mouseup", p.body, 100, 800);
    check("a wheel tick without moves scrolls 75 % of a screen", p.window.pageYOffset === 750);
    p.mouse("mousedown", p.body, 100, 300);
    p.mouse("mousewheel", p.body, 100, 300, { wheelDeltaY: 120 });
    p.mouse("mouseup", p.body, 100, 300);
    check("a wheel tick up scrolls back up", p.window.pageYOffset === 0);
    ev = p.mouse("mousewheel", p.body, 0, 0, { wheelDeltaY: -120 });
    check("a wheel without a finger keeps the default", !ev.prevented);
    p.mouse("mousedown", p.body, 100, 800);
    p.mouse("mousewheel", p.body, 100, 800, { wheelDeltaY: -120 });
    p.mouse("mousemove", p.body, 100, 600);
    p.mouse("mouseup", p.body, 100, 500);
    check("with moves after the tick the page follows the finger", p.window.pageYOffset === 300);
}());

(function () {
    var p = page(), input = new p.Elem("INPUT", "in");
    p.mouse("mousedown", input, 100, 800);
    p.mouse("mousemove", input, 100, 600);
    p.mouse("mouseup", input, 100, 600);
    check("text fields keep the normal mouse", p.scrolls.length === 0);
    p.AK.dialog("<div>x</div>", function () {});
    p.mouse("mousedown", p.body, 100, 800);
    p.mouse("mousemove", p.body, 100, 500);
    p.mouse("mouseup", p.body, 100, 500);
    check("an open dialog blocks page scroll", p.scrolls.length === 0);
    p.AK.closeDialog();
    p.mouse("mousedown", p.body, 100, 800);
    p.mouse("mousemove", p.body, 100, 500);
    p.mouse("mouseup", p.body, 100, 500);
    check("after the dialog the page scrolls again", p.window.pageYOffset === 300);
}());

// ------------------------------------------------------------ loading screen

(function () {
    var p = page(), lost = 0, box, dots;
    p.AK.init({ appId: "x", name: "Test App", icon: "icons/app.png", lostAfter: 10000,
                onLost: function () { lost++; } });
    box = p.ids["ak-loading"];
    check("init with a name shows the loading screen", box && !/hidden/.test(box.className) && p.AK.isLoading());
    check("while loading, the body hides the page (class ak-busy)", /(^| )ak-busy( |$)/.test(p.body.className));
    check("the loading screen has icon and name", /icons\/app\.png/.test(box.innerHTML) && /Test App/.test(box.innerHTML));
    dots = p.ids["ak-dots"];
    check("the dots start at step 0", dots.className === "ldots step0");
    p.advance(600);
    check("after 600 ms one dot grows (class step1)", dots.className === "ldots step1");
    p.advance(1200);
    check("the dots grow one after another and start again", dots.className === "ldots step3" && (p.advance(600), dots.className === "ldots step0"));
    p.mouse("mousedown", p.body, 100, 800);
    p.mouse("mousemove", p.body, 100, 500);
    p.mouse("mouseup", p.body, 100, 500);
    check("the loading screen blocks page scroll", p.scrolls.length === 0);
    check("no error during the first seconds", p.AK.offline() === false && lost === 0);
    p.AK.online();
    check("the first answer hides the loading screen", /hidden/.test(box.className) && !p.AK.isLoading() &&
          !/ak-busy/.test(p.body.className));
    p.advance(20000);
    check("after an answer the timeout does not fire", lost === 0);
    check("a lost server after an answer shows the error at once", p.AK.offline() === true);
}());

(function () {
    var p = page(), lost = 0;
    p.AK.init({ appId: "x", name: "Test App", lostAfter: 10000, onLost: function () { lost++; } });
    p.advance(9900);
    check("no error before 10 s without an answer", lost === 0 && p.AK.isLoading());
    p.advance(200);
    check("after 10 s without an answer the app shows its error", lost === 1 && /hidden/.test(p.ids["ak-loading"].className) &&
          !/ak-busy/.test(p.body.className));
}());

(function () {
    var p = page();
    p.AK.init({ appId: "x" });
    check("without name and icon there is no loading screen", !p.ids["ak-loading"] && !p.AK.isLoading());
}());

// ------------------------------------------------------------ hex

(function () {
    var p = page();
    check("AK.hex encodes ASCII", p.AK.hex("/mnt/us") === "2f6d6e742f7573");
    check("AK.hex encodes UTF-8 bytes", p.AK.hex("/Bücher") === "2f42c3bc63686572");
    check("AK.hex of an empty text is empty", p.AK.hex("") === "");
}());

// ------------------------------------------------------------ kit texts

(function () {
    var p = page({ i18n: { en: { "kit.save": "Save", "kit.folderMore": "First {1}", "app.save": "App save" },
                           de: { "kit.save": "Speichern" } } });
    check("kt reads kit.* texts", p.AK.kt("save") === "Save" && p.AK.t("save") === "App save");
    check("kt fills placeholders", p.AK.kt("folderMore", 200) === "First 200");
    p.AK.setLang("de");
    check("kt follows the language and falls back to English",
          p.AK.kt("save") === "Speichern" && p.AK.kt("folderMore", 5) === "First 5" && p.AK.kt("nokey") === "nokey");
}());

// ------------------------------------------------------------ quick actions

(function () {
    var p = page(), saved = null, n = 0, ov;
    p.AK.quickDialog(["start", "stop", "status"], { start: "Start", stop: "Stop <now>" }, ["stop"],
                     function (list) { saved = list; n++; });
    ov = p.ids["ak-overlay"];
    check("quickDialog shows one row per action", p.ids["ak-quick-start"] && p.ids["ak-quick-stop"] && p.ids["ak-quick-status"] &&
          p.AK.dialogOpen());
    check("quickDialog marks the selected actions", /sel/.test(p.ids["ak-quick-stop"].className) &&
          !/sel/.test(p.ids["ak-quick-start"].className) && /box on/.test(ov.innerHTML));
    check("quickDialog uses the labels, escaped, and the name without a label",
          /Stop &lt;now&gt;/.test(ov.innerHTML) && /lname">status</.test(ov.innerHTML));
    p.tap("ak-quick-start");
    check("a tap on a row switches it on", /sel/.test(p.ids["ak-quick-start"].className) && n === 0);
    p.tap("ak-quick-stop");
    check("a second tap switches a row off", !/sel/.test(p.ids["ak-quick-stop"].className));
    p.tap("ak-quick-status");
    p.tap("ak-quick-ok");
    check("Save passes the actions that are on, in list order", n === 1 && saved.join(",") === "start,status" &&
          !p.AK.dialogOpen());
    p.AK.quickDialog(["a", "b"], {}, ["a"], function () { n++; });
    p.mouse("mousedown", p.ids["ak-quick-b"], 100, 800);
    p.mouse("mousemove", p.ids["ak-quick-b"], 100, 700);
    p.mouse("mouseup", p.ids["ak-quick-b"], 100, 700);
    p.advance(300);
    check("a swipe over a row does not switch it", !/sel/.test(p.ids["ak-quick-b"].className));
    p.tap("ak-quick-cancel");
    check("Cancel closes without saving", n === 1 && !p.AK.dialogOpen());
    p.AK.quickDialog(["a"], {}, [], function (list) { saved = list; });
    p.tap("ak-quick-ok");
    check("Save with nothing on passes an empty list", saved.length === 0);
}());

// ------------------------------------------------------------ folder picker

(function () {
    var p = page({ session: { port: 45000, token: "abc" } }), picked = null, r, box, ok;
    function last() { return p.requests[p.requests.length - 1]; }
    function path(req) { var m = /\/api\/([^?]*)\?(?:p=([0-9a-f]*)&)?t=abc&/.exec(req.url); return m ? m[1] + ":" + (m[2] || "") : req.url; }
    p.AK.folderPicker("/mnt/us/Bücher", function (x) { picked = x; });
    check("folderPicker asks the server for the start folder (hex)", path(last()) === "dirs:2f6d6e742f75732f42c3bc63686572");
    check("folderPicker shows a loading line and an inactive choose button",
          /class="dline">loading</.test(p.ids["ak-overlay"].innerHTML) && /inactive/.test(p.ids["ak-folder-ok"].className));
    p.tap("ak-folder-ok");
    check("choose does nothing before the list is there", picked === null && p.AK.dialogOpen());
    r = p.requests.length;
    last().answer(400, { ok: false, error: "path" });
    check("an unreadable start folder falls back to /mnt/us", p.requests.length === r + 1 && path(last()) === "dirs:");
    last().answer(200, { ok: true, path: "/mnt/us", parent: null, dirs: ["documents", "music"], more: false });
    check("the list shows the subfolders", p.ids["ak-folder-0"] && p.ids["ak-folder-1"] &&
          /documents/.test(p.ids["ak-overlay"].innerHTML) && !/inactive/.test(p.ids["ak-folder-ok"].className));
    check("at /mnt/us the up button is inactive", /inactive/.test(p.ids["ak-folder-up"].className));
    box = p.ids["ak-folder-list"];
    check("the list is a scroll box with a fixed height", /ak-scroll/.test(box.className) && /height:400px/.test(box.attrs.style));
    p.tap("ak-folder-0");
    check("a tap on a folder opens it", path(last()) === "dirs:" + p.AK.hex("/mnt/us/documents"));
    last().answer(200, { ok: true, path: "/mnt/us/documents", parent: "/mnt/us",
                         dirs: ["a", "b", "c", "d", "e", "f", "g", "h"], more: true });
    check("below /mnt/us the up button is active", !/inactive/.test(p.ids["ak-folder-up"].className));
    check("more than the limit shows a note", /class="dhint">folderMore</.test(p.ids["ak-overlay"].innerHTML));
    box = p.ids["ak-folder-list"];
    p.mouse("mousedown", p.ids["ak-folder-2"], 100, 900);
    p.mouse("mousemove", p.ids["ak-folder-2"], 100, 850);
    p.mouse("mousemove", p.ids["ak-folder-2"], 100, 780);
    p.mouse("mouseup", p.ids["ak-folder-2"], 100, 780);
    p.advance(300);
    check("a swipe in the list scrolls the list, not the page", box.scrollTop === 120 && p.scrolls.length === 0);
    check("a swipe in the list opens no folder", path(last()) === "dirs:" + p.AK.hex("/mnt/us/documents"));
    box.clientHeight = 400;
    p.mouse("mousedown", p.ids["ak-folder-3"], 100, 900);
    p.mouse("mousewheel", p.ids["ak-folder-3"], 100, 900, { wheelDeltaY: -120 });
    p.mouse("mouseup", p.ids["ak-folder-3"], 100, 900);
    check("a wheel tick in the list moves 75 % of the list", box.scrollTop === 420 && p.scrolls.length === 0);
    p.tap("ak-folder-up");
    check("up asks for the parent folder", path(last()) === "dirs:" + p.AK.hex("/mnt/us"));
    r = last();
    p.tap("ak-folder-1");
    check("a tap while loading still works on the shown list", path(last()) === "dirs:" + p.AK.hex("/mnt/us/documents/b"));
    r.answer(200, { ok: true, path: "/mnt/us", parent: null, dirs: ["x"], more: false });
    check("an older answer is ignored", /fpath">\/mnt\/us\/documents</.test(p.ids["ak-overlay"].innerHTML) &&
          !/>x</.test(p.ids["ak-overlay"].innerHTML));
    last().answer(500, null);
    check("a folder that cannot be read keeps the list and shows an error",
          p.ids["ak-folder-0"] && /class="dline">folderError</.test(p.ids["ak-overlay"].innerHTML) &&
          /fpath">\/mnt\/us\/documents</.test(p.ids["ak-overlay"].innerHTML));
    p.tap("ak-folder-ok");
    check("choose passes the shown folder and closes", picked === "/mnt/us/documents" && !p.AK.dialogOpen());
}());

(function () {
    var p = page({ session: { port: 45000, token: "abc" } }), picked = null, req;
    p.AK.folderPicker("", function (x) { picked = x; }, { action: "folders" });
    req = p.requests[0];
    check("folderPicker without start asks for /mnt/us, with its own action", /\/api\/folders\?t=abc&/.test(req.url));
    p.tap("ak-folder-cancel");
    req.answer(200, { ok: true, path: "/mnt/us", parent: null, dirs: [], more: false });
    check("cancel closes, and a late answer does not open it again", !p.AK.dialogOpen() && picked === null);
}());

// ------------------------------------------------------------ app page of kindle-devkit

if (process.argv[3]) {
    (function () {
        var appJs = fs.readFileSync(process.argv[3], "utf8"), html = fs.readFileSync(process.argv[4], "utf8");
        var p = page({ session: { port: 45000, token: "abc" }, app: { js: appJs, html: html } }), n, ov;
        var st = { ok: true, "package": "0.5.0", lang: "en", lang_setting: "auto", system_lang: "en_US", awake: false,
                   infinite: false, label: "", left_s: null, until_hm: "", until_day: "", ended: "", now_hm: "12:00",
                   battery: 65, charging: false, battery_min: "15", wifi_ip: "", ssh: false, ssh_port: "", light: 15,
                   light_max: 24, light_user: null, light_dimmed: false, light_awake: "keep", light_dim_after: "off",
                   light_dim: "0", touch_detect: true, remember: "off", autostart: false, no_autostart: false,
                   quick_actions: "awake-4h,awake-off" };
        function last() { return p.requests[p.requests.length - 1]; }
        function path() { return last().url.replace(/^http:\/\/127\.0\.0\.1:45000\/api\//, "").replace(/[?&]t=abc&n=[0-9]+$/, ""); }
        check("app: the page asks for the status first", path() === "status");
        last().answer(200, st);
        check("app: the quick actions row names the chosen actions",
              /awake-4h/.test(p.ids["s-quick"].textContent) && /awake-off/.test(p.ids["s-quick"].textContent));
        check("app: the remember row shows off", /sel/.test(p.ids["c-remember-off"].className) && !/sel/.test(p.ids["c-remember-on"].className));
        n = p.requests.length;
        p.tap("b-reset");
        ov = p.ids["ak-overlay"];
        check("app: the reset button opens a question, nothing happens yet", p.AK.dialogOpen() && p.ids["d-rs-yes"] && p.requests.length === n);
        check("app: the confirm button sits below a block of fixed least height",
              ov.innerHTML.indexOf('class="ptext"') >= 0 && ov.innerHTML.indexOf('class="ptext"') < ov.innerHTML.indexOf('id="d-rs-yes"'));
        p.tap("d-rs-no");
        check("app: cancel closes the question without a request", !p.AK.dialogOpen() && p.requests.length === n);
        p.tap("b-reset");
        p.tap("d-rs-yes");
        check("app: confirm asks the server for reset", path() === "reset" && !p.AK.dialogOpen());
        last().answer(200, st);
        p.tap("b-quick");
        check("app: the quick dialog marks the chosen actions",
              /sel/.test(p.ids["ak-quick-awake-4h"].className) && /sel/.test(p.ids["ak-quick-awake-off"].className) &&
              !/sel/.test(p.ids["ak-quick-awake-1h"].className) && p.ids["ak-quick-ui-restart"]);
        p.tap("ak-quick-awake-1h");
        p.tap("ak-quick-awake-off");
        p.tap("ak-quick-ok");
        check("app: Save sends the choice in list order", path() === "quick?v=awake-1h,awake-4h");
        last().answer(200, st);
        p.tap("b-quick");
        p.tap("ak-quick-awake-4h");
        p.tap("ak-quick-awake-off");
        p.tap("ak-quick-ok");
        check("app: nothing chosen sends off", path() === "quick?v=off");
        last().answer(200, st);
        p.tap("c-remember-on");
        check("app: remember on sends set remember", path() === "set?k=remember&v=on");
        last().answer(500, { ok: false, error: "autostart" });
        check("app: a job that cannot be written shows a note", /errAutostart/.test(p.ids.note.textContent) && !/hidden/.test(p.ids.note.className));
    }());
}

console.log("kit-web: " + pass + " passed, " + failed + " failed");
process.exit(failed ? 1 : 0);
