package ai.biopulse.sf8x_recharge

import android.app.NotificationManager
import android.content.Context
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Handler
import android.os.Looper
import android.os.SystemClock

/** Short, quiet stage cues. Called only on the Android main thread. */
internal class FeedbackPlayer(context: Context) {
    private data class Cue(
        val name: String,
        val tone: Int,
        val durationMs: Int,
        val priority: Int,
    )

    private val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val notifications =
        context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    private val handler = Handler(Looper.getMainLooper())
    private var generator: ToneGenerator? = null
    private var enabled = true
    private var foreground = false
    private var pending: Cue? = null
    private var lastCue: Cue? = null
    private var lastPlayedAt = 0L

    private val playPending = Runnable {
        val cue = pending
        pending = null
        if (cue != null) playNow(cue)
    }

    fun setEnabled(value: Boolean) {
        enabled = value
        if (!value) stop()
    }

    fun setForeground(value: Boolean) {
        foreground = value
        if (!value) stop()
    }

    fun play(name: String) {
        val cue = when (name) {
            "read" -> Cue(name, ToneGenerator.TONE_PROP_BEEP, 55, 1)
            "server" -> Cue(name, ToneGenerator.TONE_PROP_ACK, 80, 1)
            "write" -> Cue(name, ToneGenerator.TONE_PROP_ACK, 160, 2)
            "noChange" -> Cue(name, ToneGenerator.TONE_PROP_BEEP, 90, 2)
            "error" -> Cue(name, ToneGenerator.TONE_PROP_NACK, 110, 3)
            else -> return
        }
        if (!canPlay()) return
        val elapsed = SystemClock.elapsedRealtime() - lastPlayedAt
        // Repeated errors/tag discoveries must not become an alarm loop.
        if (lastCue?.name == cue.name && elapsed < 1000L) return
        if ((pending?.priority ?: 0) > cue.priority) return
        if (elapsed < 300L && (lastCue?.priority ?: 0) > cue.priority) return

        handler.removeCallbacks(playPending)
        if (elapsed >= 300L || lastCue == null) {
            pending = null
            playNow(cue)
        } else {
            // A fast read/server/finish sequence yields read + finish rather
            // than a burst of beeps. Errors take precedence over success cues.
            pending = cue
            handler.postDelayed(playPending, 300L - elapsed)
        }
    }

    private fun canPlay(): Boolean {
        if (!enabled || !foreground) return false
        return try {
            if (audio.ringerMode != AudioManager.RINGER_MODE_NORMAL) return false
            if (audio.getStreamVolume(AudioManager.STREAM_NOTIFICATION) == 0) return false
            val filter = notifications.currentInterruptionFilter
            filter == NotificationManager.INTERRUPTION_FILTER_ALL ||
                filter == NotificationManager.INTERRUPTION_FILTER_UNKNOWN
        } catch (_: RuntimeException) {
            false
        }
    }

    private fun playNow(cue: Cue) {
        if (!canPlay()) return
        try {
            val player = generator ?: ToneGenerator(AudioManager.STREAM_NOTIFICATION, 25)
                .also { generator = it }
            if (player.startTone(cue.tone, cue.durationMs)) {
                lastCue = cue
                lastPlayedAt = SystemClock.elapsedRealtime()
            }
        } catch (_: RuntimeException) {
            // Audio is optional; never propagate a playback error into NFC IO.
            releaseGenerator()
        }
    }

    fun stop() {
        handler.removeCallbacks(playPending)
        pending = null
        try { generator?.stopTone() } catch (_: RuntimeException) {}
    }

    fun release() {
        foreground = false
        stop()
        releaseGenerator()
    }

    private fun releaseGenerator() {
        try { generator?.release() } catch (_: RuntimeException) {}
        generator = null
    }
}
