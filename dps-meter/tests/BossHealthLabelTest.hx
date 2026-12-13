import dpsmeter.BossHealthFormat;

class BossHealthLabelTest {
    static var checks = 0;
    static function check(ok:Bool, text:String):Void { checks++; if (!ok) throw text; }
    static function main():Void {
        check(BossHealthFormat.format("62%", 1234567.8) == "1,234,567 (62%)", "Adds grouped HP before the percentage");
        check(BossHealthFormat.format("100%", 150000) == "150,000 (100%)", "Six-digit HP");
        check(BossHealthFormat.format("7.5 % +shield", 999) == "999 (7.5 %) +shield", "Keeps decimals and suffixes");
        check(BossHealthFormat.format("0%", -3) == "0 (0%)", "Never shows negative HP");
        check(BossHealthFormat.format("3000000000%", 3000000000) == "3,000,000,000 (3000000000%)", "No 32-bit overflow");
        check(BossHealthFormat.format("1,234 (62%)", 1234) == "1,234 (62%)", "Never decorates twice (More Settings coexistence)");
        check(BossHealthFormat.format("62%", Math.NaN) == "62%", "Unknown HP leaves the native label");
        check(BossHealthFormat.format("1234 / 2000", 1234) == "1234 / 2000", "Numeric labels are left alone");
        trace('Boss health label: $checks checks passed');
    }
}
