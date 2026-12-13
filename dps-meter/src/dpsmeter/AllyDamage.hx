package dpsmeter;

typedef AllyDamageResult = {source:String, target:String, amount:Float, time:Float, meta:Dynamic};
typedef LearnedAverage = {hits:Int, average:Float};

private typedef TimedAmount = {time:Float, amount:Float};
private typedef AllyVisual = {time:Float, source:String, skill:String, learned:Bool};
private typedef PendingLoss = {time:Float, target:String, amount:Float, meta:Dynamic, record:Bool};

/**
    Estimates party members' damage during boss encounters.

    Since the December client, exact damage results reach the client only for
    the local hero. Two authoritative signals still exist for everyone:
    replicated enemy HP (`UnitAttributes.set_health`) and per-attacker hit
    effects (`Unit.playHitDamage`). For each enemy HP loss:

      residual = HP lost - local exact damage on that target nearby in time

    The residual belongs to other attackers.

    Learning: whenever only one ally has hit effects on a target around a
    loss, the residual is that ally's damage. Over those moments the meter
    accumulates damage per ally and per ally skill, and counts each hit effect
    once, giving an unbiased average damage per hit effect.

    Splitting: when several allies hit together, the residual is divided in
    proportion to the sum of their hit effects' learned averages (falling back
    to the ally's average, then the party average, then an equal weight per
    hit). This tracks damage per second instead of hit frequency, so fast
    hitters are not over-credited. Without nearby effects, the ally who most
    recently hit that target is credited.

    Losses outside boss encounters are used for learning only (`record=false`).
    Results are always recorded under `SKILL` so that they stay distinguishable
    from exact damage and are never submitted to Fareverly.
**/
class AllyDamage {
    public static inline var SKILL = "Party damage (boss HP estimate)";
    /** Attacker key for players outside the party: their share is dropped. */
    public static inline var OUTSIDER = "~outsider";
    /** Wait this long after an HP loss for the local packet and hit effects. */
    static inline var SETTLE:Float = 0.35;
    /** Own exact damage within this distance of a loss can explain it. */
    static inline var CREDIT_WINDOW:Float = 1.0;
    /** Ally hit effects in [loss - LOOKBACK, loss + LOOKAHEAD] are candidates. */
    static inline var VISUAL_LOOKBACK:Float = 0.4;
    static inline var VISUAL_LOOKAHEAD:Float = 0.2;
    /** Without a nearby effect, credit the last ally seen on the target. */
    static inline var STICKY:Float = 3.0;
    /** Ignore residuals produced by rounding of replicated HP. */
    static inline var MIN_RESIDUAL:Float = 1.0;
    /** Learned hit effects needed before an average is trusted. */
    static inline var MIN_SKILL_HITS:Int = 3;
    static inline var MIN_ALLY_HITS:Int = 5;
    static inline var ALL_SKILLS = "*";

    var own:Map<String, Array<TimedAmount>> = [];
    var visuals:Map<String, Array<AllyVisual>> = [];
    var losses:Array<PendingLoss> = [];
    var learnedDamage:Map<String, Float> = [];
    var learnedHits:Map<String, Int> = [];
    var partyDamage:Float = 0;
    var partyHits:Int = 0;

    public var hpLost(default, null):Float = 0;
    public var ownExplained(default, null):Float = 0;
    public var allyAttributed(default, null):Float = 0;
    public var unattributed(default, null):Float = 0;

    public function new() {}

    /** Drop pending evidence (zone/character change). Learned per-ally averages
        are kept: dungeon trash in one zone teaches the split for its boss. */
    public function clear():Void {
        own.clear(); visuals.clear(); losses.resize(0);
        resetStats();
    }
    public function forgetLearning():Void {
        learnedDamage.clear(); learnedHits.clear(); partyDamage = 0; partyHits = 0;
    }
    public function resetStats():Void {
        hpLost = 0; ownExplained = 0; allyAttributed = 0; unattributed = 0;
    }
    public function pending():Int return losses.length;

    public function ownHit(target:String, amount:Float, now:Float):Void {
        if (!valid(target) || !Math.isFinite(amount) || amount <= 0) return;
        var list = own.get(target);
        if (list == null) { list = []; own.set(target, list); }
        list.push({time: now, amount: amount});
    }

    public function allyHit(target:String, source:String, now:Float, skill:String = ""):Void {
        if (!valid(target) || !valid(source)) return;
        var list = visuals.get(target);
        if (list == null) { list = []; visuals.set(target, list); }
        list.push({time: now, source: source, skill: skill, learned: false});
    }

    public function hpLoss(target:String, amount:Float, now:Float, meta:Dynamic, record:Bool = true):Void {
        if (!valid(target) || !Math.isFinite(amount) || amount <= 0) return;
        losses.push({time: now, target: target, amount: amount, meta: meta, record: record});
    }

    /** Learned average damage per hit effect, per ally (all skills). */
    public function learnedAverages():Map<String, LearnedAverage> {
        var result:Map<String, LearnedAverage> = [];
        for (k => hits in learnedHits) {
            var parts = k.split("\n");
            if (parts.length == 2 && parts[1] == ALL_SKILLS && hits > 0)
                result[parts[0]] = {hits: hits, average: learnedDamage[k] / hits};
        }
        return result;
    }

    /** Settle losses old enough, or all of them when `force` (optionally
        only those of one target, e.g. when it dies). */
    public function flush(now:Float, force:Bool = false, ?onlyTarget:String):Array<AllyDamageResult> {
        var results:Array<AllyDamageResult> = [];
        var kept:Array<PendingLoss> = [];
        for (loss in losses) {
            var forced = force && (onlyTarget == null || loss.target == onlyTarget);
            if (!forced && now - loss.time < SETTLE) { kept.push(loss); continue; }
            settle(loss, results);
        }
        losses = kept;
        prune(now);
        return results;
    }

