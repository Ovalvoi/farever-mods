package dpsmeter;

/** Pure text formatting for BossHealthLabel (testable without the game). */
class BossHealthFormat {
    static var percentage = ~/^([0-9]+(?:[.,][0-9]+)?\s*%)(.*)$/;

    public static function format(original:String, health:Float):String {
        // Keep native percentages/localization and any shield suffix. A numeric
        // label (e.g. the show-resources option) already exposes HP; leave it.
        if (!Math.isFinite(health) || !percentage.match(original)) return original;
        // Whole HP without overflowing a signed 32-bit Int.
        var hp = Std.string(Math.ffloor(Math.max(0, health)));
        var end = hp.length;
        while (end > 3) {
            end -= 3;
            hp = hp.substr(0, end) + "," + hp.substr(end);
        }
        return hp + " (" + percentage.matched(1) + ")" + percentage.matched(2);
    }

}
