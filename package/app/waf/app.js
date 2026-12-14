/* Kindle Devkit app. ES5 only: the Kindle runs WebKit 534.
 * Built on appkit.js (global AK); texts come from package/i18n (key app.*). */
(function () {
    "use strict";

    var t = AK.t, $ = AK.$, esc = AK.esc;
    var APP_ID = "io.github.rorar.kindledevkit";
    var PRESETS = ["15m", "1h", "4h", "8h", "24h", "inf"];
    var GUARD = ["off", "10", "15", "20", "30"];
    var LIGHT = ["keep", "off", "4", "8", "12"];
    var DIM_AFTER = ["off", "1", "5", "15"];
    var DIM_LEVEL = ["0", "2", "4"];
    var QUICK = ["awake-1h", "awake-4h", "awake-inf", "awake-off", "refresh", "ui-restart"];
    var status = null, lastJson = "", gotAt = 0;
    var note = "", noteUntil = 0;
    var custom = { v: 30, unit: "m" };
    var until = null;

    function nowMs() { return new Date().getTime(); }
    function pad(n) { return (n < 10 ? "0" : "") + n; }

    // ---------------------------------------------------------- texts

    function minutesText(n) { return t("minutes", n); }
    function hoursText(n) { return t("hours", n); }

    function presetLabel(p) { return p === "inf" ? t("infinite") : labelText(p); }

    // labelText("90m") -> "90 min", labelText("2h") -> "2 h"; seconds
    // (from the command line: "90s" or "90") as a duration.
    function labelText(label) {
        var n = parseInt(label, 10), unit = label.charAt(label.length - 1);
        if (isNaN(n)) { return label; }
        if (unit === "h") { return hoursText(n); }
        if (unit === "m") { return minutesText(n); }
        return duration(n);
    }

    // duration(seconds) as "45 min", "3 h" or "3 h 12 min".
    function duration(secs) {
        var m = Math.max(0, Math.ceil(secs / 60)), h = Math.floor(m / 60);
        if (h === 0) { return minutesText(m); }
        if (m % 60 === 0) { return hoursText(h); }
        return t("hoursMinutes", h, m % 60);
    }

    function secondsLeft() {
        if (!status || status.left_s === null) { return 0; }
        return status.left_s - Math.floor((nowMs() - gotAt) / 1000);
    }

    function endedText(why) {
        if (why === "time") { return t("endedTime"); }
        if (why === "battery") { return t("endedBattery"); }
        if (why === "off") { return t("endedOff"); }
        return "";
    }

    function flash(text) {
        note = text;
        noteUntil = nowMs() + 15000;
        render();
        AK.schedule("note", render, 15500);
    }

    // ---------------------------------------------------------- render

    // withValue(list, v) adds v to a list of options if it is not in it
    // (a value set in settings.txt).
    function withValue(list, v) {
        var out = list.slice(0), i;
        for (i = 0; i < list.length; i++) { if (list[i] === v) { return out; } }
        out.push(v);
        return out;
    }

    function lightLine(s) {
        if (s.light === null) { return ""; }
        if (s.light_dimmed) { return t("lightDimmed", s.light); }
        var text = s.light === 0 ? t("lightOff") : t("lightLine", s.light, s.light_max);
        if (s.light_user !== null && s.light_user !== s.light) { text += " · " + t("lightBack", s.light_user); }
        return text;
    }

    function renderLight(s) {
        var i, opts = [], list;
        AK.setText("l-light", t("light"));
        AK.setText("s-light", t("lightSub"));
        list = withValue(LIGHT, s.light_awake);
        for (i = 0; i < list.length; i++) {
            opts.push([list[i], list[i] === "keep" ? t("lightKeep") : (list[i] === "off" ? t("off") : list[i])]);
        }
        AK.segmented("c-light", s.light_awake, opts, function (v) { api("set?k=light_awake&v=" + v); });

        AK.setText("l-dim", t("dim"));
        AK.setText("s-dim", s.touch_detect ? t("dimSub") : t("dimSubTimer"));
        opts = [];
        for (i = 0; i < DIM_AFTER.length; i++) {
            opts.push([DIM_AFTER[i], DIM_AFTER[i] === "off" ? t("off") : minutesText(DIM_AFTER[i])]);
        }
        AK.segmented("c-dim", s.light_dim_after, opts, function (v) { api("set?k=light_dim_after&v=" + v); });

        AK.show("r-diml", s.light_dim_after !== "off");
        AK.setText("l-diml", t("dimLevel"));
        opts = [];
        list = withValue(DIM_LEVEL, s.light_dim);
        for (i = 0; i < list.length; i++) { opts.push([list[i], list[i] === "0" ? t("off") : list[i]]); }
        AK.segmented("c-diml", s.light_dim, opts, function (v) { api("set?k=light_dim&v=" + v); });
    }

    // quickLabels() names the quick actions as in the library.
    function quickLabels() {
        var out = {}, i;
        for (i = 0; i < QUICK.length; i++) { out[QUICK[i]] = t("qa-" + QUICK[i]); }
        return out;
    }

    function quickList(s) { return s.quick_actions ? s.quick_actions.split(",") : []; }

    function renderMore(s) {
        AK.setText("l-remember", t("remember"));
        AK.setText("s-remember", s.no_autostart ? t("rememberKill") : t("rememberSub"));
        AK.segmented("c-remember", s.remember, [["off", t("off")], ["on", t("on")]], function (v) {
            api("set?k=remember&v=" + v);
        });

        AK.setText("l-dialogs", t("dialogs"));
        AK.setText("s-dialogs", s.dialogs_dismissed ? t("dialogsSub") + " " + t("dialogsLast", s.dialogs_dismissed, (s.dialog_last || "").split(" ")[0]) : t("dialogsSub"));
        AK.segmented("c-dialogs", s.auto_dismiss_dialogs, [["off", t("off")], ["on", t("on")]], function (v) {
            api("set?k=auto_dismiss_dialogs&v=" + v);
        });

        AK.setText("l-watchdog", t("watchdog"));
        AK.setText("s-watchdog", t("watchdogSub") + (s.x_restarts ? " " + t("xRestarts", s.x_restarts) : ""));
        AK.segmented("c-watchdog", s.ui_watchdog, [["off", t("off")], ["on", t("on")]], function (v) {
            api("set?k=ui_watchdog&v=" + v);
        });

        AK.setText("l-capture", t("capture"));
        AK.setText("s-capture", t("captureSub"));
        AK.segmented("c-capture", s.crash_capture, [["off", t("off")], ["on", t("on")]], function (v) {
            api("set?k=crash_capture&v=" + v);
        });

        var q = quickList(s), names = [], labels = quickLabels(), i;
        for (i = 0; i < q.length; i++) { names.push(labels[q[i]] || q[i]); }
        AK.setText("l-quick", t("quick"));
        AK.setText("s-quick", q.length ? names.join(" · ") : t("quickNone"));
        AK.setText("b-quick", t("quickChoose"));
    }

    function render() {
        var s = status, i, lines = [];
        AK.chrome(t("title"));
        AK.setText("h-status", t("statusHead"));
        AK.setText("b-info", t("info"));
        if (!s) {
            AK.setText("state-text", t("lost"));
            AK.setIcon("dot", "off");
            AK.setHtml("details", "");
            AK.show("b-off", false);
            AK.setText("b-reload", AK.kt("reload"));
            AK.show("b-reload", true);
            AK.setActive("b-reset", false);
            AK.setActive("b-quick", false);
            AK.setActive("b-updates", false);
            return;
        }
        AK.show("b-reload", false);
        AK.setActive("b-reset", true);
        AK.setActive("b-quick", true);
        AK.setActive("b-updates", true);
        AK.setLang(s.lang);

        if (s.awake) {
            AK.setText("state-text", s.infinite ? t("stateInf") : t("stateOn"));
            AK.setIcon("dot", s.infinite ? "inf" : "ok");
            if (s.infinite) {
                lines.push(s.remember === "on" ? t("infLineRemember") : t("infLine"));
            } else {
                lines.push(s.until_day === "tomorrow" ?
                    t("leftUntilTomorrow", duration(secondsLeft()), s.until_hm) :
                    t("leftUntil", duration(secondsLeft()), s.until_hm));
            }
        } else {
            AK.setText("state-text", t("stateOff"));
            AK.setIcon("dot", "off");
            if (endedText(s.ended)) { lines.push(endedText(s.ended)); }
        }
        if (s.battery === null) { lines.push(t("batteryUnknown")); }
        else { lines.push(s.charging ? t("batteryCharging", s.battery) : t("batteryNotCharging", s.battery)); }
        lines.push(s.battery_min === "off" ? t("guardOffLine") : t("guardLine", s.battery_min));
        lines.push(s.wifi_ip ? t("wifi", s.wifi_ip) : t("wifiNone"));
        lines.push(s.ssh ? t("sshOn", s.ssh_port) : t("sshOff"));
        if (lightLine(s)) { lines.push(lightLine(s)); }
        var html = "";
        for (i = 0; i < lines.length; i++) { html += "<div>" + esc(lines[i]) + "</div>"; }
        AK.setHtml("details", html);

        var noteText = "";
        if (noteUntil > nowMs()) { noteText = note; }
        else if (s.awake && s.infinite && s.battery_min === "off") { noteText = t("infNoGuard"); }
        AK.setText("note", noteText);
        AK.show("note", noteText !== "");

        AK.setText("b-off", t("offButton"));
        AK.show("b-off", s.awake);

        AK.setText("h-awake", t("keepAwake"));
        for (i = 0; i < PRESETS.length; i++) {
            var b = $("p-" + PRESETS[i]);
            AK.setText(b, presetLabel(PRESETS[i]));
            if (s.awake && s.label === PRESETS[i]) { AK.addClass(b, "sel"); } else { AK.removeClass(b, "sel"); }
        }
        var isPreset = false;
        for (i = 0; i < PRESETS.length; i++) { if (s.label === PRESETS[i]) { isPreset = true; } }
        var isUntil = s.awake && s.label.indexOf("until") === 0;
        var isCustom = s.awake && !isPreset && !isUntil;
        AK.setText("b-custom", isCustom ? t("customSet", labelText(s.label)) : t("custom"));
        AK.setText("b-until", isUntil ? t("untilSet", s.label.substring(6)) : t("until"));
        if (isCustom) { AK.addClass($("b-custom"), "sel"); } else { AK.removeClass($("b-custom"), "sel"); }
        if (isUntil) { AK.addClass($("b-until"), "sel"); } else { AK.removeClass($("b-until"), "sel"); }

        AK.setText("l-guard", t("guard"));
        AK.setText("s-guard", t("guardSub"));
        var opts = [];
        for (i = 0; i < GUARD.length; i++) {
            opts.push([GUARD[i], GUARD[i] === "off" ? t("off") : GUARD[i] + " %"]);
        }
        AK.segmented("c-guard", s.battery_min, opts, function (v) {
            api("set?k=battery_min&v=" + v);
        });

        renderLight(s);
        renderMore(s);

        // Updates (app kit 3.1): the banner at the top (offered, running,
        // failed or finished update, an action still to do after an
        // update), and the row that opens the dialog "App updates".
        AK.updateNote("upd", s, { done: updDone });
        AK.setText("l-updates", AK.kt("updTitle"));
        AK.setText("s-updates", updLine(s.update));
        AK.setText("b-updates", t("updatesOpen"));

        AK.setText("l-lang", t("lang"));
        AK.langButton("c-lang", s.lang, s.lang_setting, t("langAuto"), openLang);
        AK.setText("foot", "kindle-devkit " + s.package);
    }

    // ---------------------------------------------------------- server

    function took(data) {
        if (data && data.ok && data.awake !== undefined) {
            AK.online();
            status = data;
            gotAt = nowMs();
            lastJson = JSON.stringify(data);
            render();
        }
        schedule(updating() ? 3000 : status && status.awake ? 15000 : 30000);
    }

    // updating(): an update runs or a check waits for its answer; the page
    // asks more often then.
    function updating() {
        var u = status && status.update;
        return !!(u && (u.state === "running" || u.checking));
    }

    // updLine(u) is the short line of the row "App updates".
    function updLine(u) {
        if (!u || !u.enabled) { return ""; }
        if (u.pending === "restart-device" || u.pending === "restart-app") {
            return AK.kt(u.pending === "restart-device" ? "updPendDevice" : "updPendApp", u.pending_version);
        }
        if (u.state === "available") { return AK.kt("updAvailable", u.version); }
        if (u.state === "running") { return AK.kt("updRunning", u.version); }
        if (u.auto === "off") { return t("updatesOff"); }
        return u.auto === "install" ? t("updatesInstall") : t("updatesCheck");
    }

    // updDone runs after an answer of an update action: ask for the status.
    function updDone() { schedule(300); }

    function openUpdates() {
        if (status) { AK.updateDialog(status, { done: updDone }); }
    }

    // lost() runs when the server did not answer. The kit shows its loading
    // screen for the first seconds; the error shows only after that, or at
    // once if the server had answered before.
    function lost() {
        if (!AK.offline()) { schedule(1000); return; }
        if (lastJson !== "lost") {
            lastJson = "lost";
            status = null;
            render();
        }
        schedule(status && status.awake ? 15000 : 30000);
    }

    // api(path) runs an action and shows its result or error.
    function api(path) {
        AK.api(path, function (data, code) {
            if (data && data.ok) { took(data); return; }
            if (code === 409 && data && data.error === "battery") {
                flash(t("errBattery", status ? status.battery_min : "?"));
            } else if (data && data.error === "autostart") {
                flash(t("errAutostart"));
            } else if (!data) {
                lost();
                return;
            } else {
                flash(t("errFailed"));
            }
            schedule(1000);
        });
    }

    function poll() {
        AK.api("status", function (data) {
            if (data && data.ok) { took(data); } else { lost(); }
        });
    }

    function schedule(ms) { AK.schedule("poll", poll, ms); }

    // ---------------------------------------------------------- dialogs

    function openLang() {
        if (!status) { return; }
        AK.langDialog({
            setting: status.lang_setting, systemLang: status.system_lang, title: t("langTitle"),
            autoLabel: t("langAutoLong"), cancel: t("cancel"),
            onPick: function (code) { api("set?k=lang&v=" + code); }
        });
    }

    function stepper(minus, value, plus) {
        return '<table class="stepper"><tr>' +
            '<td><button type="button" class="step" data-a="' + minus + '" id="d-' + minus + '">-</button></td>' +
            "<td>" + value + "</td>" +
            '<td><button type="button" class="step" data-a="' + plus + '" id="d-' + plus + '">+</button></td>' +
            "</tr></table>";
    }

    function okCancel(okLabel) {
        return AK.buttonPair(AK.button("cancel", esc(t("cancel")), "cancel", "d-cancel"),
                             AK.button("ok", esc(okLabel), "ok", "d-ok"));
    }

    // Custom duration: a number with - and + and the unit minutes or hours.
    function openCustom() {
        var err = "";
        function max() { return custom.unit === "m" ? 1440 : 24; }
        function draw() {
            var html = '<div class="dtitle">' + esc(t("customTitle")) + "</div>" +
                '<div class="dhint">' + esc(t("customHint")) + "</div>" +
                stepper("minus", '<input type="text" id="d-value" class="numin" maxlength="4" value="' + custom.v + '">', "plus") +
                '<div class="dseg">' +
                '<button type="button" class="seg first' + (custom.unit === "m" ? " sel" : "") + '" data-a="unit-m" id="d-unit-m">' + esc(t("unitMinutes")) + "</button>" +
                '<button type="button" class="seg last' + (custom.unit === "h" ? " sel" : "") + '" data-a="unit-h" id="d-unit-h">' + esc(t("unitHours")) + "</button>" +
                "</div>" +
                '<div class="dline">' + esc(err) + "</div>" +
                okCancel(t("keepAwakeButton"));
            AK.dialog(html, act);
        }
        function readValue() {
            var v = parseInt($("d-value").value, 10);
            return isNaN(v) ? -1 : v;
        }
        function act(a) {
            var v = readValue(), step = custom.unit === "m" ? 5 : 1;
            if (a === "cancel") { AK.closeDialog(); return; }
            if (a === "minus" || a === "plus") {
                if (v < 1) { v = custom.v; }
                if (a === "plus") { v = v - (v % step) + step; } else { v = v % step ? v - (v % step) : v - step; }
                custom.v = Math.min(max(), Math.max(1, v));
                $("d-value").value = String(custom.v);
                return;
            }
            if (a === "unit-m" || a === "unit-h") {
                if (v >= 1) { custom.v = v; }
                custom.unit = a === "unit-m" ? "m" : "h";
                custom.v = Math.min(max(), custom.v);
                err = "";
                draw();
                return;
            }
            if (a === "ok") {
                if (v < 1 || v > max()) {
                    if (v >= 1) { custom.v = v; }
                    err = t("customBad");
                    draw();
                    return;
                }
                custom.v = v;
                AK.closeDialog();
                api("awake?d=" + v + custom.unit);
            }
        }
        draw();
    }

    // Until a time of day: hour and minute with - and +. The time is the
    // Kindle's time, the same as in its title bar.
    function openUntil() {
        if (!status) { return; }
        var nowParts = (status.now_hm || "00:00").split(":");
        var nowMin = parseInt(nowParts[0], 10) * 60 + parseInt(nowParts[1], 10);
        if (!until) {
            if (status.awake && status.label.indexOf("until ") === 0) {
                var p = status.label.substring(6).split(":");
                until = { h: parseInt(p[0], 10), m: parseInt(p[1], 10) };
            } else {
                until = { h: (Math.floor(nowMin / 60) + 1) % 24, m: 0 };
            }
        }
        function draw() {
            var tomorrow = until.h * 60 + until.m <= nowMin;
            var html = '<div class="dtitle">' + esc(t("untilTitle")) + "</div>" +
                '<div class="dhint">' + esc(t("untilHint", status.now_hm)) + "</div>" +
                '<div class="bigtime" id="d-time">' + pad(until.h) + ":" + pad(until.m) + "</div>" +
                '<div class="dline" style="text-align:center">' + esc(tomorrow ? t("tomorrow") : t("today")) + "</div>" +
                '<table class="stepper"><tr><td class="steplabel">' + esc(t("hour")) + '</td><td class="steplabel">' + esc(t("minute")) + "</td></tr><tr><td>" +
                stepper("h-minus", '<span class="stepval">' + pad(until.h) + "</span>", "h-plus") + "</td><td>" +
                stepper("m-minus", '<span class="stepval">' + pad(until.m) + "</span>", "m-plus") + "</td></tr></table>" +
                okCancel(t("keepAwakeButton"));
            AK.dialog(html, act);
        }
        function act(a) {
            if (a === "cancel") { AK.closeDialog(); return; }
            if (a === "h-plus") { until.h = (until.h + 1) % 24; }
            if (a === "h-minus") { until.h = (until.h + 23) % 24; }
            if (a === "m-plus") { until.m = (until.m - until.m % 5 + 5) % 60; }
            if (a === "m-minus") { until.m = until.m % 5 ? until.m - until.m % 5 : (until.m + 55) % 60; }
            if (a === "ok") {
                AK.closeDialog();
                api("awake-until?at=" + pad(until.h) + pad(until.m));
                return;
            }
            draw();
        }
        draw();
    }

    // links() for the info dialog: the repository and the guide in the
    // language in use, on GitHub (opened in the Kindle's browser; no copy
    // of the documents in the package). FILES: the license, the notices,
    // the third-party list and the changes, linked in the words of the
    // texts infoLicense and infoThirdParty (AK.linkText).
    var REPO = "https://github.com/rorar/kindle-devkit", FILES = AK.repoLinks(REPO);
    function links() {
        return [{ label: t("linkRepo"), url: REPO },
                { label: t("linkReadme"), url: AK.repoFile(REPO, AK.lang() === "de" ? "README.de.md" : "README.md") }];
    }

    // About: unofficial tool, trademarks, license, version; Reload; links.
    function openInfo() {
        var html = '<div class="dtitle">' + esc(t("infoTitle")) + "</div>" +
            '<div class="dtext">' + esc(t("infoUnofficial")) + "</div>" +
            '<div class="dtext">' + esc(t("infoTrademarks")) + "</div>" +
            '<div class="dtext">' + AK.linkText(t("infoLicense", status ? status.package : ""), FILES) + "</div>" +
            '<div class="dtext">' + AK.linkText(t("infoThirdParty"), FILES) + "</div>" +
            '<div class="dtext">' + esc(t("reloadHelp")) + "</div>" +
            AK.button("reload", esc(AK.kt("reload")), "next", "d-reload") +
            '<div class="dtext">' + esc(t("linksHint")) + "</div>" +
            AK.linkButtons(links()) +
            AK.button("close", esc(t("close")), "cancel", "d-close");
        // Reload loads the page again without closing the app (app kit 2.1).
        AK.dialog(html, function (a) {
            if (a === "reload") { AK.reload(); return; }
            if (AK.linkAction(a, links(), openInfo) || AK.linkAction(a, FILES, openInfo)) { return; }
            AK.closeDialog();
        });
    }

    // ---------------------------------------------------------- power

    // Power menu (button top right): reload this page (first: people look
    // for it here, finger test 2026-12-13), restart the user interface, refresh
    // the screen, restart or shut down the Kindle. Element ids d-pw-* are
    // for AK_AUTOTEST.
    function powerRow(a, label, sub) {
        return AK.button(a, esc(label) + '<span class="psub">' + esc(sub) + "</span>", "prow", "d-pw-" + a);
    }

    function openPower() {
        var html = '<div class="dtitle">' + esc(t("powerTitle")) + "</div>" +
            powerRow("reload", AK.kt("reload"), t("reloadHelp")) +
            powerRow("ui", t("powerUi"), t("powerUiSub")) +
            powerRow("refresh", t("powerRefresh"), t("powerRefreshSub")) +
            powerRow("reboot", t("powerReboot"), t("powerRebootSub")) +
            powerRow("poweroff", t("powerOff"), t("powerOffSub")) +
            AK.button("cancel", esc(t("cancel")), "cancel", "d-pw-cancel");
        AK.dialog(html, function (a) {
            if (a === "cancel") { AK.closeDialog(); return; }
            // Reload only loads this page again: no question, the UI stays.
            if (a === "reload") { AK.reload(); return; }
            if (a === "refresh") {
                // The server waits a second, so the screen shows the page
                // again (without the menu) when it flashes.
                AK.closeDialog();
                power("refresh");
                return;
            }
            confirmPower(a);
        });
    }

    // confirmPower(a) names what happens and asks once more. The text block
    // has a fixed least height: the buttons sit below all rows of the menu,
    // never where the finger tapped a moment ago.
    function confirmPower(a) {
        var lines, title, ok, html, i;
        if (a === "ui") {
            title = t("uiTitle");
            ok = t("uiButton");
            lines = [t("uiText"), t("uiKeeps")];
        } else {
            title = a === "reboot" ? t("rebootTitle") : t("offTitle");
            ok = a === "reboot" ? t("rebootButton") : t("offConfirm");
            lines = [t("pwNet"), t("pwAwake"), t("pwJobman")];
            if (status && status.remember === "on") { lines.push(t("pwRemember")); }
            if (a === "poweroff") { lines.push(t("pwPowerButton")); }
        }
        html = '<div class="dtitle">' + esc(title) + '</div><div class="ptext">';
        for (i = 0; i < lines.length; i++) { html += '<div class="dtext">' + esc(lines[i]) + "</div>"; }
        html += "</div>" + AK.buttonPair(AK.button("no", esc(t("cancel")), "cancel", "d-pw-no"),
                                         AK.button("yes", esc(ok), "danger", "d-pw-yes"));
        AK.dialog(html, function (b) {
            if (b === "yes") { power(a); } else { AK.closeDialog(); }
        });
    }

    function doingText(a) {
        if (a === "ui") { return t("doingUi"); }
        if (a === "reboot") { return t("doingReboot"); }
        return t("doingOff");
    }

    // power(a) asks the server for the action. It answers at once and runs
    // the action a few seconds later.
    function power(a) {
        AK.api("power?v=" + a, function (data, code) {
            if (data && data.ok) {
                if (a === "refresh") { return; }
                AK.dialog('<div class="dtitle">' + esc(doingText(a)) + "</div>" +
                          '<div class="dtext">' + esc(a === "ui" ? t("doingUiHint") : t("doingHint")) + "</div>" +
                          AK.button("close", esc(t("close")), "cancel", "d-pw-close"),
                          function () { AK.closeDialog(); });
                return;
            }
            AK.closeDialog();
            flash(code === 409 ? t("errBusy") : t("errFailed"));
        });
    }

    // ---------------------------------------------------------- reset and quick actions

    // Reset (button top left of the power button) names what goes back and
    // asks once. Like the power menu, the buttons sit low on the screen,
    // far from the place of the reset button. Ids d-rs-* are for AK_AUTOTEST.
    function openReset() {
        if (!status) { return; }
        var lines = [t("resetAwake"), t("resetSettings"), t("resetRemember"), t("resetQuick")], i;
        var html = '<div class="dtitle">' + esc(t("resetTitle")) + '</div><div class="ptext">';
        for (i = 0; i < lines.length; i++) { html += '<div class="dtext">' + esc(lines[i]) + "</div>"; }
        html += "</div>" + AK.buttonPair(AK.button("no", esc(t("cancel")), "cancel", "d-rs-no"),
                                         AK.button("yes", esc(t("resetButton")), "danger", "d-rs-yes"));
        AK.dialog(html, function (b) {
            AK.closeDialog();
            if (b !== "yes") { return; }
            AK.api("reset", function (data) {
                if (data && data.ok) { took(data); flash(t("resetDone")); } else { flash(t("errFailed")); schedule(1000); }
            });
        });
    }

    function openQuick() {
        if (!status) { return; }
        AK.quickDialog(QUICK, quickLabels(), quickList(status), function (list) {
            api("quick?v=" + (list.length ? list.join(",") : "off"));
        }, { title: t("quickTitle"), hint: t("quickHint") });
    }

    // ---------------------------------------------------------- controls

    function bindPreset(p) {
        AK.bindPress("p-" + p, function () { api("awake?d=" + p); });
    }
    for (var i = 0; i < PRESETS.length; i++) { bindPreset(PRESETS[i]); }
    AK.bindPress("b-off", function () { api("awake-off"); });
    AK.bindPress("b-custom", openCustom);
    AK.bindPress("b-until", openUntil);
    AK.bindPress("b-info", openInfo);
    AK.bindPress("b-reload", function () { AK.reload(); });
    AK.bindPress("b-power", openPower);
    AK.bindPress("b-reset", openReset);
    AK.bindPress("b-quick", openQuick);
    AK.bindPress("b-updates", openUpdates);

    AK.init({ appId: APP_ID, name: t("title"), icon: "icons/app.png", lostAfter: 10000,
              onShow: function () { render(); schedule(0); },
              onLost: function () { lastJson = "lost"; status = null; render(); } });
    render();
    poll();
}());
