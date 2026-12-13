package dpsmeter;

typedef AllyDamageResult = {source:String, target:String, amount:Float, time:Float, meta:Dynamic};

private typedef TimedAmount = {time:Float, amount:Float};
private typedef AllyVisual = {time:Float, source:String};
private typedef PendingLoss = {time:Float, target:String, amount:Float, meta:Dynamic};

/**
    Estimates party members' damage during boss encounters.

    Since the December client, exact damage results reach the client only for
    the local hero. Two authoritative signals still exist for everyone:
    replicated enemy HP (`UnitAttributes.set_health`) and per-attacker hit
    effects (`Unit.playHitDamage`). For each enemy HP loss:

      residual = HP lost - local exact damage on that target nearby in time

    The residual belongs to other attackers. It is split between allies by
    the number of hit effects they produced on that target around the loss,
    falling back to the ally who most recently hit that target. In a duo this
    is effectively exact; with more allies the per-ally split is an estimate.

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
    /** Ally hit effects this long before a loss are candidates for it. */
    static inline var VISUAL_LOOKBACK:Float = 0.6;
    /** Without a nearby effect, credit the last ally seen on the target. */
    static inline var STICKY:Float = 3.0;
    /** Ignore residuals produced by rounding of replicated HP. */
    static inline var MIN_RESIDUAL:Float = 1.0;

    var own:Map<String, Array<TimedAmount>> = [];
    var visuals:Map<String, Array<AllyVisual>> = [];
    var losses:Array<PendingLoss> = [];

    public var hpLost(default, null):Float = 0;
    public var ownExplained(default, null):Float = 0;
    public var allyAttributed(default, null):Float = 0;
    public var unattributed(default, null):Float = 0;

    public function new() {}

    public function clear():Void {
        own.clear(); visuals.clear(); losses.resize(0);
        resetStats();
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

    public function allyHit(target:String, source:String, now:Float):Void {
        if (!valid(target) || !valid(source)) return;
        var list = visuals.get(target);
        if (list == null) { list = []; visuals.set(target, list); }
        list.push({time: now, source: source});
    }

    public function hpLoss(target:String, amount:Float, now:Float, meta:Dynamic):Void {
        if (!valid(target) || !Math.isFinite(amount) || amount <= 0) return;
        losses.push({time: now, target: target, amount: amount, meta: meta});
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
        hpLost += loss.amount;
        var remaining = loss.amount - consumeOwn(loss.target, loss.time, loss.amount);
        ownExplained += loss.amount - remaining;
        if (remaining < MIN_RESIDUAL) return;
        var weights = allyWeights(loss.target, loss.time);
        var total = 0.0;
        for (w in weights) total += w;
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

    function allyWeights(target:String, time:Float):Map<String, Float> {
        var weights:Map<String, Float> = [];
        var list = visuals.get(target);
        if (list == null) return weights;
        for (v in list) if (v.time >= time - VISUAL_LOOKBACK && v.time <= time + SETTLE)
            weights[v.source] = (weights.exists(v.source) ? weights[v.source] : 0) + 1;
        return weights;
    }

    function lastAlly(target:String, time:Float):Null<String> {
        var list = visuals.get(target);
        if (list == null) return null;
        var best:Null<AllyVisual> = null;
        for (v in list) if (v.time <= time + SETTLE && time - v.time <= STICKY && (best == null || v.time > best.time)) best = v;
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
