package app.lyricwall

enum class Tier { SMOOTH, BALANCED, LIGHT }

class Pace(start: Tier) {
    private var best = start
    var tier = start
        private set
    var period = 1_000_000_000L / 60
        set(value) {
            field = value.coerceIn(1_000_000_000L / 240, 1_000_000_000L / 24)
        }

    private var last = 0L
    private var drawn = 0L
    private var frames = 0
    private var late = 0
    private var warm = false
    private var calm = 0
    private var raised = false
    private var patience = 20

    fun use(value: Tier) {
        best = value
        if (value == tier) return
        tier = value
        calm = 0
        rest()
    }

    fun rest() {
        last = 0
        frames = 0
        late = 0
        warm = false
    }

    fun due(nanos: Long): Boolean {
        val target = if (tier == Tier.LIGHT) maxOf(period, SLOW) else period
        return nanos - drawn >= target - period / 2 || nanos < drawn
    }

    fun frame(nanos: Long, adapt: Boolean): Boolean {
        drawn = nanos
        val gap = nanos - last
        val first = last == 0L
        last = nanos
        if (first || !adapt || gap > 400_000_000L || gap <= 0) return false
        frames++
        val target = if (tier == Tier.LIGHT) maxOf(period, SLOW) else maxOf(period, FAST)
        if (gap > target * 17 / 10) late++
        if (frames < WINDOW) return false
        val heavy = late * 8 > frames
        frames = 0
        late = 0
        if (!warm) {
            warm = true
            return false
        }
        if (heavy) {
            if (raised) patience = minOf(patience * 2, 640)
            raised = false
            calm = 0
            if (tier == Tier.LIGHT) return false
            tier = Tier.entries[tier.ordinal + 1]
        } else {
            if (++calm < patience) return false
            calm = 0
            raised = false
            if (tier == best) return false
            raised = true
            tier = Tier.entries[tier.ordinal - 1]
        }
        warm = false
        return true
    }

    companion object {
        private const val FAST = 1_000_000_000L / 60
        private const val SLOW = 1_000_000_000L / 30
        private const val WINDOW = 90
    }
}
