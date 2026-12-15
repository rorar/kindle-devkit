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
    var clock = 1000000, timers = [], seq = 0, ids = {}, scrolls = [], requests = [], scripts = [], reloads = [];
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
    Elem.prototype.appendChild = function (c) {
        if (c.id) { ids[c.id] = c; }
        c.parentNode = this;
        if (c.tagName === "SCRIPT") { scripts.push(c); }
    };
    Elem.prototype.removeChild = function (c) { c.parentNode = null; c.removed = true; };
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
        name: opts.windowName || "",
        location: { reload: function (force) { reloads.push({ at: clock, force: force, name: window.name }); } },
        scrollTo: function (x, y) { scrolls.push(y); window.pageYOffset = y; },
        addEventListener: function (type, fn) { (winListeners[type] = winListeners[type] || []).push(fn); }
    };
    function FakeDate(v) { this.t = v === undefined ? clock : v; }
    FakeDate.prototype.getTime = function () { return this.t; };
    ["getFullYear", "getMonth", "getDate", "getHours", "getMinutes"].forEach(function (m) {
        FakeDate.prototype[m] = function () { return new Date(this.t)[m](); };
    });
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
    // opts.kindle: the kindle object of mesquite (appmgr callbacks, chrome).
    var starts = [];
    if (opts.kindle) { ctx.kindle = { appmgr: { start: function (u) { starts.push(u); } }, messaging: { sendMessage: function () {} } }; }
    vm.createContext(ctx);
    vm.runInContext(source + "\nthis.AK = AK;", ctx);
    if (opts.app) {
        var idre = /<([a-zA-Z]+)[^>]*\bid="([^"]+)"/g, im, bodyClass = /<body class="([^"]*)"/.exec(opts.app.html);
        if (bodyClass) { body.className = bodyClass[1]; }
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
    // loadScript(i, session) lets the i-th script that the page added
    // load: session.js with this AK_SESSION, or a missing file (null).
    function loadScript(i, sess) {
        var el = scripts[i];
        if (!el) { return false; }
        if (sess === null) { el.onerror(); return true; }
        window.AK_SESSION = sess;
        el.onload();
        return true;
    }
    return { AK: ctx.AK, Elem: Elem, body: body, window: window, scrolls: scrolls, advance: advance,
             mouse: mouse, ids: ids, requests: requests, tap: tap, scripts: scripts, reloads: reloads,
             loadScript: loadScript, now: function () { return clock; }, kindle: ctx.kindle, starts: starts,
             // timerCount() is the number of timers still set (a timer that
             // sets itself again never reaches 0).
             timerCount: function () { return timers.length; },
             // appmgrd closes the app (pause) and opens it again (go).
             pauseApp: function () { if (ctx.kindle.appmgr.onpause) { ctx.kindle.appmgr.onpause(); } },
             goApp: function () { if (ctx.kindle.appmgr.ongo) { ctx.kindle.appmgr.ongo(); } } };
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

// ------------------------------------------------------------ long dialogs

(function () {
    var p = page(), ov, rows = "", i, n = 0, ev;
    for (i = 0; i < 30; i++) { rows += p.AK.button("r" + i, "Row " + i, "", "row-" + i); }
    p.AK.dialog('<div class="dtitle">Settings</div>' + rows, function () { n++; });
    ov = p.ids["ak-overlay"];
    check("the dialog overlay is a scroll box", /(^| )ak-scroll( |$)/.test(ov.className));
    p.mouse("mousedown", p.ids["row-20"], 100, 900);
    p.mouse("mousemove", p.ids["row-20"], 100, 700);
    p.mouse("mouseup", p.ids["row-20"], 100, 500);
    p.advance(300);
    check("a swipe in a long dialog scrolls the dialog, not the page", ov.scrollTop === 400 && p.scrolls.length === 0);
    check("a swipe that starts on a dialog button presses nothing", n === 0);
    ov.clientHeight = 1000;
    p.mouse("mousedown", p.ids["row-25"], 100, 800);
    ev = p.mouse("mousewheel", p.ids["row-25"], 100, 800, { wheelDeltaY: -120 });
    p.mouse("mouseup", p.ids["row-25"], 100, 800);
    check("a wheel tick in a dialog is cancelled and moves it 75 % of its height", ev.prevented && ov.scrollTop === 1150);
    p.tap("row-3");
    check("a tap in a scrolled dialog presses its button", n === 1);
    p.AK.dialog('<div class="dtitle">Settings</div>' + rows, function () {});
    check("a redraw with the same title keeps the scroll position", ov.scrollTop === 1150);
    p.AK.dialog('<div class="dtitle">Other</div>' + rows, function () {});
    check("another dialog starts at the top", ov.scrollTop === 0);
    ov.scrollTop = 300;
    p.AK.closeDialog();
    p.AK.dialog('<div class="dtitle">Other</div>' + rows, function () {});
    check("a dialog opened again starts at the top", ov.scrollTop === 0);
    p.AK.dialog('<div class="dtitle">Box</div><div id="inner" class="ak-scroll"><button id="in-b">x</button></div>', function () {});
    p.mouse("mousedown", p.ids["in-b"], 100, 900);
    p.mouse("mousemove", p.ids["in-b"], 100, 800);
    p.mouse("mouseup", p.ids["in-b"], 100, 700);
    check("a scroll box inside a dialog scrolls first", p.ids.inner.scrollTop === 200 && ov.scrollTop === 0);
    p.AK.quickDialog(["a", "b", "c"], {}, [], function () {});
    ov.scrollTop = 250;
    p.tap("ak-quick-b");
    check("quickDialog: a checkbox keeps the scroll position", ov.scrollTop === 250 && /sel/.test(p.ids["ak-quick-b"].className));
}());

(function () {
    var p = page({ session: { port: 1, token: "a", autotest: "scroll-500,scroll-40" } });
    p.AK.init({ appId: "x" });
    p.AK.dialog('<div class="dtitle">T</div>', function () {});
    p.advance(4100);
    check("autotest scroll-N scrolls the open dialog, not the page", p.ids["ak-overlay"].scrollTop === 500 && p.scrolls.length === 0);
    p.AK.closeDialog();
    p.advance(3000);
    check("autotest scroll-N without a dialog scrolls the page", p.window.pageYOffset === 40);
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

(function () {
    // The page has the loading screen in its HTML (body class ak-busy).
    var p = page(), box = new p.Elem("DIV", "ak-loading"), dots = new p.Elem("TABLE", "ak-dots"), title = new p.Elem("DIV", "ak-ltitle");
    box.className = "loading";
    dots.className = "ldots step0";
    title.textContent = "Test App";
    p.body.className = "ak-busy";
    p.AK.init({ appId: "x", name: "Test App" });
    check("a loading screen in the HTML is kept, not drawn again", p.AK.isLoading() && box.html === "" && /ak-busy/.test(p.body.className) &&
          !/hidden/.test(box.className) && title.textContent === "Test App");
    p.advance(600);
    check("the dots of the HTML loading screen step too", dots.className === "ldots step1");
    p.AK.online();
    check("the first answer ends the HTML loading screen", !/ak-busy/.test(p.body.className) && /hidden/.test(box.className));
    var q = page(), b2 = new q.Elem("DIV", "ak-loading"), t2 = new q.Elem("DIV", "ak-ltitle");
    new q.Elem("TABLE", "ak-dots");
    t2.textContent = "Old";
    q.body.className = "ak-busy";
    q.AK.init({ appId: "x" });
    check("body class ak-busy alone starts the loading state", q.AK.isLoading() && b2.html === "" && t2.textContent === "Old");
}());

// ------------------------------------------------------------ pause and resume

// Finger test 2026-12-13: a closed app stays paused; opening it again
// brought back the old page (no loading screen), and kindle-tailscale
// showed "No connection to the app" until the first answer, because the
// paused page's requests had failed while its server was stopped.
function busy(p) { return /(^| )ak-busy( |$)/.test(p.body.className) && !/hidden/.test(p.ids["ak-loading"].className); }

(function () {
    var p = page({ kindle: true, session: { port: 45000, token: "abc" } }), lost = 0, shown = 0, got = [];
    p.AK.init({ appId: "x", name: "Test App", lostAfter: 10000, onLost: function () { lost++; },
                onShow: function () { shown++; } });
    check("pause: the kit registers onpause and ongo of mesquite",
          typeof p.kindle.appmgr.onpause === "function" && typeof p.kindle.appmgr.ongo === "function");
    p.goApp();
    p.AK.online();
    check("pause: the first go after loading does not show the loading screen again", !busy(p) && !p.AK.isLoading() && shown === 1);
    p.pauseApp();
    check("pause: closing the app covers the page with the loading screen at once", busy(p) && p.AK.isLoading());
    p.AK.api("status", function (d, code) { got.push(code); });
    check("pause: requests of the paused page wait (none goes out)", p.requests.length === 0 && got.length === 0);
    check("pause: no connection error while paused", p.AK.offline() === false);
    p.AK.online();
    check("pause: a late answer does not uncover the paused page", busy(p));
    p.advance(120000);
    check("pause: no timeout while paused, however long", lost === 0 && busy(p));
    p.goApp();
    check("go: the page comes back with the loading screen", busy(p) && p.AK.isLoading() && shown === 2);
    check("go: the waiting request goes out", p.requests.length === 1 && /\/api\/status\?t=abc&_=/.test(p.requests[0].url));
    p.advance(5000);
    check("go: a failed request in the first seconds shows no error", p.AK.offline() === false && lost === 0 && busy(p));
    p.requests[0].answer(200, { ok: true });
    p.AK.online();
    check("go: the first answer ends the loading screen", !busy(p) && got.length === 1 && got[0] === 200);
}());

(function () {
    // mesquite without onpause: every go after the first one shows the
    // loading screen until the first answer.
    var p = page({ kindle: true }), lost = 0;
    p.AK.init({ appId: "x", name: "Test App", lostAfter: 10000, onLost: function () { lost++; } });
    p.goApp();
    p.AK.online();
    p.goApp();
    check("go: without a pause, a second go shows the loading screen", busy(p) && p.AK.isLoading());
    p.advance(10100);
    check("go: after lostAfter without an answer the error shows", lost === 1 && !busy(p));
}());

(function () {
    // An app without a loading screen keeps its page on pause and go.
    var p = page({ kindle: true });
    p.AK.init({ appId: "x" });
    p.pauseApp();
    p.goApp();
    check("pause: an app without a loading screen gets none on pause and go", !p.ids["ak-loading"] && !p.AK.isLoading());
}());

(function () {
    // A request that waits for its answer has reached the server: the app
    // is still connecting, not lost (kindle-tailscale on a busy Kindle).
    var p = page({ session: { port: 45000, token: "abc" } }), lost = 0;
    p.AK.init({ appId: "x", name: "Test App", lostAfter: 10000, onLost: function () { lost++; } });
    p.AK.api("status", function () {});
    p.advance(10500);
    check("connecting: a request still waiting keeps the loading screen after lostAfter", lost === 0 && busy(p) && p.AK.offline() === false);
    p.advance(19000);
    check("connecting: not lost before three times lostAfter", lost === 0);
    p.advance(1000);
    check("connecting: three times lostAfter is the limit", lost === 1 && !busy(p));
}());

// ------------------------------------------------------------ links

(function () {
    var p = page({ kindle: true }), backs = 0, links = [{ label: "Code", url: "https://github.com/rorar/kindle-devkit" }];
    function draw() {
        backs++;
        p.AK.dialog('<div class="dtitle">Info</div>' + p.AK.linkButtons(links), function (a) { p.AK.linkAction(a, links, draw); });
    }
    draw();
    check("links: a link is a button with its name and address", p.ids["ak-link-0"] && /Code/.test(p.ids["ak-overlay"].innerHTML) &&
          /class="lurl">https:\/\/github\.com\/rorar\/kindle-devkit</.test(p.ids["ak-overlay"].innerHTML));
    p.tap("ak-link-0");
    check("links: a tap asks first and opens nothing yet", p.ids["ak-link-ok"] && p.starts.length === 0 &&
          /linkHint/.test(p.ids["ak-overlay"].innerHTML));
    p.tap("ak-link-cancel");
    check("links: Cancel goes back to the dialog, nothing opens", backs === 2 && p.starts.length === 0 && p.ids["ak-link-0"]);
    p.tap("ak-link-0");
    p.tap("ak-link-ok");
    check("links: Open starts the Kindle's browser with the address", p.starts.length === 1 &&
          p.starts[0] === "app://com.lab126.browser?view=https://github.com/rorar/kindle-devkit" && backs === 3);
    check("links: outside the Kindle openUrl says no", page().AK.openUrl("https://x") === false);
}());

// Links in a text (AK.linkText): the words of a notice open a file of the
// repository, with the same question as the link buttons.
(function () {
    var R = "https://github.com/rorar/kindle-devkit", p = page({ kindle: true }), backs = 0, other = 0, ov, ev;
    var list = [{ label: "Code", url: R }], files = p.AK.repoLinks(R);
    function draw() {
        backs++;
        p.AK.dialog('<div class="dtitle">Info</div><div class="dtext">' +
            p.AK.linkText("x 1.0 · [MIT license](license) · <b> & [Changes](changes) · [gone](nope)", files) + "</div>" +
            '<div class="dtext">' + p.AK.linkText("[Third-party parts](third): [NOTICE.md](notice), [THIRD_PARTY.md](third)", files) +
            "</div>" + p.AK.linkButtons(list),
            function (a) { if (!p.AK.linkAction(a, list, draw) && !p.AK.linkAction(a, files, draw)) { other++; } });
    }
    check("links in text: repoLinks names LICENSE, NOTICE.md, THIRD_PARTY.md and CHANGELOG.md on main",
          files.license === R + "/blob/main/LICENSE" && files.notice === R + "/blob/main/NOTICE.md" &&
          files.third === R + "/blob/main/THIRD_PARTY.md" && files.changes === R + "/blob/main/CHANGELOG.md" &&
          p.AK.repoFile(R, "README.md") === R + "/blob/main/README.md");
    draw();
    ov = p.ids["ak-overlay"].innerHTML;
    check("links in text: the words are an inline link button, the rest is escaped text",
          /x 1\.0 · <button type="button" class="ilink" data-a="ak-link:license" id="ak-link-license">MIT license<\/button> · &lt;b&gt; &amp; /.test(ov) &&
          p.ids["ak-link-changes"] && p.ids["ak-link-notice"] && !/\[|\]\(/.test(ov));
    check("links in text: a name without address stays plain text", /· gone</.test(ov) && !/ak-link:nope/.test(ov));
    check("links in text: a name that comes again gets its own id", p.ids["ak-link-third"] && p.ids["ak-link-third-2"] &&
          !p.ids["ak-link-third-3"]);
    check("links in text: never disabled", !/disabled/.test(ov));
    ev = p.mouse("mousedown", p.ids["ak-link-license"], 100, 500);
    check("links in text: mousedown takes no focus and marks the words", ev.prevented && /pressed/.test(p.ids["ak-link-license"].className));
    p.mouse("mousemove", p.ids["ak-link-license"], 100, 460);
    p.mouse("mouseup", p.ids["ak-link-license"], 100, 460);
    p.advance(300);
    check("links in text: a swipe that starts on the words opens nothing", !p.ids["ak-link-ok"] && backs === 1 && other === 0);
    p.mouse("mousedown", p.ids["ak-link-license"], 100, 500);
    p.mouse("mouseup", p.ids["ak-link-license"], 120, 520);
    p.advance(300);
    check("links in text: a tap (less than 30 px) asks first and opens nothing yet",
          p.ids["ak-link-ok"] && p.starts.length === 0 && /blob\/main\/LICENSE</.test(p.ids["ak-overlay"].innerHTML));
    p.tap("ak-link-cancel");
    check("links in text: Cancel goes back, the ids are the same again", backs === 2 && p.starts.length === 0 &&
          p.ids["ak-link-third-2"] && !/ak-link-third-3/.test(p.ids["ak-overlay"].innerHTML));
    p.tap("ak-link-changes");
    p.tap("ak-link-ok");
    check("links in text: Open starts the browser with CHANGELOG.md", p.starts.length === 1 &&
          p.starts[0] === "app://com.lab126.browser?view=" + R + "/blob/main/CHANGELOG.md" && backs === 3);
    p.tap("ak-link-third-2");
    p.tap("ak-link-ok");
    check("links in text: the second THIRD_PARTY.md opens the same file", p.starts[1] === "app://com.lab126.browser?view=" + R + "/blob/main/THIRD_PARTY.md");
    p.tap("ak-link-0");
    p.tap("ak-link-ok");
    check("links in text: the link buttons of the same dialog still work", p.starts[2] === "app://com.lab126.browser?view=" + R && other === 0);
    check("links in text: linkAction says false for another action or an unknown name",
          p.AK.linkAction("close", files, draw) === false && p.AK.linkAction("ak-link:nope", files, draw) === false &&
          p.AK.linkAction("ak-link:license", list, draw) === false && p.AK.linkAction("ak-link:5", list, draw) === false);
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

// ------------------------------------------------------------ updates (kit 3)

(function () {
    var p = page({ session: { port: 45000, token: "abc" }, i18n: JSON.parse("{\"en\":{\"kit.updAvailable\":\"Update available: {1}\",\"kit.updInstall\":\"Install now\",\"kit.updWifi\":\"No Wi-Fi\",\"kit.updDone\":\"Updated to {1}.\",\"kit.updFailed\":\"The update to {1} did not work.\",\"kit.updBack\":\"{1} is installed again\",\"kit.updWhyHealth\":\"no answer\"}}") });
    var cell = new p.Elem("DIV", "upd"), done = 0, u, s, last;
    function lastReq() { return p.requests[p.requests.length - 1]; }
    s = { package: "0.7.0", update: { enabled: true, state: "none" } };
    p.AK.updateNote("upd", s, { done: function () { done++; } });
    check("update note: nothing to show is hidden", /hidden/.test(cell.className) && cell.innerHTML === "");
    u = { enabled: true, state: "available", version: "0.7.1", changes: "Added\n\n- One <b>thing</b>\n- Two\n- Three\n- Four\n- Five", from: "0.7.0" };
    p.AK.updateNote("upd", { package: "0.7.0", update: u }, { done: function () { done++; } });
    check("update banner: an offered version shows as one line, without the text of what is new", !/hidden/.test(cell.className) &&
          /Update available: 0\.7\.1/.test(cell.innerHTML) && !/thing/.test(cell.innerHTML));
    check("update banner: buttons Install now and What is new", p.ids["ak-upd-changes"] && p.ids["ak-upd-install"] &&
          /next/.test(p.ids["ak-upd-install"].className));
    p.tap("ak-upd-changes");
    check("What is new shows all lines in a dialog, escaped", p.AK.dialogOpen() && /Five/.test(p.ids["ak-overlay"].innerHTML) &&
          /One &lt;b&gt;thing/.test(p.ids["ak-overlay"].innerHTML));
    p.tap("ak-upd-back");
    check("Close ends the dialog", !p.AK.dialogOpen());
    p.tap("ak-upd-install");
    last = lastReq();
    check("Install now asks update-install", /\/api\/update-install\?t=abc&_=/.test(last.url));
    last.answer(409, { ok: false, error: "wifi" });
    check("a refusal says why (no Wi-Fi)", p.AK.dialogOpen() && /No Wi-Fi/.test(p.ids["ak-overlay"].innerHTML) && done === 1);
    p.tap("ak-upd-why-ok");
    check("OK closes the reason", !p.AK.dialogOpen());
    p.AK.updateNote("upd", { package: "0.7.0", update: { enabled: true, state: "available", version: "0.7.2", from: "0.7.0", changes: "" } }, {});
    check("without what is new only Install now shows (device, 2026-12-14)", p.ids["ak-upd-install"] && !/ak-upd-changes/.test(cell.innerHTML));
    p.AK.updateNote("upd", { package: "0.7.0", update: { enabled: true, state: "failed", version: "0.7.1", from: "0.7.0", error: "health" } }, {});
    check("a failed update says why and that the old version is back", /did not work/.test(cell.innerHTML) &&
          /no answer/.test(cell.innerHTML) && /0\.7\.0 is installed again/.test(cell.innerHTML) && p.ids["ak-upd-retry"] && p.ids["ak-upd-ok"]);
    p.tap("ak-upd-ok");
    check("OK on the note asks update-dismiss", /\/api\/update-dismiss\?/.test(lastReq().url));
    check("no reload while the version stays", p.reloads.length === 0);
    p.AK.updateNote("upd", { package: "0.7.1", update: { enabled: true, state: "updated", version: "0.7.1" } }, {});
    check("a new version under the page loads the page again", p.reloads.length === 1);
}());

(function () {
    var p = page({ session: { port: 45000, token: "abc" } }), done = 0, last;
    function lastReq() { return p.requests[p.requests.length - 1]; }
    var s = { package: "0.7.0", update: { enabled: true, state: "none", auto: "check", interval: "weekly", checked: 0 } };
    p.AK.updateDialog(s, { done: function () { done++; } });
    check("update dialog: automatic update and how often, the setting selected",
          /sel/.test(p.ids["ak-upd-auto-check"].className) && /sel/.test(p.ids["ak-upd-interval-weekly"].className) &&
          !/inactive/.test(p.ids["ak-upd-interval-daily"].className));
    p.tap("ak-upd-auto-install");
    last = lastReq();
    check("a tap sets update_auto", /\/api\/update-set\?k=update_auto&v=install&t=abc/.test(last.url));
    last.answer(200, { ok: true, update: { enabled: true, state: "none", auto: "off", interval: "weekly" } });
    check("with update_auto=off the interval is inactive", /inactive/.test(p.ids["ak-upd-interval-daily"].className) && done === 1);
    var n = p.requests.length;
    p.tap("ak-upd-interval-daily");
    check("an inactive interval ignores taps", p.requests.length === n);
    p.tap("ak-upd-check");
    last = lastReq();
    check("Check now asks update-check", /\/api\/update-check\?/.test(last.url));
    last.answer(202, { ok: true, update: { enabled: true, state: "none", auto: "off", interval: "weekly", checking: true } });
    p.advance(2100);
    last = lastReq();
    check("the dialog asks update-status until the check ended", /\/api\/update-status\?/.test(last.url));
    last.answer(200, { ok: true, update: { enabled: true, state: "available", version: "0.7.1", auto: "off", interval: "weekly", checked: 1797000000, checking: false } });
    check("then it offers the version with Install now", p.ids["ak-upd-d-install"] && p.AK.dialogOpen());
    p.tap("ak-upd-d-install");
    lastReq().answer(202, { ok: true, update: { enabled: true, state: "running", version: "0.7.1" } });
    check("a started install closes the dialog", !p.AK.dialogOpen());
}());

// ------------------------------------------------------------ cancel callbacks

(function () {
    var p = page({ session: { port: 45000, token: "abc" } }), c = 0, picked = 0;
    p.AK.langDialog({ setting: "auto", systemLang: "en_US", title: "L", autoLabel: "A", cancel: "C",
                      onPick: function () { picked++; }, onCancel: function () { c++; } });
    p.tap("ak-lang-cancel");
    check("langDialog: Cancel calls onCancel and closes", c === 1 && picked === 0 && !p.AK.dialogOpen());
    p.AK.langDialog({ setting: "auto", systemLang: "en_US", title: "L", autoLabel: "A", cancel: "C",
                      onPick: function () { picked++; }, onCancel: function () { c++; } });
    p.tap("ak-lang-auto");
    check("langDialog: a pick does not call onCancel", c === 1 && picked === 1);
    p.AK.langDialog({ setting: "auto", systemLang: "en_US", title: "L", autoLabel: "A", cancel: "C", onPick: function () {} });
    check("langDialog: Cancel without onCancel still closes", p.tap("ak-lang-cancel") && !p.AK.dialogOpen());
    p.AK.quickDialog(["a"], {}, [], function () { picked++; }, { onCancel: function () { c++; } });
    p.tap("ak-quick-cancel");
    check("quickDialog: Cancel calls onCancel", c === 2 && picked === 1 && !p.AK.dialogOpen());
    p.AK.quickDialog(["a"], {}, [], function () { picked++; }, { onCancel: function () { c++; } });
    p.tap("ak-quick-ok");
    check("quickDialog: Save does not call onCancel", c === 2 && picked === 2);
    p.AK.folderPicker("", function () { picked++; }, { onCancel: function () { c++; } });
    p.tap("ak-folder-cancel");
    check("folderPicker: Cancel calls onCancel, also before the list is there", c === 3 && picked === 2 && !p.AK.dialogOpen());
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
    check("the up button has the up arrow icon", /id="ak-folder-up"><img class="ficon" src="icons\/up\.svg" alt="">/.test(p.ids["ak-overlay"].innerHTML));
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

// ------------------------------------------------------------ folder picker: new folder and rename

(function () {
    var p = page({ session: { port: 45000, token: "abc" } }), ov, n;
    function last() { return p.requests[p.requests.length - 1]; }
    function url() { return last().url.replace(/^http:\/\/127\.0\.0\.1:45000\/api\//, "").replace(/[?&]t=abc&_=[0-9]+$/, ""); }
    p.AK.folderPicker("", function () {}, {});
    last().answer(200, { ok: true, path: "/mnt/us", parent: null, fixed: true, dirs: ["documents"], more: false });
    check("folderPicker without edit has no New folder and Rename", !p.ids["ak-folder-new"] && !p.ids["ak-folder-rename"]);
    p.tap("ak-folder-cancel");

    p.AK.folderPicker("/mnt/us", function () {}, { edit: true });
    last().answer(200, { ok: true, path: "/mnt/us", parent: null, fixed: true, dirs: ["documents"], more: false });
    ov = p.ids["ak-overlay"];
    check("edit: New folder and Rename buttons with icons", p.ids["ak-folder-new"] && p.ids["ak-folder-rename"] &&
          /icons\/folder-new\.svg/.test(ov.innerHTML) && /icons\/edit\.svg/.test(ov.innerHTML));
    check("edit: Rename is inactive at /mnt/us", /inactive/.test(p.ids["ak-folder-rename"].className) &&
          !/inactive/.test(p.ids["ak-folder-new"].className));
    n = p.requests.length;
    p.tap("ak-folder-rename");
    check("edit: an inactive Rename does nothing", p.requests.length === n && !p.ids["ak-folder-name"]);
    p.tap("ak-folder-new");
    check("edit: New folder shows a name field and the folder", p.ids["ak-folder-name"] && p.ids["ak-folder-name"].attrs.value === "" &&
          /fpath">\/mnt\/us</.test(p.ids["ak-overlay"].innerHTML));
    p.ids["ak-folder-name"].value = "../x";
    p.tap("ak-folder-name-ok");
    check("edit: a bad name shows an error and sends nothing", p.requests.length === n && /folderNameBad/.test(p.ids["ak-overlay"].innerHTML) &&
          p.ids["ak-folder-name"].attrs.value === "../x");
    p.ids["ak-folder-name"].value = "";
    p.tap("ak-folder-name-ok");
    check("edit: an empty name shows an error", p.requests.length === n && /folderNameEmpty/.test(p.ids["ak-overlay"].innerHTML));
    p.ids["ak-folder-name"].value = new Array(42).join("\u00fc");
    p.tap("ak-folder-name-ok");
    check("edit: a name over 40 characters shows an error and sends nothing", p.requests.length === n &&
          /folderNameLong/.test(p.ids["ak-overlay"].innerHTML));
    p.ids["ak-folder-name"].value = "Hörbücher";
    p.tap("ak-folder-name-ok");
    check("edit: Create asks mkdir with folder and name in hex", url() === "mkdir?p=" + p.AK.hex("/mnt/us") + "&n=" + p.AK.hex("Hörbücher"));
    last().answer(409, { ok: false, error: "exists" });
    check("edit: an existing name shows its error and keeps the field", /folderExists/.test(p.ids["ak-overlay"].innerHTML) &&
          p.ids["ak-folder-name"].attrs.value === "Hörbücher");
    p.tap("ak-folder-name-ok");
    last().answer(200, { ok: true, path: "/mnt/us/Hörbücher" });
    check("edit: after Create the picker opens the new folder", url() === "dirs?p=" + p.AK.hex("/mnt/us/Hörbücher"));
    last().answer(200, { ok: true, path: "/mnt/us/Hörbücher", parent: "/mnt/us", fixed: false, dirs: [], more: false });
    check("edit: Rename is active below /mnt/us", !/inactive/.test(p.ids["ak-folder-rename"].className) &&
          /fpath">\/mnt\/us\/Hörbücher</.test(p.ids["ak-overlay"].innerHTML));
    p.tap("ak-folder-rename");
    check("edit: Rename shows the name of the folder", p.ids["ak-folder-name"].attrs.value === "Hörbücher");
    n = p.requests.length;
    p.ids["ak-folder-name"].value = "Hörbücher";
    p.tap("ak-folder-name-ok");
    check("edit: Rename to the same name only closes the name dialog", p.requests.length === n && /id="ak-folder-rename"/.test(p.ids["ak-overlay"].innerHTML) &&
          !/id="ak-folder-name"/.test(p.ids["ak-overlay"].innerHTML));
    p.tap("ak-folder-rename");
    p.ids["ak-folder-name"].value = "Audio";
    p.tap("ak-folder-name-ok");
    check("edit: Rename asks rename with folder and name", url() === "rename?p=" + p.AK.hex("/mnt/us/Hörbücher") + "&n=" + p.AK.hex("Audio"));
    last().answer(403, { ok: false, error: "fixed" });
    check("edit: a fixed folder shows its error", /folderFixed/.test(p.ids["ak-overlay"].innerHTML));
    p.tap("ak-folder-name-ok");
    last().answer(500, null);
    check("edit: no answer shows a general error", /folderFailed/.test(p.ids["ak-overlay"].innerHTML));
    p.tap("ak-folder-name-ok");
    last().answer(200, { ok: true, path: "/mnt/us/Audio" });
    check("edit: after Rename the picker shows the renamed folder", url() === "dirs?p=" + p.AK.hex("/mnt/us/Audio"));
    last().answer(200, { ok: true, path: "/mnt/us/Audio", parent: "/mnt/us", fixed: false, dirs: [], more: false });
    p.tap("ak-folder-rename");
    p.tap("ak-folder-name-cancel");
    check("edit: Cancel in the name dialog goes back to the list", /id="ak-folder-ok"/.test(p.ids["ak-overlay"].innerHTML) &&
          !/id="ak-folder-name"/.test(p.ids["ak-overlay"].innerHTML) && p.AK.dialogOpen());
    p.AK.folderPicker("/mnt/us/documents", function () {}, { edit: true, mkdirAction: "md", renameAction: "mv" });
    last().answer(200, { ok: true, path: "/mnt/us/documents", parent: "/mnt/us", fixed: true, dirs: [], more: false });
    check("edit: a fixed folder has an inactive Rename", /inactive/.test(p.ids["ak-folder-rename"].className));
    p.tap("ak-folder-new");
    p.ids["ak-folder-name"].value = "x";
    p.tap("ak-folder-name-ok");
    check("edit: mkdirAction replaces the action name", /^md\?/.test(url()));
    check("folderNameError follows ak_valid_name", p.AK.folderNameError("a.b") === "" && p.AK.folderNameError(" a") === "folderNameBad" &&
          p.AK.folderNameError("a.") === "folderNameBad" && p.AK.folderNameError("a|b") === "folderNameBad" &&
          p.AK.folderNameError("a\tb") === "folderNameBad" && p.AK.folderNameError(new Array(41).join("n")) === "" &&
          p.AK.folderNameError(new Array(42).join("n")) === "folderNameLong" && p.AK.folderNameError(new Array(41).join("\u00fc")) === "" &&
          p.AK.folderNameError(new Array(41).join("\ud83d\ude00")) === "" && p.AK.NAME_MAX === 40);
}());

// ------------------------------------------------------------ folder name: character counter

(function () {
    var p = page({ session: { port: 45000, token: "abc" },
                   i18n: { en: { "kit.folderCount": "{1} / {2} characters", "kit.folderNameLong": "Too long. Shorten it to {1} characters." } } });
    var f, c, n;
    function last() { return p.requests[p.requests.length - 1]; }
    p.AK.folderPicker("/mnt/us/x", function () {}, { edit: true });
    last().answer(200, { ok: true, path: "/mnt/us/x", parent: "/mnt/us", fixed: false, dirs: [], more: false });
    p.tap("ak-folder-rename");
    f = p.ids["ak-folder-name"];
    c = p.ids["ak-folder-count"];
    check("counter: shows the characters of the current name", c && /id="ak-folder-count" class="fcount">1 \/ 40 characters</.test(p.ids["ak-overlay"].innerHTML));
    check("counter: the field has no maxlength (the counter and the message say it)", !/maxlength/.test(p.ids["ak-overlay"].innerHTML));
    f.value = "Hörbücher";
    (f.listeners.input || [])[0]();
    check("counter: input updates it, an umlaut counts as one character", c.textContent === "9 / 40 characters" && !/full/.test(c.className));
    f.value = new Array(41).join("\u00fc");
    (f.listeners.keyup || [])[0]();
    check("counter: keyup updates it too; at 40 the counter is marked", c.textContent === "40 / 40 characters" && /full/.test(c.className) && !/over/.test(c.className));
    f.value = new Array(41).join("\u00fc") + "x";
    p.advance(600);
    check("counter: without an event it follows within 500 ms, above 40 marked as over", c.textContent === "41 / 40 characters" && /over/.test(c.className));
    n = p.requests.length;
    p.tap("ak-folder-name-ok");
    check("counter: Save above the limit stays tappable and says how long", p.requests.length === n &&
          /Too long\. Shorten it to 40 characters\./.test(p.ids["ak-overlay"].innerHTML) && !/inactive/.test(p.ids["ak-folder-name-ok"].className));
    check("counter: the text of the field stays after the message", p.ids["ak-folder-name"].attrs.value === f.value);
    p.ids["ak-folder-name"].value = "Neu";
    p.tap("ak-folder-name-ok");
    last().answer(400, { ok: false, error: "long" });
    check("counter: the server answer long shows the same message", /Too long\. Shorten it to 40 characters\./.test(p.ids["ak-overlay"].innerHTML));
}());

// ------------------------------------------------------------ session

// The kept page of 2026-12-13: the page held port 46367 of an earlier
// opening, the new session.js said 40919, and every request went to the
// dead port ("No connection to the app", also after reopening).
function sessionPage(windowName) {
    var p = page({ session: { port: 46367, token: "old", autotest: "", lang: "de" }, windowName: windowName });
    p.got = [];
    p.call = function (path) { p.AK.api(path, function (d, code) { p.got.push({ d: d, code: code }); }); };
    return p;
}
var NEW_SESSION = { port: 40919, token: "new", autotest: "", lang: "de" };

(function () {
    var p = sessionPage();
    p.call("status");
    check("session: requests go to the port of the page's session", /^http:\/\/127\.0\.0\.1:46367\/api\/status\?t=old&_=/.test(p.requests[0].url));
    p.requests[0].answer(0, null);
    check("session: no answer: the kit reads session.js again, past the cache",
          p.scripts.length === 1 && /^session\.js\?_=[0-9]+$/.test(p.scripts[0].src) && p.got.length === 0);
    p.loadScript(0, NEW_SESSION);
    check("session: another session in session.js reloads the page (forced, once)",
          p.reloads.length === 1 && p.reloads[0].force === true && /^ak;(.*;)?reload=[0-9]+(;|$)/.test(p.window.name));
    check("session: the app does not see the failed request while the page reloads", p.got.length === 0);
    check("session: the script element is removed and AK_SESSION is the page's again",
          p.scripts[0].removed === true && p.window.AK_SESSION === p.AK.session);
}());

(function () {
    // The reloaded page still got the old session (session.js from a cache):
    // within 30 s no second reload, the page takes the new session at once.
    var p = sessionPage("ak-reload:" + (1000000 - 5000));
    p.call("status");
    p.requests[0].answer(0, null);
    p.loadScript(0, NEW_SESSION);
    check("session: a second automatic reload within 30 s does not happen", p.reloads.length === 0);
    check("session: instead the request goes again to the new port with the new token",
          p.requests.length === 2 && /^http:\/\/127\.0\.0\.1:40919\/api\/status\?t=new&_=/.test(p.requests[1].url));
    p.requests[1].answer(200, { ok: true, state: "Running" });
    check("session: the app gets the answer of the new server", p.got.length === 1 && p.got[0].code === 200 && p.got[0].d.ok === true);
    check("session: AK.session holds the new port and token", p.AK.session.port === 40919 && p.AK.session.token === "new");
    p.call("status");
    check("session: later requests use the new session", /:40919\/api\/status\?t=new&/.test(p.requests[2].url));
}());

(function () {
    // A loop of page loads that all get the old session: one reload only.
    var name = "", total = 0, i, p;
    for (i = 0; i < 5; i++) {
        p = sessionPage(name);
        p.advance(i * 2000);
        p.call("status");
        p.requests[0].answer(0, null);
        p.loadScript(0, NEW_SESSION);
        total += p.reloads.length;
        name = p.window.name;
    }
    check("session: five loads with a stale session.js reload only once", total === 1);
    p = sessionPage("ak-reload:" + (1000000 - 31000));
    p.call("status");
    p.requests[0].answer(0, null);
    p.loadScript(0, NEW_SESSION);
    check("session: after 30 s an automatic reload is allowed again", p.reloads.length === 1);
}());

(function () {
    var p = sessionPage();
    p.call("status");
    p.requests[0].answer(0, null);
    p.loadScript(0, { port: 46367, token: "old" });
    check("session: same session in session.js: no reload, the app sees the failure",
          p.reloads.length === 0 && p.requests.length === 1 && p.got.length === 1 && p.got[0].code === 0);
    p = sessionPage();
    p.call("status");
    p.requests[0].answer(0, null);
    p.loadScript(0, null);
    check("session: session.js missing (app closed): no reload, the app sees the failure",
          p.reloads.length === 0 && p.got.length === 1 && p.got[0].code === 0);
    p = sessionPage();
    p.call("status");
    p.requests[0].answer(0, null);
    p.advance(2900);
    check("session: no answer from session.js: the app waits up to 3 s", p.got.length === 0);
    p.advance(200);
    check("session: after 3 s the app sees the failure", p.got.length === 1 && p.reloads.length === 0);
    p.loadScript(0, NEW_SESSION);
    check("session: a late load after the 3 s changes nothing", p.got.length === 1 && p.reloads.length === 0);
}());

(function () {
    var p = sessionPage("ak-reload:" + (1000000 - 1000));
    p.call("status");
    p.requests[0].answer(403, { ok: false, error: "token" });
    check("session: a refused token also reads session.js again", p.scripts.length === 1);
    p.loadScript(0, { port: 46367, token: "new" });
    check("session: same port, new token: the request goes again with the new token",
          p.requests.length === 2 && /:46367\/api\/status\?t=new&/.test(p.requests[1].url));
    p.requests[1].answer(0, null);
    check("session: the request goes again only once", p.scripts.length === 1 && p.got.length === 1 && p.got[0].code === 0);
    p = sessionPage();
    p.call("status");
    p.requests[0].answer(403, { ok: false, error: "host" });
    check("session: other refusals do not read session.js", p.scripts.length === 0 && p.got.length === 1 && p.got[0].code === 403);
    p = sessionPage();
    p.call("status");
    p.requests[0].answer(200, { ok: true });
    check("session: a good answer reads nothing", p.scripts.length === 0 && p.got.length === 1);
}());

(function () {
    var p = sessionPage("ak-reload:" + (1000000 - 1000));
    p.call("status");
    p.requests[0].answer(205, null);
    check("reload: answer 205 (app_reload) reloads the page, also within 30 s of an automatic one",
          p.reloads.length === 1 && p.got.length === 0);
    check("reload: a reload asked by the host does not count as automatic", p.window.name === "ak-reload:" + (1000000 - 1000));
    p = sessionPage("ak-reload:" + (1000000 - 1000));
    check("reload: AK.reload() always reloads (button)", p.AK.reload() === true && p.reloads.length === 1 && p.reloads[0].force === true);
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
                   quick_actions: "awake-4h,awake-off", auto_dismiss_dialogs: "off", dialogs_dismissed: 0, dialog_last: "" };
        function last() { return p.requests[p.requests.length - 1]; }
        function path() { return last().url.replace(/^http:\/\/127\.0\.0\.1:45000\/api\//, "").replace(/[?&]t=abc&_=[0-9]+$/, ""); }
        check("app: the page asks for the status first", path() === "status");
        check("app: until the first status only the loading screen shows", /ak-busy/.test(p.body.className) && p.AK.isLoading() &&
              /Kindle Devkit/.test(html) && html.indexOf('id="ak-loading"') < html.indexOf('class="phead"'));
        last().answer(200, st);
        check("app: the first status ends the loading screen", !/ak-busy/.test(p.body.className) && !p.AK.isLoading());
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
        p.advance(1500);
        last().answer(200, st);
        check("app: the dialogs row shows off", /sel/.test(p.ids["c-dialogs-off"].className) && /dialogsSub/.test(p.ids["s-dialogs"].textContent));
        p.tap("c-dialogs-on");
        check("app: dialogs on sends set auto_dismiss_dialogs", path() === "set?k=auto_dismiss_dialogs&v=on");
        st.auto_dismiss_dialogs = "on";
        st.dialogs_dismissed = 2;
        st.dialog_last = "11:02 cloud-not-available-de";
        last().answer(200, st);
        check("app: the dialogs row counts the closed dialogs", /sel/.test(p.ids["c-dialogs-on"].className) &&
              /dialogsLast/.test(p.ids["s-dialogs"].textContent));
        check("app: with a status the Reload button is hidden", /hidden/.test(p.ids["b-reload"].className));
        p.tap("b-info");
        check("app: the info dialog has Reload", p.AK.dialogOpen() && p.ids["d-reload"]);
        check("app: Reload in the info dialog is the filled button with a line that says what it does",
              /next/.test(p.ids["d-reload"].className) && /reloadHelp/.test(p.ids["ak-overlay"].innerHTML));
        check("app: the info dialog links to the repository and the README in the language in use",
              p.ids["ak-link-0"] && /https:\/\/github\.com\/rorar\/kindle-devkit</.test(p.ids["ak-overlay"].innerHTML) &&
              /blob\/main\/README\.md/.test(p.ids["ak-overlay"].innerHTML) && !/README\.de\.md/.test(p.ids["ak-overlay"].innerHTML));
        p.tap("ak-link-1");
        check("app: a link in the info dialog asks before it opens the browser", p.ids["ak-link-ok"] && p.AK.dialogOpen());
        p.tap("ak-link-cancel");
        check("app: Cancel returns to the info dialog", p.ids["d-reload"] && p.ids["ak-link-0"]);
        p.tap("d-reload");
        check("app: Reload in the info dialog reloads the page", p.reloads.length === 1);
        p.tap("d-close");
        // The server is gone and session.js names no other session.
        p.advance(40000);
        last().answer(0, null);
        p.loadScript(p.scripts.length - 1, { port: 45000, token: "abc" });
        check("app: without the server the page says so and shows Reload",
              /lost/.test(p.ids["state-text"].textContent) && !/hidden/.test(p.ids["b-reload"].className) &&
              /reload/.test(p.ids["b-reload"].textContent));
        p.tap("b-reload");
        check("app: the Reload button reloads the page", p.reloads.length === 2);
    }());

    // The power menu has Reload first (the user looked for it there and
    // restarted the whole user interface instead).
    (function () {
        var appJs = fs.readFileSync(process.argv[3], "utf8"), html = fs.readFileSync(process.argv[4], "utf8");
        var p = page({ session: { port: 45000, token: "abc" }, app: { js: appJs, html: html } }), ov, n;
        var st = { ok: true, "package": "0.6.1", lang: "en", awake: false, battery: 65, charging: false, quick_actions: "" };
        function last() { return p.requests[p.requests.length - 1]; }
        last().answer(200, st);
        p.tap("b-power");
        ov = p.ids["ak-overlay"].innerHTML;
        check("app: the power menu starts with Reload, above Restart user interface",
              p.ids["d-pw-reload"] && ov.indexOf('id="d-pw-reload"') < ov.indexOf('id="d-pw-ui"') && /reloadHelp/.test(ov));
        n = p.requests.length;
        p.tap("d-pw-reload");
        check("app: Reload in the power menu reloads the page at once, without a power request",
              p.reloads.length === 1 && p.requests.length === n);
    }());

    // Close and open again (finger test 2026-12-13 evening): the paused page
    // must not show "No connection" from its failed requests, and must come
    // back with the loading screen until the first status.
    (function () {
        var appJs = fs.readFileSync(process.argv[3], "utf8"), html = fs.readFileSync(process.argv[4], "utf8");
        var p = page({ kindle: true, session: { port: 45000, token: "abc" }, app: { js: appJs, html: html } }), n;
        var st = { ok: true, "package": "0.6.1", lang: "en", awake: false, battery: 65, charging: false, quick_actions: "" };
        function last() { return p.requests[p.requests.length - 1]; }
        p.goApp();
        last().answer(200, st);
        check("app: the status shows", !/ak-busy/.test(p.body.className) && !/lost/.test(p.ids["state-text"].textContent));
        p.pauseApp();
        check("app: closing the app covers it with the loading screen", /ak-busy/.test(p.body.className));
        // app_watch stopped the server and removed session.js.
        p.advance(31000);
        last().answer(0, null);
        p.loadScript(p.scripts.length - 1, null);
        n = p.requests.length;
        p.advance(60000);
        check("app: the paused page shows no connection error and sends nothing", !/lost/.test(p.ids["state-text"].textContent) &&
              p.requests.length === n && /hidden/.test(p.ids["b-reload"].className));
        p.goApp();
        check("app: opened again, the page shows the loading screen, not the old page", /ak-busy/.test(p.body.className) && p.AK.isLoading());
        check("app: opened again, the page asks for the status", p.requests.length > n && /\/api\/status\?/.test(last().url));
        p.advance(3000);
        last().answer(200, st);
        check("app: the first status after opening ends the loading screen without an error",
              !/ak-busy/.test(p.body.className) && !/lost/.test(p.ids["state-text"].textContent));
    }());

    // Close and open again (2026-12-13): the paused page held port 45000,
    // the new session.js says 45111. The page finds the new session itself.
    (function () {
        var appJs = fs.readFileSync(process.argv[3], "utf8"), html = fs.readFileSync(process.argv[4], "utf8");
        var p = page({ session: { port: 45000, token: "abc" }, app: { js: appJs, html: html } });
        var st = { ok: true, "package": "0.6.1", lang: "en", awake: false, battery: 65, charging: false, quick_actions: "" };
        function last() { return p.requests[p.requests.length - 1]; }
        last().answer(200, st);
        p.advance(40000);
        last().answer(0, null);
        p.loadScript(p.scripts.length - 1, { port: 45111, token: "def" });
        check("app: a new session after reopening reloads the page once", p.reloads.length === 1);
    }());

    // The info dialog with the real texts (finger test 2026-12-13): the
    // words of the license and notice lines open LICENSE, NOTICE.md,
    // THIRD_PARTY.md and CHANGELOG.md on GitHub, after the question.
    (function () {
        var path = require("path"), appJs = fs.readFileSync(process.argv[3], "utf8"), html = fs.readFileSync(process.argv[4], "utf8");
        var R = "https://github.com/rorar/kindle-devkit/blob/main/";
        function texts() {
            var all = {};
            ["en", "de"].forEach(function (c) {
                all[c] = {};
                [path.join(path.dirname(process.argv[2]), "..", "i18n", c + ".txt"),
                 path.join(path.dirname(process.argv[3]), "..", "..", "i18n", c + ".txt")].forEach(function (f) {
                    fs.readFileSync(f, "utf8").split("\n").forEach(function (l) {
                        var i = l.indexOf("=");
                        if (l.charAt(0) !== "#" && i > 0) { all[c][l.substring(0, i)] = l.substring(i + 1); }
                    });
                });
            });
            return all;
        }
        function open(lang) {
            var p = page({ kindle: true, i18n: texts(), session: { port: 45000, token: "abc" }, app: { js: appJs, html: html } });
            p.requests[p.requests.length - 1].answer(200, { ok: true, "package": "0.6.1", lang: lang, awake: false, battery: 65,
                                                            charging: false, quick_actions: "" });
            p.tap("b-info");
            return p;
        }
        function text(p, id) { return p.ids[id] && p.ids["ak-overlay"].innerHTML.split('id="' + id + '">')[1].split("<")[0]; }
        var p = open("en"), q, ov = p.ids["ak-overlay"].innerHTML;
        check("app: the info dialog links the words MIT license, Changes, Third-party parts, NOTICE.md and THIRD_PARTY.md",
              text(p, "ak-link-license") === "MIT license" && text(p, "ak-link-changes") === "Changes" &&
              text(p, "ak-link-third") === "Third-party parts" && text(p, "ak-link-notice") === "NOTICE.md" &&
              text(p, "ak-link-third-2") === "THIRD_PARTY.md" && /kindle-devkit 0\.6\.1 · /.test(ov));
        check("app: no link marker is left in the info dialog", !/\]\(|\[[A-Z]/.test(ov));
        p.tap("ak-link-license");
        check("app: the license link asks before it opens the browser", p.ids["ak-link-ok"] && p.starts.length === 0 &&
              new RegExp(">" + R.replace(/\./g, "\\.") + "LICENSE<").test(p.ids["ak-overlay"].innerHTML));
        p.tap("ak-link-cancel");
        check("app: Cancel returns to the info dialog with its links", p.ids["d-reload"] && p.ids["ak-link-license"] && p.starts.length === 0);
        [["ak-link-license", "LICENSE"], ["ak-link-notice", "NOTICE.md"], ["ak-link-third", "THIRD_PARTY.md"],
         ["ak-link-third-2", "THIRD_PARTY.md"], ["ak-link-changes", "CHANGELOG.md"], ["ak-link-0", ""]].forEach(function (l, i) {
            p.tap(l[0]);
            p.tap("ak-link-ok");
            check("app: Open on " + l[0] + " starts the browser with " + (l[1] || "the repository"),
                  p.starts[i] === "app://com.lab126.browser?view=" + (l[1] ? R + l[1] : R.replace(/\/blob\/main\/$/, "")) && p.ids["d-reload"]);
        });
        q = open("de");
        check("app: in German the words are Änderungen and MIT-Lizenz, Teile Dritter",
              text(q, "ak-link-changes") === "Änderungen" && text(q, "ak-link-license") === "MIT-Lizenz" &&
              text(q, "ak-link-third") === "Teile Dritter" && text(q, "ak-link-notice") === "NOTICE.md");
    }());
}

// ------------------------------------------------------------ folder picker: the URLs the server gets

// Finger test of kit 2: "New folder" with the name "test" said "This name
// is not allowed". The page added its cache buster as "n", the same name
// as the folder name, and the server took the last one. Each parameter must
// appear once in every URL the page builds. With KIT_URL_LOG=FILE the URLs
// of New folder and Rename are written to FILE ("LABEL URL" per line), and
// tests/run.sh sends them to the real appkit/server.sh.
(function () {
    var p = page({ session: { port: 45000, token: "abc" } }), log = [], i, names, dup = "";
    function last() { return p.requests[p.requests.length - 1]; }
    function create(label, name) {
        p.tap("ak-folder-new");
        p.ids["ak-folder-name"].value = name;
        p.tap("ak-folder-name-ok");
        log.push(label + " " + last().url);
        last().answer(200, { ok: true, path: "/mnt/us/music/" + name });
        last().answer(200, { ok: true, path: "/mnt/us/music/" + name, parent: "/mnt/us/music", fixed: false, dirs: [], more: false });
    }
    p.AK.folderPicker("/mnt/us/music", function () {}, { edit: true });
    last().answer(200, { ok: true, path: "/mnt/us/music", parent: "/mnt/us", fixed: false, dirs: [], more: false });
    create("mkdir-test", "test");
    p.tap("ak-folder-up");
    last().answer(200, { ok: true, path: "/mnt/us/music", parent: "/mnt/us", fixed: false, dirs: ["test"], more: false });
    create("mkdir-Testordner", "Testordner");
    p.tap("ak-folder-rename");
    p.ids["ak-folder-name"].value = "Neue Bücher 2";
    p.tap("ak-folder-name-ok");
    log.push("rename-Testordner " + last().url);
    for (i = 0; i < p.requests.length; i++) {
        names = (p.requests[i].url.split("?")[1] || "").split("&").map(function (kv) { return kv.split("=")[0]; }).sort();
        names.forEach(function (n, j) { if (j && names[j - 1] === n) { dup = p.requests[i].url; } });
    }
    check("every URL of the page names each parameter once (cache buster _, token t)", dup === "" &&
          /&t=abc&_=[0-9]+$/.test(last().url) && /^rename\?p=[0-9a-f]+&n=[0-9a-f]+&t=abc&_=/.test(last().url.replace(/^.*\/api\//, "")));
    if (process.env.KIT_URL_LOG) { fs.writeFileSync(process.env.KIT_URL_LOG, log.join("\n") + "\n"); }
}());

// ------------------------------------------------------------ folder picker: grey icons

// Finger test 2026-12-13: at the top folder "One level up" was grey (dashed,
// grey text), but its arrow stayed black. The styles of appkit.css decide:
// a small matcher for its rules (tag, classes, descendant) finds the
// opacity that the icon of an inactive button gets.
function cssOpacity(css, el) {
    var rules = [], re = /([^{}]+)\{([^}]*)\}/g, m, best = null;
    css = css.replace(/\/\*[\s\S]*?\*\//g, "");
    while ((m = re.exec(css)) !== null) {
        var op = /(?:^|;)\s*opacity\s*:\s*([0-9.]+)/.exec(m[2]);
        if (op) { m[1].split(",").forEach(function (sel) { rules.push({ sel: sel.trim(), v: parseFloat(op[1]) }); }); }
    }
    function fits(node, part) {
        var t = /^([a-z]*)((?:\.[a-zA-Z0-9_-]+)*)$/.exec(part), cls;
        if (!t || !node || !node.tagName) { return false; }
        if (t[1] && t[1].toUpperCase() !== node.tagName) { return false; }
        cls = t[2] ? t[2].substring(1).split(".") : [];
        return cls.every(function (c) { return new RegExp("(^| )" + c + "( |$)").test(node.className); });
    }
    function matches(sel, node) {
        var parts = sel.split(/\s+/), i = parts.length - 1;
        if (/[>+~:\[#]/.test(sel) || !fits(node, parts[i])) { return false; }
        for (i--, node = node.parentNode; i >= 0 && node; node = node.parentNode) { if (fits(node, parts[i])) { i--; } }
        return i < 0;
    }
    function weight(sel) { return (sel.match(/\./g) || []).length * 10 + sel.split(/\s+/).length; }
    rules.forEach(function (r) { if (matches(r.sel, el) && (!best || weight(r.sel) >= weight(best.sel))) { best = r; } });
    return best ? best.v : 1;
}

(function () {
    var css = fs.readFileSync(process.argv[2].replace(/appkit\.js$/, "appkit.css"), "utf8");
    var p = page({ session: { port: 45000, token: "abc" } }), up, upImg, ren, renImg, nw, nwImg;
    function last() { return p.requests[p.requests.length - 1]; }
    function img(btn) { return p.ids["ak-overlay"].all.filter(function (e) { return e.tagName === "IMG" && e.parentNode === btn; })[0]; }
    p.AK.folderPicker("", function () {}, { edit: true });
    last().answer(200, { ok: true, path: "/mnt/us", parent: "", fixed: true, dirs: ["music"], more: false });
    up = p.ids["ak-folder-up"]; upImg = img(up); ren = p.ids["ak-folder-rename"]; renImg = img(ren);
    nw = p.ids["ak-folder-new"]; nwImg = img(nw);
    check("picker: at the top folder One level up is inactive and has its arrow", /inactive/.test(up.className) && upImg && /up\.svg/.test(upImg.attrs.src));
    check("picker: the arrow of an inactive One level up is grey (opacity 0.5 or less)", cssOpacity(css, upImg) <= 0.5);
    check("picker: the pencil of an inactive Rename is grey", /inactive/.test(ren.className) && cssOpacity(css, renImg) <= 0.5);
    check("picker: the icon of an active button stays black", !/inactive/.test(nw.className) && cssOpacity(css, nwImg) === 1);
    p.tap("ak-folder-0");
    last().answer(200, { ok: true, path: "/mnt/us/music", parent: "/mnt/us", fixed: false, dirs: [], more: false });
    up = p.ids["ak-folder-up"];
    check("picker: below the top the arrow is black again", !/inactive/.test(up.className) && cssOpacity(css, img(up)) === 1);
}());

// ------------------------------------------------------------ update UX (kit 3.1)

// cssProp(css, el, prop): the value of prop that the rules of appkit.css
// give el (the same small matcher as cssOpacity: tag, classes,
// descendants; the rule with more classes wins).
function cssProp(css, el, prop) {
    var rules = [], re = /([^{}]+)\{([^}]*)\}/g, m, best = null;
    css = css.replace(/\/\*[\s\S]*?\*\//g, "");
    while ((m = re.exec(css)) !== null) {
        var v = new RegExp("(?:^|;)\\s*" + prop + "\\s*:\\s*([^;]+)").exec(m[2]);
        if (v) { m[1].split(",").forEach(function (sel) { rules.push({ sel: sel.trim(), v: v[1].trim() }); }); }
    }
    function fits(node, part) {
        var t = /^([a-z]*)((?:\.[a-zA-Z0-9_-]+)*)$/.exec(part), cls;
        if (!t || !node || !node.tagName) { return false; }
        if (t[1] && t[1].toUpperCase() !== node.tagName) { return false; }
        cls = t[2] ? t[2].substring(1).split(".") : [];
        return cls.every(function (c) { return new RegExp("(^| )" + c + "( |$)").test(node.className); });
    }
    function matches(sel, node) {
        var parts = sel.split(/\s+/), i = parts.length - 1;
        if (/[>+~:\[#]/.test(sel) || !fits(node, parts[i])) { return false; }
        for (i--, node = node.parentNode; i >= 0 && node; node = node.parentNode) { if (fits(node, parts[i])) { i--; } }
        return i < 0;
    }
    function weight(sel) { return (sel.match(/\./g) || []).length * 10 + sel.split(/\s+/).length; }
    rules.forEach(function (r) { if (matches(r.sel, el) && (!best || weight(r.sel) >= weight(best.sel))) { best = r; } });
    return best ? best.v : null;
}

// The real kit texts (English and German) and icons.
var KIT_DIR = process.argv[2].replace(/web\/appkit\.js$/, "");
function catalog(code) {
    var o = {};
    fs.readFileSync(KIT_DIR + "i18n/" + code + ".txt", "utf8").split("\n").forEach(function (l) {
        var m = /^([A-Za-z0-9_.-]+)=(.*)$/.exec(l);
        if (m) { o[m[1]] = m[2]; }
    });
    return o;
}
var KIT_I18N = { en: catalog("en"), de: catalog("de") };
var KIT_CSS = fs.readFileSync(KIT_DIR + "web/appkit.css", "utf8");
function uxPage(lang) { return page({ session: { port: 45000, token: "abc", lang: lang || "en" }, i18n: KIT_I18N }); }
function within(p, root, tag) { return root.all.filter(function (e) { return e.tagName === tag; }); }
function iconOf(root, btn) { return root.all.filter(function (e) { return e.tagName === "IMG" && e.parentNode === btn; })[0]; }
function iconName(img) { var m = img && /^icons\/([a-z-]+)\.svg$/.exec(img.attrs.src || ""); return m ? m[1] : ""; }
function iconExists(n) { return !!n && fs.existsSync(KIT_DIR + "web/icons/" + n + ".svg"); }
function lastReq(p) { return p.requests[p.requests.length - 1]; }

// Every button of the update banner and of "App updates" (except the
// segmented settings): text centered by appkit.css, a kit icon that exists.
function centredWithIcons(root) {
    var bad = [];
    within(null, root, "BUTTON").forEach(function (b) {
        if (/(^| )seg( |$)/.test(b.className)) { return; }
        var img = iconOf(root, b);
        if (cssProp(KIT_CSS, b, "text-align") !== "center" || !iconExists(iconName(img))) { bad.push(b.id || b.className); }
    });
    return bad;
}

(function () {
    var p = uxPage("de"), u, ov, b;
    u = { enabled: true, state: "available", version: "0.8.0", from: "0.7.1", changes: "- Neu", auto: "check", interval: "weekly", checked: 1797000000 };
    p.AK.setLang("de");
    p.AK.updateDialog({ package: "0.7.1", update: u }, {});
    ov = p.ids["ak-overlay"];
    check("App updates (de): Was ist neu has the notes icon, Jetzt prüfen the search icon, Jetzt installieren the download icon",
          iconName(iconOf(ov, p.ids["ak-upd-d-changes"])) === "notes" && /Was ist neu/.test(p.ids["ak-upd-d-changes"].innerHTML || ov.innerHTML) &&
          iconName(iconOf(ov, p.ids["ak-upd-check"])) === "search" && /Jetzt prüfen/.test(ov.innerHTML) &&
          iconName(iconOf(ov, p.ids["ak-upd-d-install"])) === "download");
    check("App updates: every button has centred text and a kit icon (" + centredWithIcons(ov).join(" ") + ")", centredWithIcons(ov).length === 0);
    p.AK.updateDialog({ package: "0.7.1", update: { enabled: true, state: "failed", version: "0.8.0", from: "0.7.1", error: "health", auto: "check", interval: "weekly" } }, {});
    check("App updates after a failed update: Try again with the retry icon, all centred",
          iconName(iconOf(p.ids["ak-overlay"], p.ids["ak-upd-d-retry"])) === "retry" && centredWithIcons(p.ids["ak-overlay"]).length === 0);
    p.AK.closeDialog();
    var cell = new p.Elem("DIV", "upd"), states = [
        { state: "available", version: "0.8.0", changes: "x" }, { state: "failed", version: "0.8.0", error: "install" },
        { state: "updated", version: "0.8.0", changes: "x" }, { state: "none", pending: "restart-device", pending_version: "0.8.0" },
        { state: "none", pending: "restart-app", pending_version: "0.8.0" }];
    b = [];
    states.forEach(function (st) {
        st.enabled = true;
        p.AK.updateNote("upd", { package: "0.7.1", update: st }, {});
        b = b.concat(centredWithIcons(cell));
    });
    check("update banner: every button has centred text and a kit icon, in every state", b.length === 0);
    check("CSS: the label of an icon button is centred also as a plain button", cssProp(KIT_CSS, { tagName: "BUTTON", className: "ibtn", parentNode: null }, "text-align") === "center");
}());

(function () {
    var p = uxPage(), cell = new p.Elem("DIV", "upd"), s, img;
    function bannerIcon() { return iconName(cell.all.filter(function (e) { return e.tagName === "IMG" && /ubicon/.test(e.className); })[0]); }
    function show(u, pkg) { u.enabled = true; p.AK.updateNote("upd", { package: pkg || "0.7.1", update: u }, {}); }
    show({ state: "none" });
    check("banner: nothing to say, nothing shown", /hidden/.test(cell.className) && cell.innerHTML === "");
    show({ state: "available", version: "0.8.0", from: "0.7.1", changes: "- a" });
    check("banner available: download state icon, one line, Install (black) and What is new, no notice",
          bannerIcon() === "upd-available" && /Update available: 0\.8\.0/.test(cell.innerHTML) && /next/.test(p.ids["ak-upd-install"].className) &&
          p.ids["ak-upd-changes"] && !/unotice/.test(cell.innerHTML));
    show({ state: "available", version: "0.8.0", from: "0.7.1", action: "restart-device", reason: "The kernel module changed." });
    check("banner available with restart-device: the notice before the install, black, with the reason",
          /class="unotice"/.test(cell.innerHTML) && /After this update, restart the Kindle\./.test(cell.innerHTML) &&
          /The kernel module changed\./.test(cell.innerHTML) && /icons\/attention\.svg/.test(cell.innerHTML) &&
          cssProp(KIT_CSS, { tagName: "DIV", className: "unotice", parentNode: null }, "background") === "#000");
    show({ state: "available", version: "0.8.0", from: "0.7.1", action: "restart-app" });
    check("banner available with restart-app: its own notice", /After this update, restart the app\./.test(cell.innerHTML));
    show({ state: "available", version: "0.8.0", from: "0.7.1", action: "" });
    check("banner: a missing or empty action is none (no notice)", !/unotice/.test(cell.innerHTML));
    show({ state: "running", version: "0.8.0", action: "restart-device" });
    check("banner running: wait icon, the line, no button, the notice stays", bannerIcon() === "state-wait" &&
          /Updating to 0\.8\.0/.test(cell.innerHTML) && cell.getElementsByTagName("BUTTON").length === 0 && /unotice/.test(cell.innerHTML));
    show({ state: "failed", version: "0.8.0", from: "0.7.1", error: "health" });
    check("banner failed: failed icon, the reason, Try again (retry icon) and OK", bannerIcon() === "upd-failed" &&
          /did not work/.test(cell.innerHTML) && /did not answer/.test(cell.innerHTML) &&
          iconName(iconOf(cell, p.ids["ak-upd-retry"])) === "retry" && iconName(iconOf(cell, p.ids["ak-upd-ok"])) === "check");
    show({ state: "updated", version: "0.8.0" });
    check("banner updated: ok icon, OK", bannerIcon() === "state-ok" && /Updated to 0\.8\.0/.test(cell.innerHTML) && p.ids["ak-upd-ok"]);
    show({ state: "updated", version: "0.8.0", pending: "restart-device", pending_version: "0.8.0", pending_reason: "Kernel." });
    check("banner pending restart-device: attention (thick frame, warning sign), the instruction and Restart",
          /ubanner attn/.test(cell.innerHTML) && bannerIcon() === "attention" &&
          /Restart the Kindle to finish the update to 0\.8\.0\./.test(cell.innerHTML) && /Kernel\./.test(cell.innerHTML) &&
          iconName(iconOf(cell, p.ids["ak-upd-act"])) === "restart" && /next/.test(p.ids["ak-upd-act"].className) &&
          cssProp(KIT_CSS, { tagName: "DIV", className: "ubanner attn", parentNode: null }, "border-width") === "8px");
    show({ state: "none", pending: "restart-app", pending_version: "0.8.0" });
    check("banner pending restart-app: shown also with state none, Restart app", !/hidden/.test(cell.className) &&
          /Restart the app to finish the update to 0\.8\.0\./.test(cell.innerHTML) && /Restart app/.test(cell.innerHTML));
    show({ state: "none", pending: "wipe-all", pending_version: "0.8.0" });
    check("banner: an unknown pending action is none", /hidden/.test(cell.className));
}());

(function () {
    var p = uxPage(), cell = new p.Elem("DIV", "upd"), b = new p.Elem("BUTTON", "other"), n = 0, toast, u, r;
    p.AK.bindPress(b, function () { n++; });
    function toastShown() { toast = p.ids["ak-toast"]; return toast && !/hidden/.test(toast.className); }
    p.AK.toast("Hello", "download");
    check("toast: shown at the bottom with its icon and text", toastShown() && /Hello/.test(toast.innerHTML) && /icons\/download\.svg/.test(toast.innerHTML) &&
          cssProp(KIT_CSS, toast, "position") === "fixed");
    p.tap("other");
    check("toast: blocks nothing (a button below still works, no overlay)", n === 1 && !p.AK.dialogOpen());
    p.advance(4000);
    check("toast: goes away by itself after 4 s", !toastShown());
    u = { enabled: true, state: "available", version: "0.8.0", from: "0.7.1" };
    p.AK.updateNote("upd", { package: "0.7.1", update: u }, {});
    r = p.requests.length;
    p.tap("ak-upd-install");
    check("Install: the toast says at once that the update starts (before the answer)", toastShown() && /Starting the update/.test(toast.innerHTML) &&
          p.requests.length === r + 1 && /update-install/.test(lastReq(p).url));
    lastReq(p).answer(202, { ok: true, update: { enabled: true, state: "running", version: "0.8.0" } });
    check("Install: after the answer the toast says Update started, no dialog", toastShown() && /Update started/.test(toast.innerHTML) && !p.AK.dialogOpen());
    p.advance(4100);
    check("Install: the toast goes away", !toastShown());
    p.tap("ak-upd-install");
    lastReq(p).answer(409, { ok: false, error: "wifi" });
    check("Install refused: no toast, the reason in a dialog", !toastShown() && p.AK.dialogOpen() && /Wi-Fi/.test(p.ids["ak-overlay"].innerHTML));
    p.tap("ak-upd-why-ok");
}());

(function () {
    var p = uxPage("de"), cell = new p.Elem("DIV", "upd"), r, ov;
    p.AK.setLang("de");
    var u = { enabled: true, state: "available", version: "0.8.0", from: "0.7.1", action: "restart-device", reason: "Kernelmodul." };
    p.AK.updateNote("upd", { package: "0.7.1", update: u }, {});
    r = p.requests.length;
    p.tap("ak-upd-install");
    ov = p.ids["ak-overlay"];
    check("Install with restart-device asks first, with the notice (de), and sends nothing yet",
          p.AK.dialogOpen() && /0\.8\.0 installieren\?/.test(ov.innerHTML) && /Nach diesem Update den Kindle neu starten\./.test(ov.innerHTML) &&
          /Kernelmodul\./.test(ov.innerHTML) && p.requests.length === r && centredWithIcons(ov).length === 0);
    p.tap("ak-upd-c-cancel");
    check("Cancel: no install", !p.AK.dialogOpen() && p.requests.length === r);
    p.tap("ak-upd-install");
    p.tap("ak-upd-c-ok");
    check("Installieren in the question: the install starts, toast Update wird gestartet", /update-install/.test(lastReq(p).url) &&
          /Update wird gestartet/.test(p.ids["ak-toast"].innerHTML) && !p.AK.dialogOpen());
    lastReq(p).answer(202, { ok: true });
    check("then the toast says Update gestartet", /Update gestartet/.test(p.ids["ak-toast"].innerHTML) && !/hidden/.test(p.ids["ak-toast"].className));
    // the pending restart of the Kindle: the button asks, then update-act
    p.AK.updateNote("upd", { package: "0.7.1", update: { enabled: true, state: "updated", version: "0.8.0", pending: "restart-device", pending_version: "0.8.0" } }, {});
    p.reloads.length = 0;
    r = p.requests.length;
    p.tap("ak-upd-act");
    check("Neu starten asks before the restart", p.AK.dialogOpen() && /Kindle jetzt neu starten\?/.test(p.ids["ak-overlay"].innerHTML) && p.requests.length === r);
    p.tap("ak-upd-r-ok");
    check("Jetzt neu starten sends update-act", /\/api\/update-act\?/.test(lastReq(p).url));
    lastReq(p).answer(202, { ok: true });
    check("then the toast: Der Kindle startet neu", /Der Kindle startet neu/.test(p.ids["ak-toast"].innerHTML) && !p.AK.dialogOpen());
    p.AK.updateNote("upd", { package: "0.7.1", update: { enabled: true, state: "none", pending: "restart-app", pending_version: "0.8.0" } }, {});
    r = p.requests.length;
    p.tap("ak-upd-act");
    check("App neu starten sends update-act at once (no question)", p.requests.length === r + 1 && /update-act/.test(lastReq(p).url));
    lastReq(p).answer(409, { ok: false, error: "system" });
    check("a refused restart says why", p.AK.dialogOpen() && /Firmware-Update/.test(p.ids["ak-overlay"].innerHTML));
    p.tap("ak-upd-why-ok");
    p.AK.updateDialog({ package: "0.8.0", update: { enabled: true, state: "none", pending: "restart-device", pending_version: "0.8.0", pending_reason: "Kernel.", auto: "check", interval: "weekly" } }, {});
    check("App updates shows the pending action with its button", /Bitte den Kindle neu starten/.test(p.ids["ak-overlay"].innerHTML) &&
          iconName(iconOf(p.ids["ak-overlay"], p.ids["ak-upd-d-act"])) === "restart");
}());

// ------------------------------------------------------------ busy dots and what the app knows (kit 3.2)

// dotsOf(root) is the visible dot count of each set of busy dots in root
// (by the rules of appkit.css), or [] when there are none.
// statusOf(p) is the HTML of the bold status line of App updates.
function statusOf(p) {
    var m = /id="ak-upd-status"><b>([\s\S]*?)<\/b>/.exec(p.ids["ak-overlay"].innerHTML);
    return m ? m[1] : "";
}
function dotsOf(root) {
    return root.all.filter(function (e) { return /(^| )akdots( |$)/.test(e.className); }).map(function (d) {
        var spans = root.all.filter(function (e) { return e.parentNode === d && /(^| )akd( |$)/.test(e.className); });
        return spans.length === 3 ? spans.filter(function (e) { return cssProp(KIT_CSS, e, "visibility") === "visible"; }).length : -1;
    });
}

(function () {
    var p = uxPage(), cell = new p.Elem("DIV", "upd"), frames = [], i;
    p.AK.updateNote("upd", { package: "0.7.1", update: { enabled: true, state: "running", version: "0.8.0" } }, {});
    check("banner running: Updating to 0.8.0 with three dot places, no ellipsis glyph",
          /Updating to 0\.8\.0<span class="akdots/.test(cell.innerHTML) && !/…/.test(cell.innerHTML) && dotsOf(cell).length === 1);
    for (i = 0; i < 7; i++) { frames.push(dotsOf(cell)[0]); p.advance(600); }
    check("banner running: the dots appear one after the other and again (" + frames.join(",") + ")", frames.join(",") === "1,2,3,1,2,3,1");
    check("banner running: always three dot places, only hidden (the line keeps its width)",
          cell.all.filter(function (e) { return /(^| )akd( |$)/.test(e.className); }).length === 3 &&
          cssProp(KIT_CSS, { tagName: "SPAN", className: "akd akd3", parentNode: { tagName: "SPAN", className: "akdots ds1", parentNode: null } }, "visibility") === "hidden");
    i = dotsOf(cell)[0];
    p.AK.updateNote("upd", { package: "0.7.1", update: { enabled: true, state: "running", version: "0.8.0" } }, {});
    check("banner running: the same status again keeps the dots where they are", dotsOf(cell)[0] === i);
    p.advance(600);
    check("banner running: ... and one timer (one step per 600 ms)", dotsOf(cell)[0] === i % 3 + 1 && p.timerCount() === 1);
    p.AK.updateNote("upd", { package: "0.7.1", update: { enabled: true, state: "failed", version: "0.8.0", from: "0.7.1", error: "install" } }, {});
    check("banner: another state stops the dots at once, no timer left", dotsOf(cell).length === 0 && p.timerCount() === 0);
    p.AK.updateNote("upd", { package: "0.7.1", update: { enabled: true, state: "running", version: "0.8.0" } }, {});
    p.AK.updateNote("upd", { package: "0.7.1", update: { enabled: true, state: "none" } }, {});
    check("banner: a hidden banner stops the dots, no timer left", /hidden/.test(cell.className) && p.timerCount() === 0);
    p.AK.updateNote("upd", { package: "0.7.1", update: { enabled: true, state: "running", version: "0.8.0" } }, {});
    cell.innerHTML = "";
    p.advance(600);
    check("banner: dots that went away without the kit (the app emptied the cell) end the timer at the next step", p.timerCount() === 0);
}());

// Kit 3.4: busy dots in any cell of the page (a state line, a button
// "Please wait …"), not only in the banner and the dialog (finger test of
// kindle-tailscale 0.12.0: "Signing out of the tailnet ..." stood still).
(function () {
    var p = page({ session: { port: 45000, token: "abc", lang: "en" }, i18n: KIT_I18N, kindle: true });
    var box = new p.Elem("DIV", "box"), cell = new p.Elem("DIV", "line"), btn = new p.Elem("BUTTON", "btn"), f;
    cell.parentNode = box; btn.parentNode = p.body; box.parentNode = p.body;
    p.AK.init({ appId: "x" });
    p.AK.online();
    check("AK.dotsHtml: the text, its ellipsis replaced by three dot places",
          p.AK.dotsHtml("Signing out …") === 'Signing out<span class="akdots ds1"><span class="akd akd1">.</span><span class="akd akd2">.</span><span class="akd akd3">.</span></span>' &&
          /^Signing out of the tailnet<span class="akdots/.test(p.AK.dotsHtml("Signing out of the tailnet ...")) &&
          p.AK.dotsHtml("a < b …").indexOf("a &lt; b<span") === 0);
    p.AK.setHtml(cell, p.AK.dotsHtml("Signing out …"));
    check("a page cell with dots: they show at once, one timer", dotsOf(cell)[0] === 1 && p.timerCount() === 1);
    p.advance(600);
    f = dotsOf(cell)[0];
    p.advance(600);
    check("a page cell with dots: they step every 600 ms (" + f + "," + dotsOf(cell)[0] + ")", f === 2 && dotsOf(cell)[0] === 3);
    p.AK.setHtml(btn, p.AK.dotsHtml("Please wait …"));
    p.advance(600);
    check("two cells with dots: one timer, the same step in both", p.timerCount() === 1 && dotsOf(cell)[0] === dotsOf(btn)[0]);
    p.AK.show(box, false);
    p.advance(600);
    f = dotsOf(btn)[0];
    check("a hidden parent: those dots stop, the others go on", dotsOf(cell)[0] !== f && p.timerCount() === 1);
    p.AK.setText(btn, "Disconnect");
    check("setText without dots takes the cell out; with no dots in sight no timer is left", p.timerCount() === 0);
    p.AK.show(box, true);
    check("the parent shown again: the dots step again", p.timerCount() === 1);
    p.AK.setHtml(btn, p.AK.dotsHtml("Please wait …"));
    p.AK.setText(btn, "Connect");
    check("setText between two equal setHtml: the second one draws the dots again", p.AK.setHtml(btn, p.AK.dotsHtml("Please wait …")) === true);
    p.AK.dialog('<div class="dtitle">X</div>', function () {});
    f = dotsOf(cell)[0];
    p.advance(1800);
    check("a dialog over the page: no steps below it, no timer", dotsOf(cell)[0] === f && p.timerCount() === 0);
    p.AK.closeDialog();
    p.advance(300);
    check("the dialog closed: the page dots step again", p.timerCount() === 1 && (p.advance(300), dotsOf(cell)[0] === f % 3 + 1));
    p.AK.setHtml(cell, "Signed out.");
    p.AK.setHtml(btn, "Connect");
    check("the state changed (no dots in any cell): the timer stops at once", p.timerCount() === 0);
    p.AK.setHtml(cell, p.AK.dotsHtml("Connecting …"));
    p.pauseApp();
    check("the app paused: no timer left", p.timerCount() === 0);
}());

(function () {
    var p = page({ session: { port: 45000, token: "abc", lang: "de" }, i18n: KIT_I18N, kindle: true }), cell = new p.Elem("DIV", "upd"), f;
    p.AK.init({ appId: "x" });
    p.AK.setLang("de");
    p.AK.updateNote("upd", { package: "0.7.1", update: { enabled: true, state: "running", version: "0.8.0" } }, {});
    check("banner running (de): Update auf 0.8.0 läuft with the dots", /Update auf 0\.8\.0 läuft<span class="akdots/.test(cell.innerHTML));
    p.AK.dialog('<div class="dtitle">X</div>', function () {});
    f = dotsOf(cell)[0];
    p.advance(1800);
    check("a dialog over the banner: no steps below it, no timer", dotsOf(cell)[0] === f && p.timerCount() === 0);
    p.AK.closeDialog();
    p.advance(600);
    check("the dialog closed: the banner dots step again", dotsOf(cell)[0] === f % 3 + 1 && p.timerCount() === 1);
    p.pauseApp();
    check("the app paused: no timer left", p.timerCount() === 0);
    p.goApp();
    p.advance(600);
    check("the app back: the dots step again", p.timerCount() === 1 && dotsOf(cell)[0] !== f % 3 + 1);
}());

(function () {
    var p = uxPage(), ov, st, frames = [], i;
    function status() { return statusOf(p); }
    var base = { enabled: true, state: "none", auto: "check", interval: "weekly", checked: 0 };
    p.AK.updateDialog({ package: "0.8.0", update: base }, {});
    ov = p.ids["ak-overlay"];
    check("App updates, never checked: Not checked yet, no Last check, no up to date",
          status() === "Not checked yet." && !/up to date/.test(ov.innerHTML) && !/Last check/.test(ov.innerHTML) && p.timerCount() === 0);
    p.tap("ak-upd-check");
    for (i = 0; i < 4; i++) { frames.push(dotsOf(ov)[0]); p.advance(600); }
    check("Check now: Checking with dots that appear one after the other (" + frames.join(",") + ")",
          /Checking<span class="akdots/.test(status()) && frames.join(",") === "1,2,3,1" && /inactive/.test(p.ids["ak-upd-check"].className));
    lastReq(p).answer(202, { ok: true, update: base });
    p.advance(2000);
    lastReq(p).answer(200, { ok: true, update: base });
    check("a check that did not record its result yet: still Checking (no early up to date)", /Checking/.test(status()) && dotsOf(ov).length === 1);
    p.advance(2000);
    lastReq(p).answer(200, { ok: true, update: { enabled: true, state: "none", auto: "check", interval: "weekly", checked: 1797000000, latest: "0.8.0" } });
    st = status();
    check("then: The app is up to date, with the time of that check", st === "The app is up to date." &&
          /Last check: 2026-/.test(ov.innerHTML) && dotsOf(ov).length === 0);
    p.advance(2000);
    check("the check ended: no timer left (no dots, no more questions)", p.timerCount() === 0);
    p.tap("ak-upd-check");
    p.tap("ak-upd-close");
    p.advance(2000);
    check("the dialog closed while Checking: the dots stop, no timer left", !p.AK.dialogOpen() && p.timerCount() === 0);
}());

(function () {
    var p = uxPage(), ov;
    function status() { return statusOf(p); }
    function show(u) { u.enabled = true; u.auto = "check"; u.interval = "weekly"; p.AK.updateDialog({ package: "0.8.0", update: u }, {}); ov = p.ids["ak-overlay"]; }
    show({ state: "none", checked: 0, check_error: "wifi", check_failed: 1797000000 });
    check("App updates, the first check failed: when, why, never a successful one, not up to date",
          /^The check on 2026-[0-9-]+ [0-9:]+ did not work\.$/.test(status()) && /There is no Wi-Fi/.test(ov.innerHTML) &&
          /Last successful check: never/.test(ov.innerHTML) && !/up to date/.test(ov.innerHTML));
    show({ state: "none", checked: 1796000000, check_error: "fetch", check_failed: 1797000000 });
    check("App updates, a later check failed: the reason and the last successful check",
          /did not work/.test(status()) && /The update source does not answer\./.test(ov.innerHTML) &&
          /Last successful check: 2026-/.test(ov.innerHTML) && !/up to date/.test(ov.innerHTML));
    show({ state: "none", checked: 1, check_error: "source", check_failed: 2 });
    check("App updates: a source without the app says so", /does not list this app/.test(ov.innerHTML));
    show({ state: "available", version: "0.9.0", from: "0.8.0", checked: 1796000000, check_error: "wifi", check_failed: 1797000000 });
    check("App updates, update available and a later check failed: the offer stays, the failure below it",
          status() === "Update available: 0.9.0" && /The check on .* did not work\./.test(ov.innerHTML) &&
          /There is no Wi-Fi/.test(ov.innerHTML) && p.ids["ak-upd-d-install"]);
    show({ state: "available", version: "0.9.0", from: "0.8.0", checked: 1797000000 });
    check("App updates, update available: the offer and its check time, no failure",
          status() === "Update available: 0.9.0" && /Last check: 2026-/.test(ov.innerHTML) && !/did not work/.test(ov.innerHTML));
    show({ state: "none", checked: 1797000000 });
    check("App updates, checked and current: up to date with Last check", status() === "The app is up to date." && /Last check: 2026-/.test(ov.innerHTML));
    show({ state: "running", version: "0.9.0", checked: 1797000000 });
    check("App updates, running: Updating to 0.9.0 with dots", /Updating to 0\.9\.0<span class="akdots/.test(status()) && p.timerCount() >= 1);
    p.AK.closeDialog();
    p.advance(2000);
    check("closed: no timer left", p.timerCount() === 0);
    show({ state: "none", checked: 0, checking: true });
    check("App updates opened while a background check runs: Checking with dots, and it asks", /Checking<span/.test(status()));
    p.advance(2000);
    check("... it asks update-status", /\/api\/update-status\?/.test(lastReq(p).url));
    lastReq(p).answer(200, { ok: true, update: { enabled: true, state: "none", auto: "check", interval: "weekly", checked: 1797000000, checking: false } });
    check("... and shows the result", /up to date/.test(status()));
    p.AK.closeDialog();
    p.advance(2000);
    check("... then no timer left", p.timerCount() === 0);
}());

(function () {
    var p = uxPage("de"), ov;
    p.AK.setLang("de");
    function show(u) { u.enabled = true; u.auto = "check"; u.interval = "weekly"; p.AK.updateDialog({ package: "0.8.0", update: u }, {}); ov = p.ids["ak-overlay"]; }
    show({ state: "none", checked: 0 });
    check("App-Updates (de), nie geprüft: Noch nicht geprüft.", statusOf(p) === "Noch nicht geprüft." && !/aktuell/.test(ov.innerHTML));
    show({ state: "none", checked: 1797000000 });
    check("App-Updates (de), geprüft: Die App ist aktuell. Zuletzt geprüft: …", /Die App ist aktuell\./.test(ov.innerHTML) && /Zuletzt geprüft: 2026-/.test(ov.innerHTML));
    show({ state: "none", checked: 0, check_error: "wifi", check_failed: 1797000000 });
    check("App-Updates (de), Prüfung fehlgeschlagen: wann, warum, letzte erfolgreiche",
          /Die Prüfung am 2026-[0-9-]+ [0-9:]+ hat nicht geklappt\./.test(ov.innerHTML) && /Kein WLAN/.test(ov.innerHTML) &&
          /Zuletzt erfolgreich geprüft: noch nie/.test(ov.innerHTML));
    p.tap("ak-upd-check");
    check("App-Updates (de): Jetzt prüfen zeigt Prüfe mit Punkten", /^Prüfe<span class="akdots ds1">/.test(statusOf(p)));
}());

// ------------------------------------------------------------ App updates checks when it opens (kit 3.3)

// reqs(p, re): the requests whose URL matches re.
function reqs(p, re) { return p.requests.filter(function (r) { return re.test(r.url); }); }
// hintsOf(p): the small lines below the status line of App updates (up to
// the next bold line); statusPart(p): that part of the dialog.
function statusPart(p) {
    var h = p.ids["ak-overlay"].innerHTML, i = h.indexOf('id="ak-upd-status"'), j = h.indexOf('<div class="dline">', i);
    return i < 0 ? "" : h.substring(i, j < 0 ? h.length : j);
}
function hintsOf(p) {
    var out = [], re = /<div class="dhint">([^<]*)<\/div>/g, m, h = statusPart(p);
    while ((m = re.exec(h)) !== null) { out.push(m[1]); }
    return out;
}

(function () {
    var p = uxPage(), ov, nowS, u, hd;
    function status() { return statusOf(p); }
    function upd(x) { var k, o = { enabled: true, state: "none", auto: "check", interval: "weekly" }; for (k in x) { if (x.hasOwnProperty(k)) { o[k] = x[k]; } } return o; }
    function open(x) { p.AK.updateDialog({ package: "0.8.0", update: upd(x) }, {}); ov = p.ids["ak-overlay"]; }
    nowS = function () { return Math.floor(p.now() / 1000); };
    // With Wi-Fi, the last check two days old: the dialog checks at once.
    open({ checked: nowS() - 2 * 86400, wifi: true });
    check("App updates opened with Wi-Fi: it checks at once (one update-check?why=open)",
          reqs(p, /\/api\/update-check\?why=open&t=abc/).length === 1 && reqs(p, /\/api\/update-check/).length === 1);
    check("... and shows Checking with the moving dots, Check now inactive, no old up to date",
          /^Checking<span class="akdots/.test(status()) && dotsOf(ov).length === 1 && /inactive/.test(p.ids["ak-upd-check"].className) &&
          !/up to date/.test(ov.innerHTML));
    lastReq(p).answer(202, { ok: true, update: upd({ checked: nowS() - 2 * 86400, wifi: true, checking: true }) });
    p.advance(2000);
    check("... it follows the check with update-status", /\/api\/update-status\?/.test(lastReq(p).url));
    lastReq(p).answer(200, { ok: true, update: upd({ checked: nowS(), wifi: true, checking: false }) });
    hd = hintsOf(p);
    check("... then: The app is up to date, with the fresh time (" + hd.join(" | ") + ")",
          status() === "The app is up to date." && /^Last check: \d{4}-\d\d-\d\d \d\d:\d\d$/.test(hd[0]) && dotsOf(ov).length === 0);
    p.advance(4000);
    check("... no timer left, still one check", p.timerCount() === 0 && reqs(p, /\/api\/update-check/).length === 1);
    // Opened again 20 s later: the check that worked is fresh, no new one.
    p.tap("ak-upd-close");
    p.advance(20000);
    u = { checked: nowS() - 20, wifi: true };
    open(u);
    check("opened again within 60 s of a check that worked: no second check, The app is up to date with its time",
          reqs(p, /\/api\/update-check/).length === 1 && status() === "The app is up to date." && /^Last check: /.test(hintsOf(p)[0]) &&
          p.timerCount() === 0);
    p.tap("ak-upd-close");
    p.advance(45000);
    open(u);
    check("opened again 65 s after the check: it checks again", reqs(p, /\/api\/update-check/).length === 2 && /^Checking/.test(status()));
    // the server found no Wi-Fi after all (the status of the app was old)
    lastReq(p).answer(200, { ok: true, update: upd({ checked: u.checked, wifi: false }) });
    hd = hintsOf(p);
    check("... the server had no Wi-Fi (200): no check, at once the last check and No Wi-Fi (" + status() + " | " + hd.join(" | ") + ")",
          /^At the last check on \d{4}-\d\d-\d\d \d\d:\d\d the app was up to date\.$/.test(status()) &&
          hd.length === 1 && hd[0] === "No Wi-Fi. Switch Wi-Fi on to check." && p.timerCount() === 0);
    p.tap("ak-upd-close");
    // A check that failed less than 60 s ago is no reason to wait.
    open({ checked: nowS() - 3600, check_error: "fetch", check_failed: nowS() - 10, wifi: true });
    check("a check that did not work 10 s ago: opening checks again", reqs(p, /\/api\/update-check/).length === 3);
    lastReq(p).answer(202, { ok: true, update: upd({ checked: nowS() - 3600, check_error: "fetch", check_failed: nowS() - 10, wifi: true, checking: true }) });
    p.advance(2000);
    lastReq(p).answer(200, { ok: true, update: upd({ checked: nowS(), wifi: true }) });
    check("... and its result shows", status() === "The app is up to date.");
    p.tap("ak-upd-close");
    p.advance(70000);
    // An update that runs: nothing to check.
    open({ state: "running", version: "0.9.0", checked: nowS() - 86400, wifi: true });
    check("an update that runs: opening starts no check", reqs(p, /\/api\/update-check/).length === 3 && /^Updating to 0\.9\.0/.test(status()));
    p.AK.closeDialog();
}());

(function () {
    var p = uxPage(), ov, nowS = function () { return Math.floor(p.now() / 1000); }, hd;
    function status() { return statusOf(p); }
    function upd(x) { var k, o = { enabled: true, state: "none", auto: "check", interval: "weekly" }; for (k in x) { if (x.hasOwnProperty(k)) { o[k] = x[k]; } } return o; }
    function open(x) { p.AK.updateDialog({ package: "0.8.0", update: upd(x) }, {}); ov = p.ids["ak-overlay"]; }
    // Without Wi-Fi: no check; the line says when the app was up to date.
    open({ checked: nowS() - 86400, wifi: false });
    hd = hintsOf(p);
    check("App updates without Wi-Fi: no update-check request", reqs(p, /\/api\/update-check/).length === 0);
    check("... the line: At the last check on TIME the app was up to date (" + status() + ")",
          /^At the last check on \d{4}-\d\d-\d\d \d\d:\d\d the app was up to date\.$/.test(status()) && !/is up to date/.test(ov.innerHTML));
    check("... and the hint No Wi-Fi, no second line with the same time (" + hd.join(" | ") + ")",
          hd.length === 1 && hd[0] === "No Wi-Fi. Switch Wi-Fi on to check.");
    check("... it asks update-status once whether there is Wi-Fi now", reqs(p, /\/api\/update-status/).length === 1);
    lastReq(p).answer(200, { ok: true, update: upd({ checked: nowS() - 86400, wifi: false }) });
    p.advance(5000);
    check("... still no Wi-Fi: no check, the same line, no timer", reqs(p, /\/api\/update-check/).length === 0 && /^At the last check/.test(status()) &&
          p.timerCount() === 0 && reqs(p, /\/api\/update-status/).length === 1);
    p.AK.closeDialog();
    // The status of the app said no Wi-Fi, but now there is.
    open({ checked: nowS() - 86400, wifi: false });
    lastReq(p).answer(200, { ok: true, update: upd({ checked: nowS() - 86400, wifi: true }) });
    check("Wi-Fi came since the last status: the dialog checks after all", reqs(p, /\/api\/update-check\?why=open/).length === 1 && /^Checking/.test(status()));
    lastReq(p).answer(202, { ok: true, update: upd({ checked: nowS() - 86400, wifi: true, checking: true }) });
    p.advance(2000);
    lastReq(p).answer(200, { ok: true, update: upd({ checked: nowS(), wifi: true }) });
    check("... with its result", status() === "The app is up to date.");
    p.AK.closeDialog();
    p.advance(2000);
    // Never checked: still Not checked yet.
    open({ checked: 0, wifi: false });
    hd = hintsOf(p);
    check("never checked, no Wi-Fi: Not checked yet, and No Wi-Fi", status() === "Not checked yet." && hd.length === 1 && /^No Wi-Fi/.test(hd[0]) &&
          !/up to date/.test(ov.innerHTML));
    lastReq(p).answer(200, { ok: true, update: upd({ checked: 0, wifi: false }) });
    p.AK.closeDialog();
    // A failed check (no Wi-Fi at Check now): its texts stay, the reason says it once.
    open({ checked: nowS() - 86400, check_error: "wifi", check_failed: nowS() - 600, wifi: false });
    hd = hintsOf(p);
    check("a check that failed for want of Wi-Fi: the failed-check texts, no second No Wi-Fi (" + hd.join(" | ") + ")",
          /did not work\.$/.test(status()) && hd.indexOf("No Wi-Fi. Switch Wi-Fi on to check.") < 0 && /^There is no Wi-Fi/.test(hd[0]) && /^Last successful check: /.test(hd[hd.length - 1]));
    lastReq(p).answer(200, { ok: true, update: upd({ checked: nowS() - 86400, check_error: "wifi", check_failed: nowS() - 600, wifi: false }) });
    p.AK.closeDialog();
    open({ checked: nowS() - 86400, check_error: "fetch", check_failed: nowS() - 600, wifi: false });
    hd = hintsOf(p);
    check("a check that failed (no answer), now no Wi-Fi: the failure, then No Wi-Fi", /did not work\.$/.test(status()) && hd[hd.length - 1] === "No Wi-Fi. Switch Wi-Fi on to check.");
    lastReq(p).answer(200, { ok: true, update: upd({ checked: nowS() - 86400, check_error: "fetch", check_failed: nowS() - 600, wifi: false }) });
    p.AK.closeDialog();
    // An offered update without Wi-Fi: the offer, its check time, No Wi-Fi.
    open({ state: "available", version: "0.9.0", from: "0.8.0", checked: nowS() - 86400, wifi: false });
    hd = hintsOf(p);
    check("an offered update without Wi-Fi: the offer, Last check and No Wi-Fi", status() === "Update available: 0.9.0" &&
          /^Last check: /.test(hd[0]) && /^No Wi-Fi/.test(hd[1]));
    p.AK.closeDialog();
    // A status without "wifi" (kit 3.2 server): as before, no check, no claim about Wi-Fi.
    open({ checked: nowS() - 86400 });
    check("a status without wifi (kit 3.2): no check, The app is up to date as before", status() === "The app is up to date." &&
          reqs(p, /\/api\/update-check/).length === 1 && !/Wi-Fi/.test(statusPart(p)));
    p.AK.closeDialog();
}());

(function () {
    var p = uxPage(), ov, nowS = function () { return Math.floor(p.now() / 1000); }, old, done = 0;
    function status() { return statusOf(p); }
    function upd(x) { var k, o = { enabled: true, state: "none", auto: "check", interval: "weekly" }; for (k in x) { if (x.hasOwnProperty(k)) { o[k] = x[k]; } } return o; }
    function open(x) { p.AK.updateDialog({ package: "0.8.0", update: upd(x) }, { done: function () { done++; } }); ov = p.ids["ak-overlay"]; }
    // A check in the background runs (the lock): follow it, no second one.
    open({ checked: nowS() - 86400, wifi: true, checking: true });
    check("opened while a background check runs: Checking, no update-check, Check now inactive", /^Checking/.test(status()) &&
          reqs(p, /\/api\/update-check/).length === 0 && /inactive/.test(p.ids["ak-upd-check"].className));
    p.advance(2000);
    lastReq(p).answer(200, { ok: true, update: upd({ checked: nowS() - 86400, wifi: true, checking: true }) });
    p.advance(2000);
    lastReq(p).answer(200, { ok: true, update: upd({ checked: nowS(), wifi: true }) });
    check("... it followed the check to its result, still no update-check", status() === "The app is up to date." && reqs(p, /\/api\/update-check/).length === 0);
    p.AK.closeDialog();
    p.advance(70000);
    // The check this page started runs on after Close; the app's status is
    // older (no checking in it). Opened again: follow, do not start another.
    old = nowS() - 86400;
    open({ checked: old, wifi: true });
    check("own check: one update-check", reqs(p, /\/api\/update-check/).length === 1);
    lastReq(p).answer(202, { ok: true, update: upd({ checked: old, wifi: true, checking: true }) });
    p.tap("ak-upd-close");
    p.advance(1000);
    open({ checked: old, wifi: true });
    check("closed and opened again while its check runs: Checking, no second update-check",
          /^Checking/.test(status()) && reqs(p, /\/api\/update-check/).length === 1);
    p.advance(2000);
    check("... one question at a time (" + reqs(p, /\/api\/update-status/).filter(function (r) { return !r.readyState; }).length + " open)",
          reqs(p, /\/api\/update-status/).filter(function (r) { return !r.readyState; }).length === 1);
    lastReq(p).answer(200, { ok: true, update: upd({ checked: nowS(), wifi: true }) });
    check("... and the result shows in the dialog that is open", status() === "The app is up to date." && dotsOf(ov).length === 0);
    p.advance(4000);
    check("... no timer left", p.timerCount() === 0);
    p.AK.closeDialog();
    p.advance(70000);
    // The same while the closed dialog's question is still on its way.
    old = nowS() - 86400;
    open({ checked: old, wifi: true });
    lastReq(p).answer(202, { ok: true, update: upd({ checked: old, wifi: true, checking: true }) });
    p.advance(2000);
    var inflight = lastReq(p);
    p.tap("ak-upd-close");
    open({ checked: old, wifi: true });
    inflight.answer(200, { ok: true, update: upd({ checked: old, wifi: true, checking: true }) });
    p.advance(2000);
    check("a late answer to the closed dialog does not take over: the open one asks (" +
          reqs(p, /\/api\/update-status/).filter(function (r) { return !r.readyState; }).length + " open)",
          reqs(p, /\/api\/update-status/).filter(function (r) { return !r.readyState; }).length === 1 && reqs(p, /\/api\/update-check/).length === 2);
    lastReq(p).answer(200, { ok: true, update: upd({ checked: nowS(), wifi: true }) });
    check("... and shows the result", status() === "The app is up to date.");
    p.advance(4000);
    check("... no timer left", p.timerCount() === 0);
    p.AK.closeDialog();
    p.advance(70000);
    // What is new over App updates while the check ends: it stays.
    open({ state: "available", version: "0.9.0", from: "0.8.0", changes: "Added\n\n- X", checked: nowS() - 86400, wifi: true });
    lastReq(p).answer(202, { ok: true, update: upd({ state: "available", version: "0.9.0", from: "0.8.0", changes: "Added\n\n- X", checked: nowS() - 86400, wifi: true, checking: true }) });
    p.AK.dialog('<div class="dtitle">Other</div>', function () {});
    p.advance(2000);
    lastReq(p).answer(200, { ok: true, update: upd({ state: "available", version: "0.9.0", from: "0.8.0", checked: nowS(), wifi: true }) });
    check("another dialog over App updates stays when the check ends", /Other/.test(p.ids["ak-overlay"].innerHTML) && done >= 1);
    p.AK.closeDialog();
}());

(function () {
    var p = uxPage("de"), ov, nowS = function () { return Math.floor(p.now() / 1000); }, hd;
    p.AK.setLang("de");
    function upd(x) { var k, o = { enabled: true, state: "none", auto: "check", interval: "weekly" }; for (k in x) { if (x.hasOwnProperty(k)) { o[k] = x[k]; } } return o; }
    function open(x) { p.AK.updateDialog({ package: "0.8.0", update: upd(x) }, {}); ov = p.ids["ak-overlay"]; }
    open({ checked: nowS() - 86400, wifi: true });
    check("App-Updates (de) mit WLAN: Prüfe mit Punkten, eine Prüfung", /^Prüfe<span class="akdots/.test(statusOf(p)) && reqs(p, /\/api\/update-check\?why=open/).length === 1);
    lastReq(p).answer(202, { ok: true, update: upd({ checked: nowS() - 86400, wifi: true, checking: true }) });
    p.advance(2000);
    lastReq(p).answer(200, { ok: true, update: upd({ checked: nowS(), wifi: true }) });
    check("App-Updates (de): danach Die App ist aktuell. Zuletzt geprüft: jetzt", statusOf(p) === "Die App ist aktuell." && /^Zuletzt geprüft: /.test(hintsOf(p)[0]));
    p.AK.closeDialog();
    open({ checked: nowS() - 86400, wifi: false });
    hd = hintsOf(p);
    check("App-Updates (de) ohne WLAN: Beim letzten Prüfen am … war die App aktuell. (" + statusOf(p) + ")",
          /^Beim letzten Prüfen am \d{4}-\d\d-\d\d \d\d:\d\d war die App aktuell\.$/.test(statusOf(p)) && !/ist aktuell/.test(ov.innerHTML));
    check("App-Updates (de) ohne WLAN: Hinweis Kein WLAN", hd.length === 1 && hd[0] === "Kein WLAN. Zum Prüfen WLAN einschalten.");
    lastReq(p).answer(200, { ok: true, update: upd({ checked: nowS() - 86400, wifi: false }) });
    p.AK.closeDialog();
    open({ checked: 0, wifi: false });
    check("App-Updates (de) nie geprüft, ohne WLAN: Noch nicht geprüft.", statusOf(p) === "Noch nicht geprüft." && /Kein WLAN/.test(ov.innerHTML));
}());

// ------------------------------------------------------------ the page without a server (kit 3.2)

// cssDisplay(css, el): the display that the rules of css give el, with
// "*", descendant and child (">") selectors; the more specific rule wins,
// the later one on a tie. null: no rule.
function cssDisplay(css, el) {
    var rules = [], re = /([^{}]+)\{([^}]*)\}/g, m, best = null, order = 0;
    css = css.replace(/\/\*[\s\S]*?\*\//g, "");
    while ((m = re.exec(css)) !== null) {
        var v = /(?:^|;)\s*display\s*:\s*([^;]+)/.exec(m[2]);
        if (v) { m[1].split(",").forEach(function (sel) { rules.push({ sel: sel.trim(), v: v[1].trim(), n: order++ }); }); }
    }
    function fits(node, part) {
        var t = /^([a-z]*|\*)((?:\.[a-zA-Z0-9_-]+)*)$/.exec(part), cls;
        if (!t || !node || !node.tagName) { return false; }
        if (t[1] && t[1] !== "*" && t[1].toUpperCase() !== node.tagName) { return false; }
        cls = t[2] ? t[2].substring(1).split(".") : [];
        return cls.every(function (c) { return new RegExp("(^| )" + c + "( |$)").test(node.className); });
    }
    function matchFrom(toks, i, node) {
        if (i < 0) { return true; }
        if (toks[i] === ">") { return !!node && fits(node, toks[i - 1]) && matchFrom(toks, i - 2, node.parentNode); }
        for (; node; node = node.parentNode) { if (fits(node, toks[i]) && matchFrom(toks, i - 1, node.parentNode)) { return true; } }
        return false;
    }
    function matches(sel, node) {
        var toks = sel.replace(/>/g, " > ").trim().split(/\s+/);
        if (/[+~:\[#]/.test(sel) || !fits(node, toks[toks.length - 1])) { return false; }
        return matchFrom(toks, toks.length - 2, node.parentNode);
    }
    function weight(sel) { return (sel.match(/\./g) || []).length * 10 + (sel.match(/(^|[\s>])[a-z]/g) || []).length; }
    rules.forEach(function (r) {
        if (matches(r.sel, el) && (!best || weight(r.sel) >= weight(best.sel))) { best = r; }
    });
    return best ? best.v : null;
}

(function () {
    // The page knew its language (a status said de), then reloads and
    // finds no session.js: the app's server is gone.
    var p = page({ session: { port: 45000, token: "abc", lang: "de" }, i18n: KIT_I18N }), q, body;
    p.AK.setLang("de");
    check("lost: the page keeps its language in window.name", /^ak;(.*;)?lang=de(;|$)/.test(p.window.name));
    q = page({ session: null, i18n: KIT_I18N, windowName: p.window.name, kindle: true });
    check("lost: after a reload without session.js the kit texts are still German (Neu laden)", q.AK.kt("reload") === "Neu laden");
    q = page({ session: null, i18n: KIT_I18N, windowName: "", kindle: true });
    check("lost: without any language known it is English", q.AK.kt("reload") === "Reload");
    q = page({ session: null, i18n: KIT_I18N, windowName: "ak-reload:" + (1000000 - 1000) + "", kindle: true });
    check("lost: the window.name of kit 3.1 (ak-reload:TIME) is read, no language from it", q.AK.kt("reload") === "Reload");
    // a page with a loading screen that never gets an answer
    q = page({ session: { port: 45000, token: "abc", lang: "de" }, i18n: KIT_I18N, kindle: true });
    body = q.body;
    var card = new q.Elem("DIV", "card"), rows = new q.Elem("TABLE", "rows"), rl = new q.Elem("BUTTON", "b-reload"),
        off = new q.Elem("BUTTON", "b-off"), gear = new q.Elem("BUTTON", "b-gear"), lost = 0;
    [card, rows, rl, off].forEach(function (e) { e.parentNode = body; });
    card.className = "card ak-lost-show"; rl.className = "primary ak-lost-show"; off.className = "primary ak-lost-show hidden";
    gear.parentNode = card; gear.className = "gear ak-lost-hide"; rows.className = "rows";
    q.AK.init({ appId: "x", name: "X", lostAfter: 10000, onLost: function () { lost++; } });
    check("lost: no ak-lost while the loading screen waits", !/ak-lost/.test(body.className));
    q.advance(31000);
    check("lost: when the kit gives up, body gets ak-lost", lost === 1 && /(^| )ak-lost( |$)/.test(body.className));
    check("lost: the error card and Reload show (block)", cssDisplay(KIT_CSS, card) === "block" && cssDisplay(KIT_CSS, rl) === "block");
    check("lost: the empty rows of the page are hidden", cssDisplay(KIT_CSS, rows) === "none");
    check("lost: a hidden element stays hidden, a button that needs the server is hidden",
          cssDisplay(KIT_CSS, off) === "none" && cssDisplay(KIT_CSS, gear) === "none");
    q.AK.online();
    check("lost: the first good answer takes ak-lost away, the rows show again", !/ak-lost/.test(body.className) && cssDisplay(KIT_CSS, rows) !== "none");
    check("lost: offline() after an answer marks the page at once", q.AK.offline() === true && /ak-lost/.test(body.className));
}());

(function () {
    // Reload of a page without a server: the app's library entry opens the
    // app again (relaunch), which starts its server; else a plain reload.
    var URL = "app://tech.example.launcher/mnt/us/documents/kdev-app.sh", q;
    q = page({ session: { port: 45000, token: "abc" }, i18n: KIT_I18N, kindle: true });
    q.AK.reload();
    check("reload without AK_RELAUNCH: the page loads again at once, no relaunch", q.reloads.length === 1 && q.starts.length === 0);
    q = page({ session: { port: 45000, token: "abc" }, i18n: KIT_I18N, kindle: true });
    q.window.AK_RELAUNCH = URL;
    q.AK.init({ appId: "x", name: "X", lostAfter: 10000 });
    q.advance(31000);
    q.AK.reload();
    check("reload of a lost page: the app's library entry opens it again (relaunch), no reload", q.starts.length === 1 && q.starts[0] === URL && q.reloads.length === 0);
    q.window.AK_RELAUNCH = "app://x/tmp/evil.sh";
    q.AK.reload();
    check("relaunch: only an entry in documents/ is opened, else a plain reload", q.starts.length === 1 && q.reloads.length === 1);
    q = page({ session: null, i18n: KIT_I18N, kindle: true });
    q.AK.init({ appId: "x", name: "X", lostAfter: 10000 });
    q.advance(31000);
    q.AK.reload();
    check("reload of a lost page without AK_RELAUNCH: a plain reload", q.starts.length === 0 && q.reloads.length === 1);
    // The in-app Reload (a menu entry) of a page that looks fine, after the
    // server and session.js went (finger test 2026-12-14, 22:29).
    q = page({ session: { port: 45000, token: "abc", lang: "de" }, i18n: KIT_I18N, kindle: true });
    q.window.AK_RELAUNCH = URL;
    q.AK.init({ appId: "x", name: "X", lostAfter: 10000 });
    q.AK.online();
    q.AK.reload();
    check("in-app reload: the kit first reads session.js again", q.scripts.length === 1 && q.starts.length === 0 && q.reloads.length === 0);
    q.loadScript(0, null);
    check("in-app reload without session.js: the app opens again (relaunch), no reload into an error", q.starts.length === 1 && q.starts[0] === URL && q.reloads.length === 0);
    q.AK.reload();
    q.loadScript(1, { port: 45000, token: "abc", lang: "de" });
    check("in-app reload with session.js: the page loads again", q.starts.length === 1 && q.reloads.length === 1);
    // a page that loaded without session.js comes back to the front
    q = page({ session: null, i18n: KIT_I18N, kindle: true });
    q.AK.init({ appId: "x", name: "X", lostAfter: 10000 });
    q.advance(31000);
    q.pauseApp();
    q.goApp();
    check("a page without a session that comes back reads session.js again", q.scripts.length === 1 && /^session\.js\?_=/.test(q.scripts[0].src));
    q.loadScript(0, { port: 41000, token: "new" });
    check("... and loads again with the new session", q.reloads.length === 1);
}());

console.log("kit-web: " + pass + " passed, " + failed + " failed");
process.exit(failed ? 1 : 0);