    function settle(loss:PendingLoss, results:Array<AllyDamageResult>):Void {
        if (loss.record) hpLost += loss.amount;
        var remaining = loss.amount - consumeOwn(loss.target, loss.time, loss.amount);
        if (loss.record) ownExplained += loss.amount - remaining;
        if (remaining < MIN_RESIDUAL) return;
        var window = windowOf(loss.target, loss.time);
        var sources = distinctSources(window);
        if (sources.length == 1 && sources[0] != OUTSIDER) learn(window, remaining);
        if (!loss.record) return;
        var weights:Map<String, Float> = [];
        var total = 0.0;
        for (v in window) {
            var w = visualWeight(v);
            weights[v.source] = (weights.exists(v.source) ? weights[v.source] : 0) + w;
            total += w;
        }
        if (total <= 0) {
            var sticky = lastAlly(loss.target, loss.time);
            if (sticky == null) { unattributed += remaining; return; }
            weights = [sticky => 1.0];
            total = 1.0;
        }
        for (source => weight in weights) {
            var share = remaining * weight / total;
            if (share <= 0) continue;
            if (source == OUTSIDER) { unattributed += share; continue; }
            allyAttributed += share;
            results.push({source: source, target: loss.target, amount: share, time: loss.time, meta: loss.meta});
        }
    }

    /** One ally alone explains this residual. Spread it over that ally's hit
        effects by their current skill estimates; count each effect only once,
        so the averages are damage per hit effect, not per overlapping window. */
    function learn(window:Array<AllyVisual>, residual:Float):Void {
        var total = 0.0;
        for (v in window) total += visualWeight(v);
        if (total <= 0) return;
        var shares = [for (v in window) residual * visualWeight(v) / total];
        for (i in 0...window.length) {
            var v = window[i];
            add(key(v.source, v.skill), shares[i], v.learned ? 0 : 1);
            add(key(v.source, ALL_SKILLS), shares[i], v.learned ? 0 : 1);
            partyDamage += shares[i];
            if (!v.learned) partyHits++;
            v.learned = true;
        }
    }

    function add(k:String, damage:Float, hits:Int):Void {
        learnedDamage[k] = (learnedDamage.exists(k) ? learnedDamage[k] : 0) + damage;
        learnedHits[k] = (learnedHits.exists(k) ? learnedHits[k] : 0) + hits;
    }

    function average(k:String, minimum:Int):Float {
        var hits = learnedHits.exists(k) ? learnedHits[k] : 0;
        return hits >= minimum ? learnedDamage[k] / hits : -1;
    }

    function visualWeight(v:AllyVisual):Float {
        if (v.source != OUTSIDER) {
            var skill = v.skill == "" ? -1 : average(key(v.source, v.skill), MIN_SKILL_HITS);
            if (skill > 0) return skill;
            var ally = average(key(v.source, ALL_SKILLS), MIN_ALLY_HITS);
            if (ally > 0) return ally;
        }
        // Outsiders and unlearned allies count as an average party hit.
        if (partyHits >= MIN_ALLY_HITS && partyDamage > 0) return partyDamage / partyHits;
        return 1;
    }

    static inline function key(source:String, skill:String):String return source + "\n" + skill;

    function windowOf(target:String, time:Float):Array<AllyVisual> {
        var list = visuals.get(target);
        if (list == null) return [];
        return [for (v in list) if (v.time >= time - VISUAL_LOOKBACK && v.time <= time + VISUAL_LOOKAHEAD) v];
    }

    static function distinctSources(window:Array<AllyVisual>):Array<String> {
        var seen:Array<String> = [];
        for (v in window) if (seen.indexOf(v.source) < 0) seen.push(v.source);
        return seen;
    }

    function consumeOwn(target:String, time:Float, amount:Float):Float {
        var list = own.get(target);
        if (list == null) return 0;
        var used = 0.0;
        for (credit in list) {
            if (used >= amount) break;
            if (credit.amount <= 0 || Math.abs(credit.time - time) > CREDIT_WINDOW) continue;
            var take = Math.min(credit.amount, amount - used);
            credit.amount -= take;
            used += take;
        }
        return used;
    }

    function lastAlly(target:String, time:Float):Null<String> {
        var list = visuals.get(target);
        if (list == null) return null;
        var best:Null<AllyVisual> = null;
        for (v in list) if (v.time <= time + VISUAL_LOOKAHEAD && time - v.time <= STICKY && (best == null || v.time > best.time)) best = v;
        return best == null ? null : best.source;
    }

    function prune(now:Float):Void {
        // Keep evidence that an unsettled loss may still need.
        var horizon = now - Math.max(STICKY, CREDIT_WINDOW) - SETTLE;
        for (loss in losses) horizon = Math.min(horizon, loss.time - STICKY);
        // Collect keys first: a map must not change while it is iterated.
        for (target in [for (k in own.keys()) k]) {
            var next = [for (c in own.get(target)) if (c.amount > 0 && c.time >= horizon) c];
            if (next.length == 0) own.remove(target) else own.set(target, next);
        }
        for (target in [for (k in visuals.keys()) k]) {
            var next = [for (v in visuals.get(target)) if (v.time >= horizon) v];
            if (next.length == 0) visuals.remove(target) else visuals.set(target, next);
        }
    }

    static inline function valid(id:String):Bool return id != null && id != "" && id != "0";
}
