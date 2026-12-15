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
    var DOTS_MS = 600;         // busy dots: one step (dotsHtml)
    var dots = { step: 1, cells: [] };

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
    // A box with the class "ak-scroll" (fixed height, overflow hidden)
    // scrolls the same way when the finger starts in it, also in a dialog.
    // The dialog overlay is such a box itself: a dialog longer than the
    // screen scrolls with the finger (a box inside it scrolls first).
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

    // scrollBox(node) finds the "ak-scroll" box around node, or null.
    function scrollBox(n) {
        while (n && typeof n.className === "string") {
            if (hasClass(n, "ak-scroll")) { return n; }
            n = n.parentNode;
        }
        return null;
    }

    // moveTo scrolls what the finger moves: its scroll box, else the page.
    function moveTo(t, y) {
        if (t.box) {
            y = Math.max(0, Math.round(y));
            if (y !== t.box.scrollTop) { t.box.scrollTop = y; }
        } else {
            scrollPage(y);
        }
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
            moveTo(t, y);
        } else if (!t.timer) {
            t.timer = setTimeout(function () {
                t.timer = null;
                if (touch === t) { t.drawn = now(); moveTo(t, t.want); }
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
            var box = scrollBox(ev.target);
            touch = { x: ev.screenX, y: ev.screenY, top: box ? box.scrollTop : window.pageYOffset, time: now(),
                      moved: false, swipe: 0, after: 0, el: null, fn: null, want: 0, drawn: 0, timer: null, box: box };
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
                moveTo(t, t.top + t.swipe * Math.round((t.box ? t.box.clientHeight : window.innerHeight) * SWIPE_PART));
            } else if (t.moved) {
                moveTo(t, t.top + t.y - ev.screenY);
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
        var was = hasClass(el, "hidden");
        if (visible) { removeClass(el, "hidden"); } else { addClass(el, "hidden"); }
        if (dots.cells.length && was === !!visible) { syncDots(); }
    }

    // setText and setHtml change the page only when the content changed:
    // every change costs an e-ink refresh. A cell whose HTML has busy dots
    // (dotsHtml, kit 3.4) is in dots.cells, so the dots step on the page
    // too; new content without dots takes it out again.
    function setText(el, text) {
        el = $(el);
        if (el.textContent === text) { return; }
        el.textContent = text;
        if (el.getAttribute("data-v")) { el.setAttribute("data-v", ""); }
        dotsCell(el, false);
    }
    function setHtml(el, html) {
        el = $(el);
        if (el.getAttribute("data-v") === html) { return false; }
        el.setAttribute("data-v", html);
        el.innerHTML = html;
        dotsCell(el, html.indexOf('class="akdots') >= 0);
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

    // The language: the one of the last status (setLang), else the one of
    // the session, else (kit 3.2) the one the page used before its last
    // reload (window.name), so a page that lost its server after a reload
    // still speaks the app's language, else English.
    function lang() {
        if (current && I18N[current]) { return current; }
        if (session && I18N[session.lang]) { return session.lang; }
        if (I18N[winGet("lang")]) { return winGet("lang"); }
        return "en";
    }
    function setLang(code) {
        if (code && I18N[code]) {
            current = code;
            if (winGet("lang") !== code) { winSet("lang", code); }
        }
    }

    // lookup(fullKey, key, args) prints the text of fullKey in the language
    // in use, else in English, else key; args fill {1}, {2} ...
    function lookup(k, key, args) {
        var c = I18N[lang()] || {}, e = I18N.en || {};
        var text = c[k] !== undefined ? c[k] : (e[k] !== undefined ? e[k] : key);
        if (args.length < 2) { return text; }
        var list = [text], i;
        for (i = 1; i < args.length; i++) { list.push(args[i]); }
        return fmt.apply(null, list);
    }

    // t(key, args...) prints the text of prefix+key (the app's texts).
    function t(key) { return lookup(cfg.prefix + key, key, arguments); }

    // kt(key, args...) prints the text of kit.key (appkit/i18n).
    function kt(key) { return lookup("kit." + key, key, arguments); }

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
    // It adds the token t and a cache buster "_"; an app's own parameters
    // use other names (the server refuses a name given twice).
    //
    // A page can outlive its session: a closed app stays paused, and the
    // next opening may write a new session.js (port and token) and start a
    // new server. A page that still held the old one asked a dead port and
    // showed its connection error for good (kit 2.1 on a Paperwhite 4).
    // So when a request gets no answer (status 0) or the server refuses
    // the token, the kit reads session.js again; if it holds another
    // session, the page loads again (reload(true), at most once in 30 s),
    // or, within those 30 s, takes the new port and token at once and sends
    // the request again. Answer 205 (app_reload) reloads the page.
    // While the app is paused (closed, in the background), requests wait
    // and go out when it comes back (see "pause and resume").
    function api(path, done) {
        if (!session) { done(null, 0); return; }
        if (life.paused) { life.held.push([path, done]); return; }
        send(path, done, false);
    }

    function send(path, done, again) {
        var x = new XMLHttpRequest();
        var sep = path.indexOf("?") < 0 ? "?" : "&";
        link.inflight++;
        x.onreadystatechange = function () {
            if (x.readyState !== 4) { return; }
            var data = null;
            link.inflight = Math.max(0, link.inflight - 1);
            if (x.status === 205 && reload(false)) { return; }
            try { data = JSON.parse(x.responseText); } catch (e) { data = null; }
            if (!again && (x.status === 0 || (x.status === 403 && data && data.error === "token"))) {
                readSession(function (fresh) {
                    if (!fresh || (fresh.port === session.port && fresh.token === session.token)) {
                        done(data, x.status);
                        return;
                    }
                    if (reload(true)) { return; }
                    session.port = fresh.port;
                    session.token = fresh.token;
                    send(path, done, true);
                });
                return;
            }
            done(data, x.status);
        };
        x.open("GET", "http://127.0.0.1:" + session.port + "/api/" + path + sep +
               "t=" + session.token + "&_=" + now(), true);
        x.send(null);
    }

    // readSession(cb) loads session.js once more, past any cache, and calls
    // cb(session) with what it holds, or cb(null) if it is missing (the app
    // closed) or does not load within 3 s. window.AK_SESSION keeps the
    // session the page uses.
    function readSession(cb) {
        var el = null, finished = false, timer = null;
        function end(ok) {
            if (finished) { return; }
            finished = true;
            if (timer) { clearTimeout(timer); }
            var fresh = ok ? window.AK_SESSION : null;
            window.AK_SESSION = session;
            if (el && el.parentNode) { el.parentNode.removeChild(el); }
            cb(fresh && fresh.port && fresh.token ? fresh : null);
        }
        try {
            window.AK_SESSION = null;
            el = document.createElement("script");
            el.type = "text/javascript";
            el.onload = function () { end(true); };
            el.onerror = function () { end(false); };
            timer = setTimeout(function () { end(false); }, 3000);
            el.src = "session.js?_=" + now();
            document.body.appendChild(el);
        } catch (e) { end(false); }
    }

    // winGet(key), winSet(key, value): short values that survive a reload
    // of the page, in window.name ("ak;reload=TIME;lang=de"; no storage
    // needed). "ak-reload:TIME" is the form of kit 2.1 to 3.1.
    function winVals() {
        var o = {}, s = String(window.name || ""), m = /^ak-reload:([0-9]+)$/.exec(s), p, i, kv;
        if (m) { o.reload = m[1]; return o; }
        if (s.indexOf("ak;") !== 0) { return o; }
        p = s.substring(3).split(";");
        for (i = 0; i < p.length; i++) {
            kv = /^([a-z]+)=([A-Za-z0-9_-]*)$/.exec(p[i]);
            if (kv) { o[kv[1]] = kv[2]; }
        }
        return o;
    }
    function winGet(key) { var v = winVals()[key]; return v === undefined ? "" : v; }
    function winSet(key, value) {
        var o = winVals(), out = [], k;
        o[key] = String(value);
        for (k in o) { if (o.hasOwnProperty(k) && o[k] !== "") { out.push(k + "=" + o[k]); } }
        try { window.name = "ak;" + out.join(";"); } catch (e) { /* no window.name */ }
    }

    // reload(auto) loads the page again, so it reads session.js, its texts
    // and scripts anew; true if it did. An automatic reload (auto true)
    // happens at most once in RELOAD_GAP_MS: window.name keeps its time
    // across the reload (no storage needed), so a page that still gets an
    // old session after its reload cannot loop. AK.reload() (a button,
    // app_reload) always reloads.
    var RELOAD_GAP_MS = 30000;
    function reload(auto) {
        var m = winGet("reload"), t = now(), last;
        if (auto && m) {
            last = parseInt(m, 10);
            if (t >= last && t - last < RELOAD_GAP_MS) { return false; }
        }
        if (auto) { winSet("reload", t); }
        try {
            window.location.reload(true);
            return true;
        } catch (e) { return false; }
    }

    // relaunch() (kit 3.2) opens the app once more through its library
    // entry (AK_RELAUNCH in i18n.js, see ak_relaunch_url): the same path as
    // a tap on the tile, which starts the app's server again and brings the
    // page back (kept: same port and token). True if it could ask for it.
    // userReload() is AK.reload(), the Reload button: with no server
    // (the page is lost, or session.js is gone: the session ended) it
    // relaunches, else it loads the page again.
    function relaunchUrl() {
        var url = String(window.AK_RELAUNCH || "");
        return /^app:\/\/[A-Za-z0-9._-]+\/mnt\/us\/documents\/[A-Za-z0-9._-]+\.sh$/.test(url) ? url : "";
    }
    function relaunch() {
        var url = relaunchUrl();
        if (!url) { return false; }
        try {
            kindle.appmgr.start(url);
            return true;
        } catch (e) { return false; }
    }
    function userReload() {
        if (link.state === "lost" && relaunch()) { return true; }
        if (!relaunchUrl()) { return reload(false); }
        // The page does not know yet whether its server is still there
        // (the in-app Reload of a page that looks fine): without session.js
        // the session has ended, and only opening the app again helps.
        readSession(function (fresh) {
            if (!fresh && relaunch()) { return; }
            reload(false);
        });
        return true;
    }

    // hex(text) encodes text as UTF-8 bytes in hex digits, for values that
    // the server refuses in plain form, such as paths (param_hex).
    function hex(text) {
        var s = unescape(encodeURIComponent(String(text))), out = "", i, c;
        for (i = 0; i < s.length; i++) {
            c = s.charCodeAt(i);
            out += (c < 16 ? "0" : "") + c.toString(16);
        }
        return out;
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

    // The overlay is a scroll box (class ak-scroll): a dialog longer than
    // the screen scrolls with the finger like the page.
    function overlay() {
        var ov = $("ak-overlay");
        if (!ov) {
            ov = document.createElement("div");
            ov.id = "ak-overlay";
            ov.className = "overlay ak-scroll hidden";
            document.body.appendChild(ov);
        }
        return ov;
    }

    // dialogTitle(html) is the text of the first title (class dtitle).
    function dialogTitle(html) {
        var m = /class="dtitle">([^<]*)</.exec(html);
        return m ? m[1] : "";
    }

    // dialog(html, handler) shows HTML in a full-screen overlay. Every
    // button with data-a="NAME" calls handler(NAME, button). A dialog with
    // the title of the one on the screen (a redraw, such as a checkbox that
    // changed) keeps its scroll position; any other starts at the top.
    function dialog(html, handler) {
        var ov = overlay(), b, i, title = dialogTitle(html);
        var keep = !hasClass(ov, "hidden") && ov.getAttribute("data-title") === title;
        onAction = handler;
        ov.innerHTML = '<div class="dialog">' + html + "</div>";
        linkSeen = {};
        ov.setAttribute("data-title", title);
        if (!keep && ov.scrollTop) { ov.scrollTop = 0; }
        show(ov, true);
        b = ov.getElementsByTagName("button");
        for (i = 0; i < b.length; i++) {
            bindPress(b[i], (function (btn) {
                return function () { if (onAction) { onAction(btn.getAttribute("data-a"), btn); } };
            }(b[i])));
        }
        syncDots();
    }

    function closeDialog() {
        var ov = overlay();
        onAction = null;
        show(ov, false);
        if (ov.scrollTop) { ov.scrollTop = 0; }
        setTimeout(function () { if (!onAction) { ov.innerHTML = ""; } }, 300);
        syncDots();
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
    // o: { setting, systemLang, title, autoLabel, cancel, onPick(code), onCancel() }
    // onCancel (optional) runs after Cancel closed the dialog.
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
            if (a) { o.onPick(a); } else if (o.onCancel) { o.onCancel(); }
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

    // quickDialog(list, labels, selected, onSave, o) lets the user switch
    // quick actions on and off: one checkbox row per name in list, labels
    // {name: text}, selected the names that are on. Save calls
    // onSave(names that are on, in the order of list); Cancel closes.
    // o (optional): {title, hint, save, cancel} replaces the kit texts;
    // o.onCancel() runs after Cancel closed the dialog.
    // Ids: ak-quick-NAME, ak-quick-ok, ak-quick-cancel.
    function quickDialog(list, labels, selected, onSave, o) {
        var chosen = {}, i;
        o = o || {};
        for (i = 0; selected && i < selected.length; i++) { chosen[selected[i]] = true; }
        function label(n) { return labels && labels[n] !== undefined ? labels[n] : n; }
        function draw() {
            var html = '<div class="dtitle">' + esc(o.title || kt("quickTitle")) + "</div>" +
                '<div class="dhint">' + esc(o.hint || kt("quickHint")) + "</div>", j, on;
            for (j = 0; j < list.length; j++) {
                on = !!chosen[list[j]];
                html += button("q:" + list[j], '<span class="box' + (on ? " on" : "") + '"></span><span class="lname">' +
                    esc(label(list[j])) + "</span>", "check" + (on ? " sel" : ""), "ak-quick-" + list[j]);
            }
            html += buttonPair(button("#cancel", esc(o.cancel || kt("cancel")), "cancel", "ak-quick-cancel"),
                               button("#ok", esc(o.save || kt("save")), "ok", "ak-quick-ok"));
            dialog(html, function (a) {
                var pick = [], k;
                if (a === "#cancel") { closeDialog(); if (o.onCancel) { o.onCancel(); } return; }
                if (a === "#ok") {
                    for (k = 0; k < list.length; k++) { if (chosen[list[k]]) { pick.push(list[k]); } }
                    closeDialog();
                    onSave(pick);
                    return;
                }
                if (a && a.indexOf("q:") === 0) {
                    chosen[a.substring(2)] = !chosen[a.substring(2)];
                    draw();
                }
            });
        }
        draw();
    }

    // A folder name has at most NAME_MAX characters (ak_valid_name in
    // appkit.sh: the same count, and at most 4 bytes per character, 160).
    var NAME_MAX = 40;

    // nameChars(text) counts characters as people see them: a character
    // outside the basic plane (two UTF-16 units) counts once, like the
    // server, which counts UTF-8 characters.
    function nameChars(v) { return String(v).replace(/[\uD800-\uDBFF][\uDC00-\uDFFF]/g, "_").length; }

    // folderNameError(name) checks a new folder name like ak_valid_name in
    // appkit.sh and returns the key of a kit text, or "" if it is valid.
    function folderNameError(v) {
        if (v === "") { return "folderNameEmpty"; }
        if (nameChars(v) > NAME_MAX) { return "folderNameLong"; }
        if (/[\/\\:*?"<>|\x00-\x1f\x7f]/.test(v) || /^[. ]/.test(v) || /[. ]$/.test(v)) { return "folderNameBad"; }
        return "";
    }

    // folderPicker(start, onPick, o) lets the user choose a folder below
    // /mnt/us: the path, "one level up", a list of the subfolders (tap one
    // to open it; the list scrolls with the finger), Cancel and "Choose
    // this folder", which calls onPick(path). It asks the app server
    // "dirs?p=HEX" (reply_dirs in server.sh); a start folder that cannot be
    // read falls back to /mnt/us.
    // o (optional):
    //   action, title   replace the action name "dirs" and the title
    //   onCancel()      runs after Cancel closed the picker
    //   edit: true      adds "New folder" and "Rename" (the shown folder).
    //                   The app routes "mkdir" (reply_mkdir) and "rename"
    //                   (reply_rename); mkdirAction and renameAction
    //                   replace these names.
    // Ids: ak-folder-up, ak-folder-N (N = row), ak-folder-new,
    // ak-folder-rename, ak-folder-ok, ak-folder-cancel; in the name
    // dialog ak-folder-name (text field), ak-folder-name-ok,
    // ak-folder-name-cancel.
    function folderPicker(start, onPick, o) {
        var cur = null, closed = false, error = false, seq = 0, ask = null;
        o = o || {};
        function close() { closed = true; closeDialog(); }
        function listHeight() { return Math.max(240, (window.innerHeight || 1200) - (o.edit ? 720 : 600)); }
        function baseName(p) { return p.substring(p.lastIndexOf("/") + 1); }
        function canRename() { return !!(cur && cur.parent && !cur.fixed); }
        function draw() {
            var html = '<div class="dtitle">' + esc(o.title || kt("folderTitle")) + "</div>", rows = "", i;
            if (cur) {
                html += '<div class="dline fpath">' + esc(cur.path) + "</div>" +
                    button("#up", '<img class="ficon" src="icons/up.svg" alt="">' + esc(kt("folderUp")),
                           "fup" + (cur.parent ? "" : " inactive"), "ak-folder-up");
                for (i = 0; i < cur.dirs.length; i++) {
                    rows += button("d:" + i, esc(cur.dirs[i]), "fdir", "ak-folder-" + i);
                }
                if (!cur.dirs.length) { rows = '<div class="dhint">' + esc(kt("folderEmpty")) + "</div>"; }
                html += '<div id="ak-folder-list" class="ak-scroll flist" style="height:' + listHeight() + 'px">' + rows + "</div>";
                if (cur.more) { html += '<div class="dhint">' + esc(kt("folderMore", cur.dirs.length)) + "</div>"; }
                if (o.edit) {
                    html += buttonPair(
                        button("#new", '<img class="ficon" src="icons/folder-new.svg" alt="">' + esc(kt("folderNew")), "fedit", "ak-folder-new"),
                        button("#rename", '<img class="ficon" src="icons/edit.svg" alt="">' + esc(kt("folderRename")),
                               "fedit" + (canRename() ? "" : " inactive"), "ak-folder-rename"));
                }
            }
            if (error) { html += '<div class="dline">' + esc(kt("folderError")) + "</div>"; }
            else if (!cur) { html += '<div class="dline">' + esc(kt("loading")) + "</div>"; }
            html += buttonPair(button("#cancel", esc(kt("cancel")), "cancel", "ak-folder-cancel"),
                               button("#ok", esc(kt("folderChoose")), "ok" + (cur ? "" : " inactive"), "ak-folder-ok"));
            dialog(html, function (a) {
                if (a === "#cancel") { close(); if (o.onCancel) { o.onCancel(); } return; }
                if (!cur) { return; }
                if (a === "#ok") { close(); onPick(cur.path); return; }
                if (a === "#up") { if (cur.parent) { load(cur.parent); } return; }
                if (a === "#new" && o.edit) { ask = { mode: "new", value: "", error: "" }; drawName(); return; }
                if (a === "#rename" && o.edit && canRename()) {
                    ask = { mode: "rename", value: baseName(cur.path), error: "" };
                    drawName();
                    return;
                }
                if (a && a.indexOf("d:") === 0) {
                    load(cur.path + "/" + cur.dirs[parseInt(a.substring(2), 10)]);
                }
            });
        }
        // drawName() shows the name dialog for a new folder in the shown
        // folder, or for a new name of the shown folder.
        function drawName() {
            var isNew = ask.mode === "new";
            var html = '<div class="dtitle">' + esc(kt(isNew ? "folderNewTitle" : "folderRenameTitle")) + "</div>" +
                '<div class="dline fpath">' + esc(cur.path) + "</div>" +
                '<input type="text" id="ak-folder-name" class="textin" value="' + esc(ask.value) + '">' +
                '<div id="ak-folder-count" class="' + countClass(ask.value) + '">' + esc(countText(ask.value)) + "</div>" +
                '<div class="dhint">' + esc(kt("folderNameHint")) + "</div>" +
                (ask.error ? '<div class="dline">' + esc(ask.error) + "</div>" : "") +
                buttonPair(button("#ncancel", esc(kt("cancel")), "cancel", "ak-folder-name-cancel"),
                           button("#nok", esc(kt(isNew ? "folderCreate" : "folderRenameOk")), "ok", "ak-folder-name-ok"));
            dialog(html, function (a) {
                if (a === "#ncancel") { ask = null; draw(); return; }
                if (a === "#nok") { submit(); }
            });
            // The counter follows the field: on "input" and "keyup" (the
            // Kindle keyboard sends both into mesquite), and every 500 ms
            // as a fallback. It changes the page only when the count changes.
            var field = $("ak-folder-name");
            if (field && field.addEventListener) {
                field.addEventListener("input", count, false);
                field.addEventListener("keyup", count, false);
            }
            schedule("ak-count", countTick, 500);
        }
        function countText(v) { return kt("folderCount", nameChars(v), NAME_MAX); }
        function countClass(v) {
            var n = nameChars(v);
            return "fcount" + (n >= NAME_MAX ? " full" : "") + (n > NAME_MAX ? " over" : "");
        }
        // count() shows the number of characters in the name field; at the
        // limit the counter turns black, above it the text is struck out.
        function count() {
            var field = $("ak-folder-name"), box = $("ak-folder-count"), v;
            if (!ask || closed || !field || !box) { return; }
            v = String(field.value);
            setText(box, countText(v));
            if (box.className !== countClass(v)) { box.className = countClass(v); }
        }
        function countTick() {
            if (!ask || closed) { return; }
            count();
            schedule("ak-count", countTick, 500);
        }
        // submit() checks the name and asks the server; on success the
        // picker shows the new (or renamed) folder.
        function submit() {
            var input = $("ak-folder-name"), v = input ? String(input.value) : ask.value, bad = folderNameError(v), mine, act;
            ask.value = v;
            if (bad) { ask.error = kt(bad, NAME_MAX); drawName(); return; }
            if (ask.mode === "rename" && v === baseName(cur.path)) { ask = null; draw(); return; }
            mine = ++seq;
            act = ask.mode === "new" ? (o.mkdirAction || "mkdir") : (o.renameAction || "rename");
            api(act + "?p=" + hex(cur.path) + "&n=" + hex(v), function (data) {
                var e = data && data.error;
                if (closed || mine !== seq || !ask) { return; }
                if (data && data.ok && data.path) { ask = null; load(data.path); return; }
                ask.error = kt(e === "exists" ? "folderExists" : e === "name" ? "folderNameBad" :
                               e === "long" ? "folderNameLong" : e === "fixed" ? "folderFixed" : "folderFailed", NAME_MAX);
                drawName();
            });
        }
        // load(path) asks for the subfolders of path ("" for /mnt/us). Only
        // the answer to the last request counts.
        function load(path) {
            var mine = ++seq;
            api((o.action || "dirs") + (path ? "?p=" + hex(path) : ""), function (data) {
                if (closed || mine !== seq) { return; }
                if (data && data.ok && data.dirs) {
                    cur = data;
                    error = false;
                } else if (!cur && path) {
                    load("");
                    return;
                } else {
                    error = true;
                }
                draw();
            });
        }
        draw();
        load(start || "");
    }

    // ------------------------------------------------------------ links

    // openUrl(url) opens url in the Kindle's browser: appmgrd starts
    // "app://com.lab126.browser?view=URL" (firmware 5.18.1, checked in the
    // emulator). The app is paused meanwhile; closing the browser brings it
    // back. false outside the Kindle. url: a plain https address of the app
    // (no spaces, no "#").
    function openUrl(url) {
        try {
            kindle.appmgr.start("app://com.lab126.browser?view=" + url);
            return true;
        } catch (e) { return false; }
    }

    // linkButtons(links) is the HTML of one button per link, links a list
    // of {label, url}: the label, and the address in small letters below.
    // Ids ak-link-N. linkAction handles their taps.
    function linkButtons(links) {
        var html = "", i;
        for (i = 0; i < links.length; i++) {
            html += button("ak-link:" + i, esc(links[i].label) + '<span class="lurl">' + esc(links[i].url) + "</span>",
                           "linkrow", "ak-link-" + i);
        }
        return html;
    }

    // linkText(text, links) is the HTML of a text with links in it, for the
    // words of a notice ("[MIT license](license)"): each "[words](name)"
    // becomes a link button with these words for the address links[name]
    // (links: {name: url}); the rest of the text is escaped. A name that
    // links lacks leaves the plain words. Ids ak-link-NAME, and
    // ak-link-NAME-2 ... when a name comes again before the next dialog().
    // The words are one button: keep them short. linkAction handles taps.
    var linkSeen = {};
    function linkText(text, links) {
        var re = /\[([^\]]+)\]\(([a-z0-9_-]+)\)/g, html = "", last = 0, m, n, id;
        text = String(text);
        while ((m = re.exec(text)) !== null) {
            html += esc(text.substring(last, m.index));
            last = re.lastIndex;
            if (!links || !links.hasOwnProperty(m[2])) { html += esc(m[1]); continue; }
            n = linkSeen[m[2]] = (linkSeen[m[2]] || 0) + 1;
            id = "ak-link-" + m[2] + (n > 1 ? "-" + n : "");
            html += '<button type="button" class="ilink" data-a="ak-link:' + esc(m[2]) + '" id="' + esc(id) + '">' +
                esc(m[1]) + "</button>";
        }
        return html + esc(text.substring(last));
    }

    // repoFile(repo, path) is the address of a file of a GitHub repository
    // on its branch main; repoLinks(repo) the files every app names in its
    // info dialog, for linkText: license (LICENSE), notice (NOTICE.md),
    // third (THIRD_PARTY.md), changes (CHANGELOG.md).
    function repoFile(repo, path) { return repo + "/blob/main/" + path; }
    function repoLinks(repo) {
        return { license: repoFile(repo, "LICENSE"), notice: repoFile(repo, "NOTICE.md"),
                 third: repoFile(repo, "THIRD_PARTY.md"), changes: repoFile(repo, "CHANGELOG.md") };
    }

    // linkAction(a, links, back) handles the action a of a dialog with
    // linkButtons(links) (links a list) or linkText(text, links) (links
    // {name: url}): it asks first (the browser needs Wi-Fi and leaves the
    // app), then opens the address; Cancel and Open both call back(), which
    // draws the dialog the links were in again. Returns true if a was a
    // link of links, else false (so a dialog with both kinds asks one,
    // then the other). Ids ak-link-ok, ak-link-cancel.
    function linkAction(a, links, back) {
        var l, key;
        if (!a || a.indexOf("ak-link:") !== 0 || !links) { return false; }
        key = a.substring(8);
        if (!links.hasOwnProperty(key)) { return false; }
        l = links[key];
        l = { url: typeof l === "string" ? l : l.url };
        dialog('<div class="dtitle">' + esc(kt("linkTitle")) + "</div>" +
               '<div class="dline fpath">' + esc(l.url) + "</div>" +
               '<div class="dhint">' + esc(kt("linkHint")) + "</div>" +
               buttonPair(button("#cancel", esc(kt("cancel")), "cancel", "ak-link-cancel"),
                          button("#open", esc(kt("linkOpen")), "ok", "ak-link-ok")),
               function (b) {
                   if (b !== "#open" && b !== "#cancel") { return; }
                   back();
                   if (b === "#open") { openUrl(l.url); }
               });
        return true;
    }

    // ------------------------------------------------------------ icon buttons and toast (kit 3.1)

    // ibutton(action, label, icon, cls, id) is a dialog button (like
    // button) with a kit icon (icons/ICON.svg) in front of its label, both
    // centered. label is HTML (escaped by the caller).
    function ibutton(action, label, icon, cls, id) {
        return button(action, '<img class="bicon" src="icons/' + esc(icon) + '.svg" alt=""><span class="blabel">' + label + "</span>",
                      "ibtn " + (cls || ""), id);
    }

    // toast(text, icon, ms) shows a short message at the bottom of the
    // screen for ms (TOAST_MS) and hides it again. It blocks nothing: the
    // page below takes taps and scrolls as before. A new toast replaces the
    // one on the screen. Id ak-toast.
    var TOAST_MS = 4000;
    function toast(text, icon, ms) {
        var el = $("ak-toast");
        if (!el) {
            el = document.createElement("div");
            el.id = "ak-toast";
            el.className = "toast hidden";
            document.body.appendChild(el);
        }
        setHtml(el, (icon ? '<img class="ticon" src="icons/' + esc(icon) + '.svg" alt="">' : "") +
                '<span class="tlabel">' + esc(text) + "</span>");
        show(el, true);
        schedule("ak-toast", toastHide, ms || TOAST_MS);
    }
    function toastHide() {
        var el = $("ak-toast");
        if (timers["ak-toast"]) { clearTimeout(timers["ak-toast"]); timers["ak-toast"] = null; }
        if (el) { show(el, false); }
    }

    // ------------------------------------------------------------ busy dots (kit 3.2)
    //
    // dotsHtml(text) is text (escaped) with its "…" at the end replaced by
    // three dots that appear one after the other, ".", "..", "...", and
    // again: something runs ("Checking", "Updating to X"). The three dots
    // are always there and only their visibility changes, so the line
    // keeps its width. E-ink: one class change every DOTS_MS, no
    // animation, and one timer ("ak-udots") for all dots in sight: in the
    // open dialog, else in the cells of the page that got them through
    // setHtml (kit 3.4: the update banner, and any cell of the app, such
    // as a state line or a button "Please wait …"). syncDots() starts it
    // when there are dots in sight and stops it at once when there are
    // none (another state, the dialog closed, the cell hidden) or the app
    // is paused, loading or without a server. The kit calls it after every
    // change of the dialog, of a cell with dots, of its visibility (show)
    // and of the loading state; an app may call it (AK.syncDots) after it
    // hid an element in another way.
    function dotsCell(el, on) {
        var i, at = -1;
        for (i = 0; i < dots.cells.length; i++) { if (dots.cells[i] === el) { at = i; } }
        if (on && at < 0) { dots.cells.push(el); }
        if (!on && at >= 0) { dots.cells.splice(at, 1); }
        if (on || at >= 0) { syncDots(); }
    }
    // inSight(el): no element from el up to <body> has the class hidden.
    function inSight(el) {
        for (; el && el !== document.body; el = el.parentNode) {
            if (hasClass(el, "hidden")) { return false; }
        }
        return true;
    }
    function dotsHtml(text) {
        var m = /^([\s\S]*?)\s*(?:\u2026|\.\.\.)$/.exec(String(text));
        return esc(m ? m[1] : text) + '<span class="akdots ds1"><span class="akd akd1">.</span>' +
            '<span class="akd akd2">.</span><span class="akd akd3">.</span></span>';
    }
    function dotsInSight() {
        var roots, all, list = [], i, k;
        if (life.paused || link.state === "loading" || hasClass(document.body, "ak-lost")) { return list; }
        roots = dialogOpen() ? [overlay()] : dots.cells;
        for (k = 0; k < roots.length; k++) {
            if (!inSight(roots[k])) { continue; }
            all = roots[k].getElementsByTagName("span");
            for (i = 0; i < all.length; i++) {
                if (hasClass(all[i], "akdots")) { list.push(all[i]); }
            }
        }
        return list;
    }
    function dotsShow(list) {
        var i;
        for (i = 0; i < list.length; i++) {
            if (list[i].className !== "akdots ds" + dots.step) { list[i].className = "akdots ds" + dots.step; }
        }
    }
    function dotsStep() {
        var list = dotsInSight();
        if (!list.length) { return; }
        dots.step = dots.step % 3 + 1;
        dotsShow(list);
        schedule("ak-udots", dotsStep, DOTS_MS);
    }
    function syncDots() {
        var list = dotsInSight();
        if (!list.length) {
            if (timers["ak-udots"]) { clearTimeout(timers["ak-udots"]); timers["ak-udots"] = null; }
            return;
        }
        dotsShow(list);
        if (!timers["ak-udots"]) { schedule("ak-udots", dotsStep, DOTS_MS); }
    }

    // ------------------------------------------------------------ updates (kit 3)

    // The status of every kit app has "update" (update.sh, ak_update_fields).
    // updateNote(cell, status, o) draws the update banner into cell (hidden
    // when there is nothing to say): state icon, one line, its buttons, for
    // an offered, running, failed or finished update and (kit 3.1) for an
    // action after an update that is still to do (restart the Kindle or the
    // app). The app puts cell at the top of its page. updateDialog(status, o)
    // is the dialog "App updates" (settings, check, install). o.done(data)
    // runs after each answer of the server (the app draws its status
    // again). When the package version changes under the page (an update),
    // the page loads again.
    var updSeen = { pkg: "" };
    function updWhy(code) {
        switch (code) {
        case "wifi": return kt("updWifi");
        case "battery": return kt("updBattery");
        case "busy": return kt("updBusy");
        case "front": return kt("updBusy");
        case "system": return kt("updSystem");
        case "running": return kt("updRunningAlready");
        case "kpm": return kt("updKpm");
        case "backup": return kt("updBackup");
        case "none": return kt("updNone");
        case "repo": return kt("updWhyRepo");
        case "install": return kt("updWhyInstall");
        case "version": return kt("updWhyVersion");
        case "health": return kt("updWhyHealth");
        case "interrupted": return kt("updWhyInterrupted");
        case "fetch": return kt("updFetch");
        case "source": return kt("updWhySource");
        }
        return kt("updFailedShort");
    }
    function updDate(sec) {
        var d;
        if (!sec) { return kt("updNever"); }
        d = new Date(sec * 1000);
        return d.getFullYear() + "-" + (d.getMonth() < 9 ? "0" : "") + (d.getMonth() + 1) + "-" +
            (d.getDate() < 10 ? "0" : "") + d.getDate() + " " + (d.getHours() < 10 ? "0" : "") + d.getHours() + ":" +
            (d.getMinutes() < 10 ? "0" : "") + d.getMinutes();
    }
    // updChanges(text, lines) is the first lines of "what is new" as HTML.
    function updChanges(text, lines) {
        var l = String(text || "").split("\n"), out = [], i;
        for (i = 0; i < l.length && out.length < lines; i++) {
            if (/\S/.test(l[i])) { out.push(esc(l[i])); }
        }
        return out.join("<br>");
    }
    function updChangesDialog(u, back) {
        dialog('<div class="dtitle">' + esc(kt("updChangesTitle", u.version)) + "</div>" +
               '<div class="dtext updtext">' + updChanges(u.changes, 400) + "</div>" +
               ibutton("#back", esc(kt("updClose")), "close", "cancel", "ak-upd-back"),
               function (a) { if (a === "#back") { back(); } });
    }
    function updApi(path, o, after) {
        api(path, function (data, code) {
            if (after) { after(data, code); }
            if (o && o.done) { o.done(data, code); }
        });
    }
    // An action after an update (kit 3.1): restart-device or restart-app.
    function isAction(a) { return a === "restart-device" || a === "restart-app"; }
    // updNotice(action, reason) is the black box that says before the
    // install what the user must do after it (warning sign, one bold line,
    // the reason of the release below).
    function updNotice(action, reason) {
        if (!isAction(action)) { return ""; }
        return '<div class="unotice"><table class="unrow"><tr><td class="unicon"><img class="unicon" src="icons/attention.svg" alt=""></td>' +
            '<td><div class="unline">' + esc(kt(action === "restart-device" ? "updActDevice" : "updActApp")) + "</div>" +
            (reason ? '<div class="unreason">' + esc(reason) + "</div>" : "") + "</td></tr></table></div>";
    }
    // updPendText(u) is the instruction of a pending action.
    function updPendText(u) {
        return kt(u.pending === "restart-device" ? "updPendDevice" : "updPendApp", u.pending_version);
    }
    function updActButton(u, id) {
        return u.pending === "restart-device" ? ibutton("#act", esc(kt("updBtnDevice")), "restart", "next", id) :
            ibutton("#act", esc(kt("updBtnApp")), "retry", "next", id);
    }
    // banner(icon, line, sub, buttons, notice, attn) is the HTML of the
    // banner; line is text, or {html: ...} (the running state with its dots).
    function banner(icon, line, sub, btns, notice, attn) {
        return '<div class="ubanner' + (attn ? " attn" : "") + '"><table class="ubrow"><tr>' +
            '<td class="ubicon"><img class="ubicon" src="icons/' + icon + '.svg" alt=""></td>' +
            '<td class="ubtext"><div class="ubline">' + (line && line.html ? line.html : esc(line)) + "</div>" + (sub ? '<div class="ubsub">' + sub + "</div>" : "") + "</td>" +
            (btns ? '<td class="ubbtns">' + btns + "</td>" : "") + "</tr></table>" + (notice || "") + "</div>";
    }
    function updateNote(cell, s, o) {
        var u = s && s.update, html = "";
        cell = $(cell);
        if (s && s.package) {
            if (!updSeen.pkg) { updSeen.pkg = s.package; }
            else if (s.package !== updSeen.pkg && u && u.state !== "running") { updSeen.pkg = s.package; reload(false); return; }
        }
        if (u && u.enabled && isAction(u.pending)) {
            html = banner("attention", updPendText(u), u.pending_reason ? esc(u.pending_reason) : "", updActButton(u, "ak-upd-act"), "", true);
        } else if (!u || !u.enabled || u.state === "none" || !u.state) {
            show(cell, false); setHtml(cell, ""); syncDots(); return;
        } else if (u.state === "available") {
            html = banner("upd-available", kt("updAvailable", u.version), u.waiting ? esc(updWhy(u.waiting)) : "",
                          ibutton("#install", esc(kt("updBtnInstall")), "download", "next", "ak-upd-install") +
                          (u.changes ? ibutton("#changes", esc(kt("updChanges")), "notes", "", "ak-upd-changes") : ""),
                          updNotice(u.action, u.reason), false);
        } else if (u.state === "running") {
            html = banner("state-wait", { html: dotsHtml(kt("updRunning", u.version)) }, esc(kt("updRunningHint")), "", updNotice(u.action, u.reason), false);
        } else if (u.state === "failed") {
            html = banner("upd-failed", kt("updFailed", u.version),
                          esc(updWhy(u.error)) + " " + esc(s.package === u.from ? kt("updBack", u.from) : kt("updNoBack")),
                          ibutton("#install", esc(kt("updBtnRetry")), "retry", "next", "ak-upd-retry") +
                          ibutton("#ok", esc(kt("updOk")), "check", "", "ak-upd-ok"), "", false);
        } else if (u.state === "updated") {
            html = banner("state-ok", kt("updDone", u.version), "",
                          ibutton("#ok", esc(kt("updOk")), "check", "", "ak-upd-ok") +
                          (u.changes ? ibutton("#changes", esc(kt("updChanges")), "notes", "", "ak-upd-changes") : ""), "", false);
        } else {
            show(cell, false); setHtml(cell, ""); syncDots(); return;
        }
        show(cell, true);
        if (setHtml(cell, html)) {
            var b = cell.getElementsByTagName("button"), i;
            for (i = 0; i < b.length; i++) {
                bindPress(b[i], (function (btn) {
                    return function () {
                        var a = btn.getAttribute("data-a");
                        if (a === "#changes") { updChangesDialog(u, closeDialog); }
                        else if (a === "#install") { updInstall(o, null, u); }
                        else if (a === "#ok") { updApi("update-dismiss", o); }
                        else if (a === "#act") { updAct(o, null, u); }
                    };
                }(b[i])));
            }
        }
        syncDots();
    }
    // updInstall(o, back, u) starts the update; a refusal shows why. With an
    // action after the update (u.action), a dialog says it first and asks.
    // A tap shows the toast "Starting the update …" at once, and "Update
    // started" when the server has started it. back() draws the dialog the
    // tap came from again (Cancel, OK on a refusal); without back the
    // dialogs close.
    function updInstall(o, back, u) {
        function again() { if (back) { back(); } else { closeDialog(); } }
        function go() {
            toast(kt("updStarting"), "download", 60000);
            updApi("update-install", o, function (data, code) {
                if (code === 202) {
                    toast(kt("updStarted"), "download");
                    if (back || dialogOpen()) { closeDialog(); }
                    return;
                }
                toastHide();
                dialog('<div class="dtitle">' + esc(kt("updNotNow")) + "</div>" +
                       '<div class="dtext">' + esc(updWhy(data && data.error)) + "</div>" +
                       ibutton("#back", esc(kt("updOk")), "check", "ok", "ak-upd-why-ok"),
                       function (a) { if (a === "#back") { again(); } });
            });
        }
        if (!u || !isAction(u.action)) { go(); return; }
        dialog('<div class="dtitle">' + esc(kt("updConfirmTitle", u.version)) + "</div>" +
               updNotice(u.action, u.reason) +
               buttonPair(ibutton("#cancel", esc(kt("cancel")), "close", "cancel", "ak-upd-c-cancel"),
                          ibutton("#go", esc(kt("updBtnInstall")), "download", "next", "ak-upd-c-ok")),
               function (a) {
                   if (a === "#cancel") { again(); }
                   else if (a === "#go") { closeDialog(); go(); }
               });
    }
    // updAct(o, back, u) does the pending action after an update: a restart
    // of the Kindle (after a question) or of the app.
    function updAct(o, back, u) {
        var dev = u && u.pending === "restart-device";
        function again() { if (back) { back(); } else { closeDialog(); } }
        function go() {
            updApi("update-act", o, function (data, code) {
                if (code === 202) {
                    toast(kt(dev ? "updRebooting" : "updAppRestarting"), dev ? "restart" : "retry", 60000);
                    if (dialogOpen()) { closeDialog(); }
                    return;
                }
                dialog('<div class="dtitle">' + esc(kt("updNotNow")) + "</div>" +
                       '<div class="dtext">' + esc(updWhy(data && data.error)) + "</div>" +
                       ibutton("#back", esc(kt("updOk")), "check", "ok", "ak-upd-why-ok"),
                       function (a) { if (a === "#back") { again(); } });
            });
        }
        if (!dev) { go(); return; }
        dialog('<div class="dtitle">' + esc(kt("updRebootTitle")) + "</div>" +
               '<div class="dtext">' + esc(kt("updRebootHint")) + "</div>" +
               buttonPair(ibutton("#cancel", esc(kt("cancel")), "close", "cancel", "ak-upd-r-cancel"),
                          ibutton("#go", esc(kt("updRebootOk")), "restart", "next", "ak-upd-r-ok")),
               function (a) {
                   if (a === "#cancel") { again(); }
                   else if (a === "#go") { go(); }
               });
    }
    function updRow(name, value, options, active) {
        var html = '<div class="updrow' + (active ? "" : " inactive") + '">', i;
        for (i = 0; i < options.length; i++) {
            html += '<button type="button" id="ak-upd-' + name + "-" + options[i][0] + '" data-a="' + name + ":" + options[i][0] +
                '" class="seg' + (i === 0 ? " first" : "") + (i === options.length - 1 ? " last" : "") +
                (options[i][0] === value ? " sel" : "") + (active ? "" : " inactive") + '">' + esc(options[i][1]) + "</button>";
        }
        return html + "</div>";
    }
    // updKnown(u, checking) is what the app knows about updates (kit 3.2),
    // as {line: the bold status line (HTML), hints: smaller lines (text)}:
    // checking (with dots), an offered, running (with dots) or failed
    // update, else what the last check said: it did not work (when, why),
    // the app is up to date, or there was no check yet. "Up to date" only
    // after a check that worked, with its time. Without Wi-Fi (kit 3.3:
    // u.wifi false, so the dialog could not check when it opened) the
    // line says what is true: when the app was up to date ("At the last
    // check on TIME ..."), and a hint says that there is no Wi-Fi.
    function updKnown(u, checking) {
        var failed = !!u.check_error, k = { line: "", hints: [] }, failText = kt("updCheckFailed", updDate(u.check_failed));
        var busy = checking || u.checking, offline = u.wifi === false && !busy, past = false;
        if (busy) { k.line = dotsHtml(kt("updChecking")); }
        else if (u.state === "available") { k.line = esc(kt("updAvailable", u.version)); }
        else if (u.state === "running") { k.line = dotsHtml(kt("updRunning", u.version)); }
        else if (u.state === "failed") { k.line = esc(kt("updFailed", u.version)); }
        else if (failed) { k.line = esc(failText); }
        else if (u.checked && offline) { k.line = esc(kt("updLatestAt", updDate(u.checked))); past = true; }
        else if (u.checked) { k.line = esc(kt("updLatest")); }
        else { k.line = esc(kt("updNotChecked")); }
        if (failed && !busy) {
            if (k.line !== esc(failText)) { k.hints.push(failText); }
            k.hints.push(updWhy(u.check_error));
            k.hints.push(kt("updLastOk", updDate(u.checked)));
        } else if (u.checked && !past) {
            k.hints.push(kt("updLast", updDate(u.checked)));
        }
        // (a check that failed for want of Wi-Fi says so in its reason)
        if (offline && u.check_error !== "wifi") { k.hints.push(kt("updNoWifi")); }
        return k;
    }
    // When App updates opens (kit 3.3) it checks at once if there is
    // Wi-Fi: the line then says what is true now, not what a check hours
    // or days ago said. Not when a check that worked ended less than
    // UPD_FRESH_S seconds ago (the dialog opened again at once: the same
    // answer, for the price of Wi-Fi, a fetch and two e-ink redraws; the
    // line still shows its time), not while an update runs, and never a
    // second check while one runs: the dialog follows it (a check in the
    // background has u.checking; one that this page started, also after
    // the dialog was closed and opened again, is updRun). A check never
    // installs; it is a check like "Check now", without recording a
    // missing Wi-Fi as a failed check.
    var UPD_FRESH_S = 60;
    var updRun = { at: 0, before: null }, updGen = 0;
    function updFresh(u) {
        var age = now() / 1000 - (u.checked || 0);
        return !!u.checked && !u.check_error && age >= 0 && age < UPD_FRESH_S;
    }
    function updRunning() { return updRun.before !== null && now() - updRun.at < 70000; }
    function updWants(u) {
        return u.wifi === true && !u.checking && u.state !== "running" && !updFresh(u);
    }
    function updateDialog(s, o) {
        var u = (s && s.update) || {}, checking = false, tries = 0, before = null, gen = ++updGen;
        o = o || {};
        function draw() {
            var html = '<div class="dtitle">' + esc(kt("updTitle")) + "</div>", k = updKnown(u, checking), i;
            html += '<div class="dline">' + esc(kt("updInstalled", s.package)) + "</div>";
            if (isAction(u.pending)) {
                html += '<div class="dline"><b>' + esc(updPendText(u)) + "</b></div>" +
                    (u.pending_reason ? '<div class="dhint">' + esc(u.pending_reason) + "</div>" : "") +
                    updActButton(u, "ak-upd-d-act");
            }
            html += '<div class="dline" id="ak-upd-status"><b>' + k.line + "</b></div>";
            for (i = 0; i < k.hints.length; i++) { html += '<div class="dhint">' + esc(k.hints[i]) + "</div>"; }
            if (u.custom_url) { html += '<div class="dhint fpath">' + esc(kt("updSource", u.custom_url)) + "</div>"; }
            if (u.state === "available" || u.state === "running") { html += updNotice(u.action, u.reason); }
            if (u.state === "available") {
                html += u.changes ? buttonPair(ibutton("#changes", esc(kt("updChanges")), "notes", "", "ak-upd-d-changes"),
                                               ibutton("#install", esc(kt("updInstall")), "download", "next", "ak-upd-d-install")) :
                    ibutton("#install", esc(kt("updInstall")), "download", "next", "ak-upd-d-install");
            } else if (u.state === "failed") {
                html += ibutton("#install", esc(kt("updRetry")), "retry", "next", "ak-upd-d-retry");
            }
            html += '<div class="dline"><b>' + esc(kt("updAuto")) + "</b></div>" +
                updRow("auto", u.auto, [["off", kt("updAutoOff")], ["check", kt("updAutoCheck")], ["install", kt("updAutoInstall")]], true) +
                '<div class="dhint">' + esc(kt("updAutoHint")) + "</div>";
            html += '<div class="dline"><b>' + esc(kt("updEvery")) + "</b></div>" +
                updRow("interval", u.interval, [["daily", kt("updDaily")], ["weekly", kt("updWeekly")], ["monthly", kt("updMonthly")]],
                       u.auto !== "off" && u.interval !== "off");
            html += buttonPair(ibutton("#close", esc(kt("updClose")), "close", "cancel", "ak-upd-close"),
                               ibutton("#check", esc(kt("updCheckNow")), "search", checking || u.checking ? "inactive" : "", "ak-upd-check"));
            dialog(html, act);
        }
        function took(data) {
            if (data && data.update) { u = data.update; if (data.package) { s.package = data.package; } }
        }
        // mine(): this dialog is the one on the screen (not closed, not
        // another dialog such as What is new over it).
        function mine() { return dialogOpen() && onAction === act; }
        // mark() is what changes when a check ends: the time of the last
        // check that worked or did not work.
        function mark() { return (u.checked || 0) + "/" + (u.check_failed || 0); }
        function done(data) {
            checking = false;
            before = null;
            updRun.before = null;
            if (mine()) { draw(); }
            if (o.done) { o.done(data); }
        }
        function wait() {
            // The check runs in the background; ask until it ended (60 s at
            // most). After "Check now" it has ended when its result is there
            // (a time changed), or after 3 answers without it (a check that
            // did not start, such as one already running elsewhere).
            api("update-status", function (data) {
                if (gen !== updGen) { return; } // a newer App updates follows
                took(data);
                tries++;
                if (tries < 30 && (u.checking || (before !== null && mark() === before && tries < 3))) {
                    schedule("ak-upd", wait, 2000); return;
                }
                done(data);
            });
        }
        // check(open) starts a check: "Check now", or (open) the one when
        // the dialog opens, which the server leaves out without Wi-Fi.
        function check(open) {
            checking = true; tries = 0; before = mark();
            updRun.at = now(); updRun.before = before;
            draw();
            api("update-check" + (open ? "?why=open" : ""), function (data, code) {
                if (gen !== updGen) { return; }
                took(data);
                if (open && code === 200 && !u.checking) { done(data); return; }
                schedule("ak-upd", wait, 2000);
            });
        }
        function act(a, btn) {
            if (btn && hasClass(btn, "inactive")) { return; }
            if (a === "#close") { closeDialog(); return; }
            if (a === "#changes") { updChangesDialog(u, draw); return; }
            if (a === "#install") { updInstall(o, draw, u); return; }
            if (a === "#act") { updAct(o, draw, u); return; }
            if (a === "#check") { check(false); return; }
            if (a && a.indexOf("auto:") === 0) {
                updApi("update-set?k=update_auto&v=" + a.substring(5), o, function (data) { took(data); draw(); });
            } else if (a && a.indexOf("interval:") === 0) {
                updApi("update-set?k=update_check&v=" + a.substring(9), o, function (data) { took(data); draw(); });
            }
        }
        if (updRunning()) {
            // the check that this page started is still running: follow it
            checking = true; tries = 0; before = updRun.before;
            draw();
            schedule("ak-upd", wait, 2000);
        } else if (u.checking) {
            // a check that runs already (in the background): follow it
            draw();
            tries = 0; schedule("ak-upd", wait, 2000);
        } else if (updWants(u)) {
            check(true);
        } else {
            draw();
            // The status of the app may be some seconds old: without Wi-Fi
            // in it, ask once more whether there is Wi-Fi now.
            if (u.wifi === false) {
                api("update-status", function (data) {
                    var was = JSON.stringify(u);
                    if (gen !== updGen || !mine()) { return; }
                    took(data);
                    if (u.checking) { tries = 0; draw(); schedule("ak-upd", wait, 2000); }
                    else if (updWants(u)) { check(true); }
                    else if (JSON.stringify(u) !== was) { draw(); } // (e-ink: no redraw for nothing)
                });
            }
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
    // answering after it had answered. A request that is still waiting for
    // its answer has reached the server (a server that is not there fails
    // at once), so while one waits, the loading screen stays up to
    // LOST_WAIT_PARTS times lostAfter: the app is still connecting.
    var LOAD_STEP_MS = 600;
    var LOST_WAIT_PARTS = 3;
    var link = { state: "none", started: 0, lostAfter: 10000, onLost: null, step: 0, inflight: 0 };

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

    // lostNow() is true when the loading time is over: lostAfter without an
    // answer, longer while a request still waits for its answer.
    function lostNow() {
        var age = now() - link.started;
        if (age < link.lostAfter) { return false; }
        return !(link.inflight > 0 && age < link.lostAfter * LOST_WAIT_PARTS);
    }

    // The class ak-lost on <body> (kit 3.2) marks the page without a server:
    // appkit.css then shows only the elements with the class ak-lost-show
    // (the error card, Reload), so no empty rows and buttons stay that
    // look half broken. online() takes it away again.
    function markLost(on) {
        if (on) { addClass(document.body, "ak-lost"); } else { removeClass(document.body, "ak-lost"); }
    }

    function lostCheck() {
        if (link.state !== "loading" || life.paused) { return; }
        if (!lostNow()) { schedule("ak-lost", lostCheck, 1000); return; }
        link.state = "lost";
        markLost(true);
        loadingEnd();
        if (link.onLost) { link.onLost(); }
    }

    // loading({name, icon, lostAfter, onLost}) shows the loading screen.
    // It is a normal block, and the class ak-busy on <body> hides everything
    // else: WebKit 534 on the Kindle did not paint a fixed overlay shown
    // while the page loads (the page showed through).
    // A page that has the loading screen in its HTML (body class ak-busy,
    // #ak-loading with #ak-dots; see docs/appkit.md) shows it from the
    // first paint, before any script runs. The kit then keeps that block
    // as it is (no second paint) and only sets the name if it differs.
    function loading(o) {
        paint(o);
        link.state = "loading";
        link.started = now();
        link.step = 0;
        if (o.lostAfter) { link.lostAfter = o.lostAfter; }
        link.onLost = o.onLost || null;
        schedule("ak-dots", loadingStep, LOAD_STEP_MS);
        // A request that hangs gives no answer at all: give up after lostAfter.
        schedule("ak-lost", lostCheck, link.lostAfter);
        syncDots();
    }

    // paint(o) shows the loading block (and draws it if the page has none).
    function paint(o) {
        var box = $("ak-loading"), d = "", i, h = Math.max(400, (window.innerHeight || 1200) - 60);
        if (box && $("ak-dots")) {
            if (o.name && $("ak-ltitle")) { setText("ak-ltitle", o.name); }
            $("ak-dots").className = "ldots step0";
        } else {
            if (!box) {
                box = document.createElement("div");
                box.id = "ak-loading";
                box.className = "loading";
                document.body.appendChild(box);
            }
            for (i = 0; i < 3; i++) { d += '<td><span class="ldot ldot' + i + '"></span></td>'; }
            box.innerHTML = '<table class="lbox" style="height:' + h + 'px"><tr><td>' +
                (o.icon ? '<img class="licon" src="' + esc(o.icon) + '" alt="">' : "") +
                '<div id="ak-ltitle" class="ltitle">' + esc(o.name || "") + "</div>" +
                '<table id="ak-dots" class="ldots step0"><tr>' + d + "</tr></table>" +
                "</td></tr></table>";
        }
        show(box, true);
        addClass(document.body, "ak-busy");
    }

    // online() is called by the app for every good answer of the server.
    // While the app is paused, the loading screen stays until it is back.
    function online() {
        if (life.paused) { return; }
        if (link.state === "loading") { loadingEnd(); }
        link.state = "online";
        markLost(false);
        syncDots();
    }

    // offline() is called by the app when a request got no answer. It
    // returns true if the app should show its connection error now: never
    // while the app is paused or the loading screen still waits.
    function offline() {
        if (life.paused) { return false; }
        if (link.state === "loading") {
            if (!lostNow()) { return false; }
            loadingEnd();
        }
        link.state = "lost";
        markLost(true);
        return true;
    }

    // ------------------------------------------------------------ pause and resume
    //
    // A closed app stays paused in the background (appmgrd "pause"), and
    // the next opening brings the same page back ("go"), showing what it
    // showed before: an old status, or "No connection to the app", because
    // the app server stops when the app leaves the screen (app_watch) and
    // the requests of the paused page fail (finger test 2026-12-13). So
    // with a loading screen (init with name or icon, or one in the HTML):
    //   pause (kindle.appmgr.onpause)  the loading screen covers the page
    //       at once, so the page comes back with it; requests wait.
    //   go (kindle.appmgr.ongo)  after a pause, or any go after the first
    //       (mesquite of an older firmware may not call onpause), the
    //       loading screen shows again and waits for the first answer as
    //       at the start (lostAfter); the waiting requests go out.
    var life = { paused: false, goes: 0, held: [], load: null };

    function pause() {
        life.paused = true;
        syncDots();
        if (!life.load) { return; }
        paint(life.load);
        link.state = "loading";
        // No steps and no timeout while nobody sees the page.
        if (timers["ak-dots"]) { clearTimeout(timers["ak-dots"]); timers["ak-dots"] = null; }
        if (timers["ak-lost"]) { clearTimeout(timers["ak-lost"]); timers["ak-lost"] = null; }
        syncDots();
    }

    function resume() {
        var again = life.paused || life.goes > 0, held = life.held, i;
        life.goes++;
        life.paused = false;
        life.held = [];
        if (again && life.load) { loading(life.load); }
        for (i = 0; i < held.length; i++) { send(held[i][0], held[i][1], false); }
        // A page that had no session (session.js was gone when it loaded)
        // and comes back to the front: the app was opened again (the tile,
        // relaunch), so there is a session now: load the page with it.
        if (!session) { readSession(function (fresh) { if (fresh) { reload(true); } }); }
        syncDots();
    }

    function isLoading() { return link.state === "loading"; }

    // Test hook: the session names elements (comma list) that are pressed
    // one after the other, 3 seconds apart, starting 4 seconds after load.
    // "scroll-N" scrolls to N px instead (to see a long page): the open
    // dialog if there is one, else the page. N beyond the end scrolls to
    // the end.
    function autotest() {
        if (!session || !session.autotest) { return; }
        var ids = session.autotest.split(","), i = 0;
        function next() {
            if (i >= ids.length) { return; }
            if (/^scroll-[0-9]+$/.test(ids[i])) {
                if (dialogOpen()) { overlay().scrollTop = parseInt(ids[i].substring(7), 10); }
                else { window.scrollTo(0, parseInt(ids[i].substring(7), 10)); }
            } else { press(ids[i]); }
            i++;
            setTimeout(next, 3000);
        }
        setTimeout(next, 4000);
    }

    // init({appId, prefix, onShow, name, icon, lostAfter, onLost}) sets up
    // the kit. onShow runs when the app comes to the front again. With name
    // or icon, or when the page starts with the loading screen in its HTML
    // (body class ak-busy), the loading screen shows until the app calls
    // online(), and again each time the app comes back from a pause.
    function init(o) {
        cfg.appId = o.appId || "";
        if (o.prefix !== undefined) { cfg.prefix = o.prefix; }
        if (o.name || o.icon || hasClass(document.body, "ak-busy")) { life.load = o; loading(o); }
        try {
            kindle.appmgr.ongo = function () { resume(); if (o.onShow) { o.onShow(); } };
            kindle.appmgr.onpause = function () { pause(); };
        } catch (e) { /* outside the Kindle */ }
        autotest();
    }

    return {
        session: session, init: init, $: $, bindPress: bindPress, setActive: setActive, show: show,
        setText: setText, setHtml: setHtml, esc: esc, fmt: fmt, hasClass: hasClass,
        addClass: addClass, removeClass: removeClass,
        t: t, kt: kt, lang: lang, setLang: setLang, langName: langName, flagImg: flagImg,
        languages: languages, systemLangCode: systemLangCode,
        api: api, reload: userReload, readSession: readSession,
        hex: hex, chrome: chrome, segmented: segmented, iconImg: iconImg, setIcon: setIcon,
        dialog: dialog, closeDialog: closeDialog, dialogOpen: dialogOpen, button: button, ibutton: ibutton,
        toast: toast, toastHide: toastHide,
        buttonPair: buttonPair, langDialog: langDialog, langButton: langButton,
        quickDialog: quickDialog, folderPicker: folderPicker, folderNameError: folderNameError, NAME_MAX: NAME_MAX,
        openUrl: openUrl, linkButtons: linkButtons, linkText: linkText, linkAction: linkAction,
        repoFile: repoFile, repoLinks: repoLinks, updateNote: updateNote, updateDialog: updateDialog,
        schedule: schedule, press: press, dotsHtml: dotsHtml, syncDots: syncDots,
        loading: loading, online: online, offline: offline, isLoading: isLoading,
        TAP_SLOP: TAP_SLOP
    };
}());
