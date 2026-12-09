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

    // Kindle WebKit 534 crashes (SIGSEGV) when a tapped <button> gets focus
    // and the page then changes or disables it. So buttons react on
    // mousedown, prevent the default action (no focus, no click) and run
    // the action a moment later, after the event has ended. A button is
    // never "disabled"; the class "inactive" makes it ignore taps.
    function bindPress(el, fn) {
        el = $(el);
        el.addEventListener("mousedown", function (ev) {
            if (ev.preventDefault) { ev.preventDefault(); }
            if (hasClass(el, "inactive")) { return; }
            addClass(el, "pressed");
            setTimeout(function () {
                removeClass(el, "pressed");
                fn(el);
            }, 120);
        }, false);
    }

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

    // press(id) sends a mousedown to an element, like a finger.
    function press(id) {
        var target = $(id);
        if (!target) { return false; }
        var ev = document.createEvent("MouseEvents");
        ev.initMouseEvent("mousedown", true, true, window, 1, 0, 0, 0, 0, false, false, false, false, 0, null);
        target.dispatchEvent(ev);
        return true;
    }

    // Test hook: the session names elements (comma list) that are pressed
    // one after the other, 3 seconds apart, starting 4 seconds after load.
    function autotest() {
        if (!session || !session.autotest) { return; }
        var ids = session.autotest.split(","), i = 0;
        function next() {
            if (i >= ids.length) { return; }
            press(ids[i]);
            i++;
            setTimeout(next, 3000);
        }
        setTimeout(next, 4000);
    }

    // init({appId, prefix, onShow}) sets up the kit. onShow runs when the
    // app comes to the front again.
    function init(o) {
        cfg.appId = o.appId || "";
        if (o.prefix !== undefined) { cfg.prefix = o.prefix; }
        try {
            kindle.appmgr.ongo = function () { if (o.onShow) { o.onShow(); } };
        } catch (e) { /* outside the Kindle */ }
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
        schedule: schedule, press: press
    };
}());
