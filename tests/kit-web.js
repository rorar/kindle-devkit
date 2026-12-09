/* tests/kit-web.js - tests of appkit.js (touch, buttons, loading screen) in
 * node, with a small stand-in for the page and a virtual clock.
 *
 *   node tests/kit-web.js package/appkit/web/appkit.js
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
function page() {
    var clock = 1000000, timers = [], seq = 0, ids = {}, scrolls = [];
    var docCapture = {}, docBubble = {}, winListeners = {};

    function Elem(tag, id) {
        this.tagName = tag;
        this.id = id || "";
        this.className = "";
        this.listeners = {};
        this.attrs = {};
        this.textContent = "";
        this.html = "";
        if (id) { ids[id] = this; }
    }
    Object.defineProperty(Elem.prototype, "innerHTML", {
        get: function () { return this.html; },
        set: function (v) {
            var re = /id="([^"]+)"(?: class="([^"]*)")?/g, m;
            this.html = v;
            while ((m = re.exec(v)) !== null) { new Elem("X", m[1]).className = m[2] || ""; }
        }
    });
    Elem.prototype.addEventListener = function (type, fn) { (this.listeners[type] = this.listeners[type] || []).push(fn); };
    Elem.prototype.getAttribute = function (n) { return this.attrs.hasOwnProperty(n) ? this.attrs[n] : null; };
    Elem.prototype.setAttribute = function (n, v) { this.attrs[n] = String(v); };
    Elem.prototype.appendChild = function (c) { if (c.id) { ids[c.id] = c; } };
    Elem.prototype.getElementsByTagName = function () { return []; };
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
        pageYOffset: 0, innerHeight: 1000, AK_SESSION: null, AK_I18N: { en: {} },
        scrollTo: function (x, y) { scrolls.push(y); window.pageYOffset = y; },
        addEventListener: function (type, fn) { (winListeners[type] = winListeners[type] || []).push(fn); }
    };
    function FakeDate() { this.t = clock; }
    FakeDate.prototype.getTime = function () { return this.t; };
    var ctx = {
        window: window, document: document, Date: FakeDate,
        setTimeout: function (fn, ms) { seq++; timers.push({ id: seq, at: clock + (ms || 0), fn: fn }); return seq; },
        clearTimeout: function (id) { timers = timers.filter(function (t) { return t.id !== id; }); }
    };
    vm.createContext(ctx);
    vm.runInContext(source + "\nthis.AK = AK;", ctx);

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
    return { AK: ctx.AK, Elem: Elem, body: body, window: window, scrolls: scrolls, advance: advance,
             mouse: mouse, ids: ids };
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

console.log("kit-web: " + pass + " passed, " + failed + " failed");
process.exit(failed ? 1 : 0);
