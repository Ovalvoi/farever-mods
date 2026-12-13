import dpsmeter.AllyDamage;
import dpsmeter.CombatModel;
import dpsmeter.FareverlyContract;

class AllyDamageTest {
    static var checks = 0;
    static function check(ok:Bool, text:String):Void { checks++; if (!ok) throw text; }
    static function near(a:Float, b:Float):Bool return Math.abs(a - b) < 1e-6;
    static function sum(results:Array<AllyDamageResult>, source:String):Float {
        var total = 0.0;
        for (r in results) if (r.source == source) total += r.amount;
        return total;
    }

    static function model():CombatModel {
        var m = new CombatModel(0, "test"); m.me = "me";
        for (id in ["me", "ally"]) {
            m.party[id] = true;
            m.profiles[id] = {uid: id, name: id, isMe: id == "me", className: "cleric", weapon: null, classSkills: [], weaponSkills: []};
        }
        return m;
    }
    static function hit(source:String, time:Float, amount:Float, skill:String = "Attack"):DamageEvent
        return {time: time, source: source, target: "boss", skill: skill, amount: amount,
            critical: false, kill: false, effect: 0, bossKind: "Boss", bossFlags: 16, bossLevel: 30, bossFoeId: 1};
    static function estimate(source:String, time:Float, amount:Float):DamageEvent
        return hit(source, time, amount, AllyDamage.SKILL);

