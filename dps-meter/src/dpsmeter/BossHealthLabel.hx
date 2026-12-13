package dpsmeter;

import dpsmeter.GameAccess as G;
import dpsmeter.MeterConfig.MeterSettings;

/**
    Adds the boss's current HP to the boss HUD's native percentage label:
    "62%" becomes "1,234,567 (62%)".

    Ported from More Settings' BossHealth (xWink/farever-mods). The gauge value
    is the replicated Health attribute, not HP inferred from a rounded
    percentage. If More Settings decorates the label too, its pattern no longer
    matches the decorated text, so the number is never added twice.
**/
class BossHealthLabel {
    public static var config:Null<MeterSettings>;
    static var reportedError:Bool = false;
    static var types:Map<String, Bool> = [];

    public static function attach(bar:Dynamic):Void {
        var parent = G.field(bar, "parent");
        while (parent != null && !isA(parent, "ui.hud.BossInfo")) parent = G.field(parent, "parent");
        if (parent == null) return;
        // HealthBar.init already bound its native label callback; ours runs after
        // it and decorates the freshly written text. Bind even while disabled so
        // toggling the setting needs no UI rebuild.
        var refresh = (_:Float) -> {
            try update(bar) catch (e:Dynamic) report(e);
        };
        G.call("ui.UIElement", "bindUpdate", bar, [refresh]);
    }

    static function update(bar:Dynamic):Void {
        if (config == null || !config.enabled || config.showBossHealth != true) return;
        var label = G.field(bar, "txt");
        var gauge = G.field(bar, "healthGauge");
        if (label == null || G.field(label, "visible") != true || G.field(gauge, "usePercents") != true) return;
        var original = G.text(G.field(label, "text"));
        var text = BossHealthFormat.format(original, G.number(G.field(gauge, "value"), Math.NaN));
        if (text != original) G.call("ui.comp.FmtText", "set_text", label, [text]);
    }

    static function isA(object:Dynamic, base:String):Bool {
        if (object == null) return false;
        var type = hl.Type.getDynamic(object);
        var key = type.getTypeName() + ":" + base;
        if (types.exists(key)) return types[key];
        var found = false;
        while (type != null && type.kind == HObj) {
            if (type.getTypeName() == base) { found = true; break; }
            type = type.getSuper();
        }
        types[key] = found;
        return found;
    }

    public static function report(error:Dynamic):Void {
        if (reportedError) return;
        reportedError = true;
        trace("[DPS Meter] Boss health label: " + Std.string(error));
    }
}
