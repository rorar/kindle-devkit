/* appkit.js - web part of the Kindle app kit. See docs/appkit.md.
 *
 * ES5 only: the Kindle runs WebKit 534 inside mesquite. The page loads
 * session.js (AK_SESSION, written by app_open) and i18n.js (AK_I18N, written
 * by register_waf) before this file. Everything is in the global object AK.
 */
var AK = (function () {
    "use strict";

    var session = window.AK_SESSION || null;
    var I18N = window.AK_I18N || { en: {} };
    var cfg = { prefix: "app.", appId: "", titleKey: "title" };
    var current = "";          // language in use, set by the app from status
    var onAction = null;       // handler of the open dialog

    function $(id) { return typeof id === "string" ? document.getElementById(id) : id; }

    function hasClass(el, c) { return new RegExp("(^| )" + c + "( |$)").test(el.className); }
    function addClass(el, c) { if (!hasClass(el, c)) { el.className += (el.className ? " " : "") + c; } }
    function removeClass(el, c) {
        if (hasClass(el, c)) { el.className = el.className.replace(new RegExp("(^| )" + c + "( |$)", "g"), " ").replace(/^ +| +$/g, ""); }
    }

    function now() { return new Date().getTime(); }

    // ------------------------------------------------------------ touch
    //
    // The Kindle touch driver sends a finger on the page as a mouse: button
    // down, moves, button up. WebKit 534 does not scroll for that. When the
    // driver sees a swipe, it also sends ONE tick of the mouse wheel, and
    // WebKit scrolls 40 px for it, however far the finger moved. So the kit
    // scrolls itself: between mousedown and mouseup the page follows the
    // finger, and the wheel tick is cancelled. If only the tick arrives
    // (no moves after it), the page moves 75 % of a screen.
    //
    // Buttons run on mouseup, and only if the finger moved less than
    // TAP_SLOP: a swipe that starts on a button scrolls and presses nothing.
    // A dialog or the loading screen covers the page; the page below stays.
    // Text fields keep the normal mouse behaviour (caret, keyboard).
    var TAP_SLOP = 30;      // px. A press that moves further is no tap.
    var PRESS_MS = 120;     // a pressed button stays black at least this long
    var SCROLL_MS = 100;    // the page moves at most this often while the finger moves
    var SWIPE_PART = 0.75;  // one wheel tick without moves scrolls this part of a screen
    var touch = null;       // the finger on the screen, from mousedown to mouseup

    function isField(n) { return !!(n && n.tagName && /^(INPUT|TEXTAREA|SELECT)$/.test(n.tagName)); }

    function covered() {
        var ov = $("ak-overlay"), ld = $("ak-loading");
        return !!((ov && !hasClass(ov, "hidden")) || (ld && !hasClass(ld, "hidden")));
    }

    function scrollPage(y) {
        if (covered()) { return; }
        y = Math.max(0, Math.round(y));
        if (y !== window.pageYOffset) { window.scrollTo(0, y); }
    }

    // follow moves the page to y, but not for every move of the finger: the
    // touch screen sends about 50 moves a second, and each scroll draws the
    // page again. The single CPU core cannot draw that fast, and the page
    // would fall behind the finger.
    function follow(t, y) {
        var n = now();
        t.want = y;
        if (n - t.drawn >= SCROLL_MS) {
            t.drawn = n;
            scrollPage(y);
        } else if (!t.timer) {
            t.timer = setTimeout(function () {
                t.timer = null;
                if (touch === t) { t.drawn = now(); scrollPage(t.want); }
            }, SCROLL_MS);
        }
    }

    function unpress(t) {
        if (t.el) { removeClass(t.el, "pressed"); }
        t.el = null;
    }

    function bindTouch() {
        // Capture phase: this runs before the mousedown handler of a button.
        document.addEventListener("mousedown", function (ev) {
            if (touch) { unpress(touch); }
            touch = null;
            if (isField(ev.target)) { return; }
            touch = { x: ev.screenX, y: ev.screenY, top: window.pageYOffset, time: now(),
                      moved: false, swipe: 0, after: 0, el: null, fn: null, want: 0, drawn: 0, timer: null };
        }, true);

        document.addEventListener("mousemove", function (ev) {
            var t = touch;
            if (!t) { return; }
            if (!ev.which) { touch = null; unpress(t); return; }    // the release got lost
            if (t.swipe) { t.after++; }
            if (!t.moved) {
                if (Math.abs(ev.screenY - t.y) < TAP_SLOP && Math.abs(ev.screenX - t.x) < TAP_SLOP) { return; }
                t.moved = true;
                unpress(t);
            }
            follow(t, t.top + t.y - ev.screenY);
        }, false);

        document.addEventListener("mouseup", function (ev) {
            var t = touch;
            touch = null;
            if (!t) { return; }
            if (t.swipe && !t.after) {
                // A swipe, but the driver sent no moves after it: one step.
                scrollPage(t.top + t.swipe * Math.round(window.innerHeight * SWIPE_PART));
            } else if (t.moved) {
                scrollPage(t.top + t.y - ev.screenY);
            } else if (t.fn && !t.swipe) {
                setTimeout(function () {
                    var fn = t.fn, el = t.el;
                    unpress(t);
                    fn(el);
                }, Math.max(0, PRESS_MS - (now() - t.time)));
                return;
            }
            unpress(t);
        }, false);

        // One wheel tick is one swipe of the finger: up or down, no distance.
        window.addEventListener("mousewheel", function (ev) {
            if (!touch || !ev.wheelDeltaY) { return; }               // no finger, or a swipe to the side
            if (ev.preventDefault) { ev.preventDefault(); }          // not the 40 px of WebKit
            touch.swipe = ev.wheelDeltaY > 0 ? -1 : 1;
            touch.after = 0;
        }, false);
    }

    // Kindle WebKit 534 crashes (SIGSEGV) when a tapped <button> gets focus
    // and the page then changes or disables it. So bindPress prevents the
    // default action of mousedown (no focus, no click), marks the button
    // and runs fn(el) after mouseup, after the event has ended, if the
    // finger did not move. A button is never "disabled"; the class
    // "inactive" makes it ignore taps.
    function bindPress(el, fn) {
        el = $(el);
        el.addEventListener("mousedown", function (ev) {
            if (ev.preventDefault) { ev.preventDefault(); }
            if (!touch || hasClass(el, "inactive")) { return; }
            addClass(el, "pressed");
            touch.el = el;
            touch.fn = fn;
        }, false);
    }

    bindTouch();

    function setActive(el, active) {
        el = $(el);
        if (active) { removeClass(el, "inactive"); } else { addClass(el, "inactive"); }
    }

    function show(el, visible) {
        el = $(el);
        if (visible) { removeClass(el, "hidden"); } else { addClass(el, "hidden"); }
    }

    // setText and setHtml change the page only when the content changed:
    // every change costs an e-ink refresh.
    function setText(el, text) { el = $(el); if (el.textContent !== text) { el.textContent = text; } }
    function setHtml(el, html) {
        el = $(el);
        if (el.getAttribute("data-v") === html) { return false; }
        el.setAttribute("data-v", html);
        el.innerHTML = html;
        return true;
    }

    function esc(text) {
        return String(text === undefined || text === null ? "" : text)
            .replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
    }

    // fmt("{1} of {2}", a, b) replaces the placeholders.
    function fmt(text) {
        var args = arguments;
        return String(text).replace(/\{([1-9])\}/g, function (m, n) {
            return args[n] !== undefined ? String(args[n]) : m;
        });
    }

    // ------------------------------------------------------------ i18n

    function lang() {
        if (current && I18N[current]) { return current; }
        if (session && I18N[session.lang]) { return session.lang; }
        return "en";
    }
    function setLang(code) { if (code && I18N[code]) { current = code; } }

    // t(key, args...) prints the text of prefix+key in the language in use,
    // else in English, else the key.
    function t(key) {
        var c = I18N[lang()] || {}, e = I18N.en || {}, k = cfg.prefix + key;
        var text = c[k] !== undefined ? c[k] : (e[k] !== undefined ? e[k] : key);
        if (arguments.length < 2) { return text; }
        var args = [text], i;
        for (i = 1; i < arguments.length; i++) { args.push(arguments[i]); }
        return fmt.apply(null, args);
    }

    function langName(code) { return (I18N[code] && I18N[code]._name) || code; }
    function flagImg(code) {
        var f = (I18N[code] && I18N[code]._flag) || "none";
        return '<img class="flag" src="flags/' + esc(f) + '.svg" alt="">';
    }
    function languages() {
        var codes = [], c;
        for (c in I18N) { if (I18N.hasOwnProperty(c)) { codes.push(c); } }
        codes.sort(function (a, b) { return langName(a) < langName(b) ? -1 : 1; });
        return codes;
    }
    // systemLangCode("de_DE") -> "de" if there is a "de" catalog.
    function systemLangCode(sys) {
        sys = sys || "";
        if (I18N[sys]) { return sys; }
        if (I18N[sys.split("_")[0]]) { return sys.split("_")[0]; }
        return "en";
    }

    // ------------------------------------------------------------ server

    // api("status", done) calls /api/status of this session's server.
    // done(data, httpStatus); data is null if the answer is not JSON.
    function api(path, done) {
        if (!session) { done(null, 0); return; }
        var x = new XMLHttpRequest();
        var sep = path.indexOf("?") < 0 ? "?" : "&";
        x.onreadystatechange = function () {
            if (x.readyState !== 4) { return; }
            var data = null;
            try { data = JSON.parse(x.responseText); } catch (e) { data = null; }
            done(data, x.status);
        };
        x.open("GET", "http://127.0.0.1:" + session.port + "/api/" + path + sep +
               "t=" + session.token + "&n=" + new Date().getTime(), true);
        x.send(null);
    }

    // ------------------------------------------------------------ chrome

    // chrome(title) sets the title bar of the Kindle with a close button.
    function chrome(title) {
        try {
            kindle.messaging.sendMessage("com.lab126.chromebar", "configureChrome", {
                appId: cfg.appId,
                topNavBar: { template: "title", title: title,
                             buttons: [{ id: "KPP_CLOSE", state: "enabled", handling: "system" }] },
                systemMenu: { clientParams: { profile: { name: "default", items: [] } } }
            });
        } catch (e) { /* outside the Kindle */ }
    }

    // ------------------------------------------------------------ controls

    // segmented(cell, value, [[value, label], ...], onPick) draws a row of
    // buttons; the one with VALUE is selected. Button ids: CELLID-VALUE.
    function segmented(cell, value, options, onPick) {
        cell = $(cell);
        var html = "", i;
        for (i = 0; i < options.length; i++) {
            html += '<button type="button" id="' + esc(cell.id + "-" + options[i][0]) + '" class="seg' + (i === 0 ? " first" : "") +
                (i === options.length - 1 ? " last" : "") + (options[i][0] === value ? " sel" : "") +
                '" data-v="' + esc(options[i][0]) + '">' + esc(options[i][1]) + "</button>";
        }
        if (setHtml(cell, html)) {
            var buttons = cell.getElementsByTagName("button");
            for (i = 0; i < buttons.length; i++) {
                bindPress(buttons[i], (function (v) { return function () { onPick(v); }; }(buttons[i].getAttribute("data-v"))));
            }
        }
    }

    function iconImg(name) { return '<img class="sicon" src="icons/state-' + esc(name) + '.svg" alt="">'; }
    function setIcon(el, name) { setHtml(el, iconImg(name)); }

    // ------------------------------------------------------------ dialogs

    function overlay() {
        var ov = $("ak-overlay");
        if (!ov) {
            ov = document.createElement("div");
            ov.id = "ak-overlay";
            ov.className = "overlay hidden";
            document.body.appendChild(ov);
        }
        return ov;
    }

    // dialog(html, handler) shows HTML in a full-screen overlay. Every
    // button with data-a="NAME" calls handler(NAME, button).
    function dialog(html, handler) {
        var ov = overlay(), b, i;
        onAction = handler;
        ov.innerHTML = '<div class="dialog">' + html + "</div>";
        show(ov, true);
        b = ov.getElementsByTagName("button");
        for (i = 0; i < b.length; i++) {
            bindPress(b[i], (function (btn) {
                return function () { if (onAction) { onAction(btn.getAttribute("data-a"), btn); } };
            }(b[i])));
        }
    }

    function closeDialog() {
        var ov = overlay();
        onAction = null;
        show(ov, false);
        setTimeout(function () { if (!onAction) { ov.innerHTML = ""; } }, 300);
    }

    function dialogOpen() { return !hasClass(overlay(), "hidden"); }

    function button(action, label, cls, id) {
        return '<button type="button" class="lrow ' + (cls || "") + '" data-a="' + esc(action) + '"' +
            (id ? ' id="' + esc(id) + '"' : "") + ">" + label + "</button>";
    }

    // buttonPair(left, right) puts two button HTML strings side by side.
    function buttonPair(left, right) {
        return '<table class="dbuttons"><tr><td>' + left + "</td><td>" + right + "</td></tr></table>";
    }

    // langDialog(o) lets the user choose a language.
    // o: { setting, systemLang, title, autoLabel, cancel, onPick(code) }
    function langDialog(o) {
        var codes = languages(), html, i;
        html = '<div class="dtitle">' + esc(o.title) + "</div>";
        html += button("auto", '<span class="lname">' + esc(o.autoLabel) + '</span><span class="lauto">' +
            esc(langName(systemLangCode(o.systemLang))) + "</span>", o.setting === "auto" ? "sel" : "", "ak-lang-auto");
        for (i = 0; i < codes.length; i++) {
            html += button(codes[i], flagImg(codes[i]) + '<span class="lname">' + esc(langName(codes[i])) + "</span>",
                o.setting === codes[i] ? "sel" : "", "ak-lang-" + codes[i]);
        }
        html += button("", esc(o.cancel), "cancel", "ak-lang-cancel");
        dialog(html, function (a) {
            closeDialog();
            if (a) { o.onPick(a); }
        });
    }

    // langButton(cell, code, setting, autoLabel, onPress) draws the button
    // that shows the language in use.
    function langButton(cell, code, setting, autoLabel, onPress) {
        var html = flagImg(code) + '<span class="lname">' + esc(langName(code)) + "</span>" +
            (setting === "auto" ? '<span class="lauto">' + esc(autoLabel) + "</span>" : "");
        if (setHtml(cell, '<button type="button" id="ak-lang" class="small lang">' + html + "</button>")) {
            bindPress($("ak-lang"), onPress);
        }
    }

    // ------------------------------------------------------------ timers

    // schedule(fn, ms) runs fn once after ms; a new call replaces the old.
    var timers = {};
    function schedule(name, fn, ms) {
        if (timers[name]) { clearTimeout(timers[name]); }
        timers[name] = setTimeout(function () { timers[name] = null; fn(); }, ms);
    }

    // press(id) sends mousedown and mouseup to an element, like a finger
    // that taps without moving.
    function press(id) {
        var target = $(id), types = ["mousedown", "mouseup"], i, ev;
        if (!target) { return false; }
        for (i = 0; i < types.length; i++) {
            ev = document.createEvent("MouseEvents");
            ev.initMouseEvent(types[i], true, true, window, 1, 0, 0, 0, 0, false, false, false, false, 0, null);
            target.dispatchEvent(ev);
        }
        return true;
    }

    // ------------------------------------------------------------ loading
    //
    // Until the first answer of the server, the kit shows a loading screen
    // with the app icon, its name and three dots that grow one after the
    // other. E-ink: one class change every LOAD_STEP_MS, no animation.
    // The app shows its connection error only when offline() says so: after
    // lostAfter ms without any answer, or at once when the server stops
    // answering after it had answered.
    var LOAD_STEP_MS = 600;
    var link = { state: "none", started: 0, lostAfter: 10000, onLost: null, step: 0 };

    function loadingStep() {
        var box = $("ak-loading");
        if (link.state !== "loading" || !box) { return; }
        link.step = (link.step + 1) % 4;
        $("ak-dots").className = "ldots step" + link.step;
        schedule("ak-dots", loadingStep, LOAD_STEP_MS);
    }

    function loadingEnd() {
        var box = $("ak-loading");
        if (box) { show(box, false); }
        removeClass(document.body, "ak-busy");
        if (timers["ak-dots"]) { clearTimeout(timers["ak-dots"]); timers["ak-dots"] = null; }
        if (timers["ak-lost"]) { clearTimeout(timers["ak-lost"]); timers["ak-lost"] = null; }
    }

    // loading({name, icon, lostAfter, onLost}) shows the loading screen.
    // It is a normal block, and the class ak-busy on <body> hides everything
    // else: WebKit 534 on the Kindle did not paint a fixed overlay shown
    // while the page loads (the page showed through).
    function loading(o) {
        var box = $("ak-loading"), d = "", i, h = Math.max(400, (window.innerHeight || 1200) - 60);
        if (!box) {
            box = document.createElement("div");
            box.id = "ak-loading";
            box.className = "loading";
            document.body.appendChild(box);
        }
        for (i = 0; i < 3; i++) { d += '<td><span class="ldot ldot' + i + '"></span></td>'; }
        box.innerHTML = '<table class="lbox" style="height:' + h + 'px"><tr><td>' +
            (o.icon ? '<img class="licon" src="' + esc(o.icon) + '" alt="">' : "") +
            '<div class="ltitle">' + esc(o.name || "") + "</div>" +
            '<table id="ak-dots" class="ldots step0"><tr>' + d + "</tr></table>" +
            "</td></tr></table>";
        show(box, true);
        addClass(document.body, "ak-busy");
        link.state = "loading";
        link.started = now();
        link.step = 0;
        if (o.lostAfter) { link.lostAfter = o.lostAfter; }
        link.onLost = o.onLost || null;
        schedule("ak-dots", loadingStep, LOAD_STEP_MS);
        // A request that hangs gives no answer at all: give up after lostAfter.
        schedule("ak-lost", function () {
            if (link.state !== "loading") { return; }
            link.state = "lost";
            loadingEnd();
            if (link.onLost) { link.onLost(); }
        }, link.lostAfter);
    }

    // online() is called by the app for every good answer of the server.
    function online() {
        if (link.state === "loading") { loadingEnd(); }
        link.state = "online";
    }

    // offline() is called by the app when a request got no answer. It
    // returns true if the app should show its connection error now.
    function offline() {
        if (link.state === "loading") {
            if (now() - link.started < link.lostAfter) { return false; }
            loadingEnd();
        }
        link.state = "lost";
        return true;
    }

    function isLoading() { return link.state === "loading"; }

    // Test hook: the session names elements (comma list) that are pressed
    // one after the other, 3 seconds apart, starting 4 seconds after load.
    // "scroll-N" scrolls the page to N px instead (to see a long page).
    function autotest() {
        if (!session || !session.autotest) { return; }
        var ids = session.autotest.split(","), i = 0;
        function next() {
            if (i >= ids.length) { return; }
            if (/^scroll-[0-9]+$/.test(ids[i])) { window.scrollTo(0, parseInt(ids[i].substring(7), 10)); }
            else { press(ids[i]); }
            i++;
            setTimeout(next, 3000);
        }
        setTimeout(next, 4000);
    }

    // init({appId, prefix, onShow, name, icon, lostAfter, onLost}) sets up
    // the kit. onShow runs when the app comes to the front again. With name
    // or icon, the loading screen shows until the app calls online().
    function init(o) {
        cfg.appId = o.appId || "";
        if (o.prefix !== undefined) { cfg.prefix = o.prefix; }
        try {
            kindle.appmgr.ongo = function () { if (o.onShow) { o.onShow(); } };
        } catch (e) { /* outside the Kindle */ }
        if (o.name || o.icon) { loading(o); }
        autotest();
    }

    return {
        session: session, init: init, $: $, bindPress: bindPress, setActive: setActive, show: show,
        setText: setText, setHtml: setHtml, esc: esc, fmt: fmt, hasClass: hasClass,
        addClass: addClass, removeClass: removeClass,
        t: t, lang: lang, setLang: setLang, langName: langName, flagImg: flagImg,
        languages: languages, systemLangCode: systemLangCode,
        api: api, chrome: chrome, segmented: segmented, iconImg: iconImg, setIcon: setIcon,
        dialog: dialog, closeDialog: closeDialog, dialogOpen: dialogOpen, button: button,
        buttonPair: buttonPair, langDialog: langDialog, langButton: langButton,
        schedule: schedule, press: press,
        loading: loading, online: online, offline: offline, isLoading: isLoading,
        TAP_SLOP: TAP_SLOP
    };
}());