    static function main():Void {
        {
            // Duo: HP lost minus own exact damage is the ally's damage.
            var a = new AllyDamage();
            a.ownHit("boss", 300, 10.00);
            a.allyHit("boss", "ally", 10.02);
            a.hpLoss("boss", 1000, 10.05, null);
            check(a.flush(10.1).length == 0, "Losses wait for the settle window before attribution");
            var r = a.flush(10.5);
            check(r.length == 1 && r[0].source == "ally" && near(r[0].amount, 700), "Duo residual is credited to the ally");
            check(near(a.hpLost, 1000) && near(a.ownExplained, 300) && near(a.allyAttributed, 700), "Stats track the split");
        }
        {
            // Own packet can arrive after the replicated HP update.
            var a = new AllyDamage();
            a.hpLoss("boss", 500, 20.00, null);
            a.ownHit("boss", 500, 20.10);
            a.allyHit("boss", "ally", 19.9);
            var r = a.flush(21);
            check(r.length == 0 && near(a.ownExplained, 500), "A late own packet still explains the loss");
        }
        {
            // Solo: unexplained HP loss is not invented as ally damage.
            var a = new AllyDamage();
            a.ownHit("boss", 400, 30);
            a.hpLoss("boss", 450, 30.01, null);
            var r = a.flush(31);
            check(r.length == 0 && near(a.unattributed, 50), "Residual without any ally evidence stays unattributed");
        }
        {
            // Two allies: split by hit-effect count on that target.
            var a = new AllyDamage();
            a.allyHit("boss", "a", 40.0); a.allyHit("boss", "a", 40.1); a.allyHit("boss", "a", 40.2);
            a.allyHit("boss", "b", 40.15);
            a.hpLoss("boss", 800, 40.3, null);
            var r = a.flush(41);
            check(near(sum(r, "a"), 600) && near(sum(r, "b"), 200), "Party residual is split by effect count");
        }
        {
            // Effects on other targets do not attract damage.
            var a = new AllyDamage();
            a.allyHit("add", "b", 50.0);
            a.allyHit("boss", "a", 50.0);
            a.hpLoss("boss", 100, 50.1, null);
            var r = a.flush(51);
            check(near(sum(r, "a"), 100) && sum(r, "b") == 0, "Attribution is per target");
        }
        {
            // DoT ticks without a fresh effect go to the last ally seen on the target.
            var a = new AllyDamage();
            a.allyHit("boss", "a", 60.0);
            a.hpLoss("boss", 50, 62.0, null);
            var r = a.flush(63);
            check(near(sum(r, "a"), 50), "Sticky fallback credits the recent attacker");
            a.hpLoss("boss", 50, 70.0, null);
            r = a.flush(71);
            check(r.length == 0, "Sticky fallback expires");
        }
        {
            // Own credit is consumed once and not reused for later losses.
            var a = new AllyDamage();
            a.ownHit("boss", 100, 80);
            a.allyHit("boss", "a", 80);
            a.hpLoss("boss", 100, 80.01, null);
            a.hpLoss("boss", 100, 80.02, null);
            var r = a.flush(81);
            check(near(sum(r, "a"), 100), "One own packet explains only one loss");
        }
        {
            // Forced flush settles immediately (combat exit).
            var a = new AllyDamage();
            a.allyHit("boss", "a", 90);
            a.hpLoss("boss", 10, 90, null);
            check(a.flush(90, true).length == 1 && a.pending() == 0, "Force flush settles everything");
        }
        {
            // Strangers' hits take their share instead of inflating a party member.
            var a = new AllyDamage();
            a.allyHit("boss", "a", 100.0);
            a.allyHit("boss", AllyDamage.OUTSIDER, 100.1);
            a.allyHit("boss", AllyDamage.OUTSIDER, 100.2);
            a.allyHit("boss", AllyDamage.OUTSIDER, 100.25);
            a.hpLoss("boss", 400, 100.3, null);
            var r = a.flush(101);
            check(near(sum(r, "a"), 100) && sum(r, AllyDamage.OUTSIDER) == 0 && near(a.unattributed, 300),
                "Outsider share is dropped, not credited");
        }
        {
            // A target's death settles only that target's losses.
            var a = new AllyDamage();
            a.allyHit("boss", "a", 110); a.allyHit("add", "a", 110);
            a.hpLoss("boss", 10, 110, null); a.hpLoss("add", 20, 110, null);
            var r = a.flush(110, true, "add");
            check(r.length == 1 && r[0].target == "add" && a.pending() == 1, "Per-target forced flush");
        }
        {
            // Learned split: equal DPS from a fast and a slow hitter stays equal.
            var a = new AllyDamage();
            var results:Array<AllyDamageResult> = [];
            function simulate(from:Float, to:Float, fast:Bool, slow:Bool, record:Bool):Void {
                var steps = Math.round((to - from) / 0.05);
                for (i in 0...steps) {
                    var t = from + i * 0.05;
                    var tick = Math.round(t / 0.05);
                    if (fast && tick % 2 == 0) { a.allyHit("boss", "fast", t, "Dagger"); a.hpLoss("boss", 50, t + 0.03, null, record); }
                    if (slow && tick % 20 == 1) { a.allyHit("boss", "slow", t, "Smash"); a.hpLoss("boss", 500, t + 0.03, null, record); }
                    for (r in a.flush(t)) results.push(r);
                }
            }
            simulate(0, 10, true, false, false);   // fast ally alone on trash: learn only
            simulate(12, 22, false, true, false);  // slow ally alone on trash: learn only
            check(results.length == 0, "Learning-only losses are not recorded");
            var learned = a.learnedAverages();
            check(learned.exists("fast") && Math.abs(learned["fast"].average - 50) < 5, "Fast ally learned ~50/hit");
            check(learned.exists("slow") && Math.abs(learned["slow"].average - 500) < 50, "Slow ally learned ~500/hit");
            simulate(30, 50, true, true, true);    // boss: both together
            for (r in a.flush(60, true)) results.push(r);
            var fast = sum(results, "fast"), slow = sum(results, "slow");
            var share = fast / (fast + slow);
            check(Math.abs(share - 0.5) < 0.08, "Equal-DPS allies split ~50/50 (fast share " + Math.round(share * 100) + "%)");
            check(Math.abs(fast + slow - 20000) < 600, "The whole party residual is credited (" + Math.round(fast + slow) + ")");
        }
        {
            // Estimated fights must never be ranked uploads.
            var record:Dynamic = {recordingComplete: true, gameVersion: "9.9.9", gameBranch: "MAIN", dpsMeterVersion: "1.12.4",
                outcome: "Victory", targetDummy: false, kind: "", id: "x", bossKind: "Boss", category: "Boss Dungeons",
                players: [{uid: "a", skills: [{id: AllyDamage.SKILL, damage: 5}]}]};
            check(FareverlyContract.estimated(record), "Records containing estimated ally damage are detected");
            check(!FareverlyContract.candidate(record), "Records with estimated ally damage are not upload candidates");
            record.players = [{uid: "a", skills: [{id: "Attack", damage: 5}]}];
            check(!FareverlyContract.estimated(record), "Exact-only records are not flagged");
        }
        {
            // Estimated ally events join the boss fight and its saved report.
            var m = model();
            m.onCombatEnter("me", 10);
            m.record(hit("me", 10, 100));
            m.record(estimate("ally", 10.2, 300));
            m.record(hit("me", 12, 100));
            m.onTargetDeath("boss", 12);
            m.onCombatExit("me", 12.1);
            m.update(12.2, false);
            // A straggling estimate right after the fight must not reopen or duplicate it.
            m.record(estimate("ally", 11.9, 50));
            for (t in [13.0, 20.0, 40.0]) m.update(t, false);
            check(m.current == null, "A late estimate does not reopen the encounter");
            check(m.history.length == 1, "Exactly one report is saved (got " + m.history.length + ")");
            check(m.boss == null, "The legacy boss report is not left open");
            var saved = m.history[0];
            check(saved.players.exists("ally") && saved.players["ally"].damage >= 300,
                "The ally's estimated damage is in the saved report");
            check(saved.players["ally"].skills.exists(AllyDamage.SKILL), "Estimated damage keeps its own skill row");
        }
        trace('AllyDamage checks passed ($checks checks)');
    }
}
