package dpsmeter;

import modinput.Hotkey;

import sys.FileSystem;
import sys.io.File;

typedef MeterSettings = {
    var enabled:Bool;
    var visible:Bool;
    var transparency:Int;
    var meterScale:Int;
    var autoDeleteLogs:Bool;
    var logRetentionMonths:Int;
    var hideOutOfCombat:Bool;
    var hideDelay:Int;
    var showRiftRecaps:Bool;
    var showBossHealth:Bool;
    var detailedCombatLogs:Bool;
    var readyCheckEnabled:Bool;
    // Retain the persisted key for the two existing sound effects.
    var disableCountdownAudio:Bool;
    var disableCountdownVoiceover:Bool;
    var readyCheckX:Null<Float>;
    var readyCheckY:Null<Float>;
    var showBossKills:Bool;
    // Keep persisted keys so existing choices carry over to the mastery filters.
    var showIncompleteCodexKills:Bool;
    var showCompletedCodexKills:Bool;
    var unlocked:Bool;
    var sendLogs:Bool;
    var debug:Bool;
    var me:String;
    var group:String;
    var x:Float;
    var y:Float;
    var historyX:Null<Float>;
    var historyY:Null<Float>;
    var width:Int;
    var height:Int;
    var toggleHotkey:Dynamic;
    var unlockHotkey:Dynamic;
    var historyHotkey:Dynamic;
    var modeHotkey:Dynamic;
}

/** Meter-specific defaults, size limits and original DLL configuration import. */
class MeterConfig {
    public static inline var MIN_HEIGHT:Int = 110;

    public static function defaults():MeterSettings return {
        enabled: true,
        visible: true,
        transparency: 0,
        meterScale: 100,
        autoDeleteLogs: true,
        logRetentionMonths: 12,
        hideOutOfCombat: false,
        hideDelay: 3,
        showRiftRecaps: true,
        showBossHealth: true,
        detailedCombatLogs: true,
        readyCheckEnabled: true,
        disableCountdownAudio: false,
        disableCountdownVoiceover: false,
        readyCheckX: null,
        readyCheckY: null,
        showBossKills: true,
        showIncompleteCodexKills: true,
        showCompletedCodexKills: false,
        unlocked: true,
        sendLogs: true,
        debug: false,
        me: "",
        group: "",
        x: 60,
        y: 220,
        historyX: null,
        historyY: null,
        width: 440,
        height: 340,
        toggleHotkey: 121,
        unlockHotkey: 122,
        historyHotkey: 0,
        modeHotkey: 119
    };

    public static function normalize(config:MeterSettings):Void {
        config.toggleHotkey = Hotkey.normalize(config.toggleHotkey, 121);
        config.unlockHotkey = Hotkey.normalize(config.unlockHotkey, 122);
        config.historyHotkey = Hotkey.normalize(config.historyHotkey);
        config.modeHotkey = Hotkey.normalize(config.modeHotkey, 119);
        if (config.historyX != null && !Math.isFinite(config.historyX)) config.historyX = null;
        if (config.historyY != null && !Math.isFinite(config.historyY)) config.historyY = null;
        if (config.readyCheckX != null && !Math.isFinite(config.readyCheckX)) config.readyCheckX = null;
        if (config.readyCheckY != null && !Math.isFinite(config.readyCheckY)) config.readyCheckY = null;
        config.meterScale = Std.int(Math.max(50, Math.min(150, config.meterScale)));
        config.logRetentionMonths = LogRetention.months(config.logRetentionMonths);
        config.transparency = Std.int(Math.max(0, Math.min(100, config.transparency)));
        config.width = Std.int(Math.max(360, Math.min(1200, config.width)));
        config.height = Std.int(Math.max(MIN_HEIGHT, Math.min(1000, config.height)));
        config.hideDelay = Std.int(Math.max(0, Math.min(10, config.hideDelay)));
    }

    public static function importLegacy(config:MeterSettings):Void {
        if (!FileSystem.exists("group-dps.ini")) return;
        for (line in File.getContent("group-dps.ini").split("\n")) {
            var p = line.indexOf("=");
            if (p < 0) continue;
            var key = StringTools.trim(line.substr(0, p));
            var value = StringTools.trim(line.substr(p + 1));
            var n = Std.parseInt(value);
            switch (key) {
                case "me": config.me = value;
                case "group": config.group = value;
                case "send_logs": config.sendLogs = n != 0;
                case "debug": config.debug = n == 1;
                case "overlay_x": if (n != null) config.x = n;
                case "overlay_y": if (n != null) config.y = n;
                case "overlay_w": if (n != null) config.width = Std.int(Math.max(360, n));
                case "overlay_h": if (n != null && n > 0) config.height = Std.int(Math.max(MIN_HEIGHT, n));
                default:
            }
        }
    }
}
