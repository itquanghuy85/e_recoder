package com.huluca.escreenrecorder

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.StatFs
import com.huluca.escreenrecorder.capture.RecordingSession
import com.huluca.escreenrecorder.marker.MarkerLayer
import com.huluca.escreenrecorder.marker.MarkerRenderer
import com.huluca.escreenrecorder.overlay.ControlBar
import com.huluca.escreenrecorder.marker.MarkerSpec
import com.huluca.escreenrecorder.overlay.CountdownOverlay
import com.huluca.escreenrecorder.overlay.Haptics
import com.huluca.escreenrecorder.overlay.HotCorner
import com.huluca.escreenrecorder.overlay.TouchWatcher
import com.huluca.escreenrecorder.overlay.MarkDot
import com.huluca.escreenrecorder.overlay.ShakeDetector
import com.huluca.escreenrecorder.overlay.formatClock
import com.huluca.escreenrecorder.overlay.timecodeTypeface
import java.io.File

/** Foreground service that owns the MediaProjection and the active [RecordingSession]. */
class RecorderService : Service(), ControlBar.Listener {
    private val main = Handler(Looper.getMainLooper())
    private var projection: MediaProjection? = null
    private var session: RecordingSession? = null
    private var bar: ControlBar? = null
    private var layer: MarkerLayer? = null
    private var dot: MarkDot? = null
    private var corner: HotCorner? = null
    private var watcher: TouchWatcher? = null
    private var shake: ShakeDetector? = null
    private var countdown: CountdownOverlay? = null
    private var config: RecConfig? = null
    private var pausedByPicker = false
    /** Clean mode: markers placed during the recording, saved next to the video for the editor. */
    private val marks = ArrayList<Map<String, Any?>>()

    /** Touches heard while recording clean ({tMs, x, y} like a scan result; x/y -1 = place unknown). */
    private val touches = ArrayList<Map<String, Any?>>()
    private var tempFile: File? = null
    private var startedAtMs = 0L
    private var pausedAtMs = 0L
    private var pausedTotalMs = 0L
    private var paused = false
    private var ticking = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> handleStart(intent)
            ACTION_PAUSE -> onPause()
            ACTION_RESUME -> onResume()
            ACTION_STOP -> {
                stopFromNotification = intent.getBooleanExtra(EXTRA_FROM_NOTIFICATION, false)
                onStop()
            }
            ACTION_MARK -> arm()
        }
        return START_NOT_STICKY
    }

    private fun handleStart(intent: Intent) {
        val config = RecorderBus.pendingConfig
        // Busy (recording, counting down or saving): this service is already in the foreground; a stray
        // start must not stop it.
        if (session != null || RecorderBus.phase != RecorderBus.IDLE) return
        if (config == null) {
            // The app was killed while the consent dialog was up, so the settings are gone. A service started
            // with startForegroundService must still go foreground before it stops, or Android kills the app.
            try {
                ensureChannel()
                startForeground(
                    NOTIF_ID,
                    Notification.Builder(this, CHANNEL).setSmallIcon(R.drawable.ic_stat_rec)
                        .setContentTitle(getString(R.string.notif_title_countdown)).build(),
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION,
                )
            } catch (e: Exception) {
                DiagLog.log("svc", "start without config: ${e.javaClass.simpleName}")
            }
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return
        }
        goForeground(config, getString(R.string.notif_title_countdown), 0)
        val code = intent.getIntExtra(EXTRA_CODE, 0)
        @Suppress("DEPRECATION")
        val data = if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(EXTRA_DATA, Intent::class.java)
        else intent.getParcelableExtra(EXTRA_DATA)
        if (data == null) { fail("no_consent", "Missing projection consent"); return }
        val mpm = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        projection = mpm.getMediaProjection(code, data)
        if (projection == null) { fail("no_projection", "MediaProjection unavailable"); return }

        cleanTempFiles()
        RecorderBus.changePhase(if (config.countdownSec > 0) RecorderBus.COUNTDOWN else RecorderBus.RECORDING)
        if (config.countdownSec > 0) {
            countdown = CountdownOverlay(this).also { c -> c.run(config.countdownSec) { beginRecording(config) } }
        } else {
            beginRecording(config)
        }
    }

    private fun beginRecording(config: RecConfig) {
        val proj = projection ?: return
        countdown = null
        val dir = File(cacheDir, "rec").also { it.mkdirs() }
        // A recording cut off by the app being killed never gets its index written: the file left here cannot
        // be played or saved. Nothing else records now, so clear such leftovers before starting.
        dir.listFiles()?.forEach { it.delete() }
        val file = File(dir, "rec_${System.currentTimeMillis()}.mp4")
        tempFile = file
        try {
            val s = RecordingSession(proj, config, file) { reason -> main.post { onFatal(reason) } }
            s.start()
            session = s
        } catch (e: Exception) {
            fail("start_failed", e.javaClass.simpleName + ": " + e.message); return
        }
        startedAtMs = System.currentTimeMillis()
        pausedTotalMs = 0
        paused = false
        this.config = config
        marks.clear()
        touches.clear()
        running = this
        pausedByPicker = false
        if (config.floatingBar) {
            if (config.clean) startClean(config) else startDot(config)
        }
        RecorderBus.changePhase(RecorderBus.RECORDING)
        ticking = true
        main.post(tick)
    }

    /** Dot mode: a small corner dot; a tap starts point mode with the tool chosen beforehand. */
    private fun startDot(config: RecConfig) {
        // Layer first so the dot and the pill (added later) stay above it and keep receiving touches.
        val l = MarkerLayer(this, config, object : MarkerLayer.Listener {
            override fun onAnnotateChanged(on: Boolean) { dot?.active = on }
            override fun onCountChanged(count: Int) {}
            override fun onToolChanged() {
                layer?.let { dot?.tool = it.tool; dot?.tint = it.color }
                bar?.refreshTool()
            }
        })
        l.show()
        layer = l
        dot = MarkDot(this, config.markCorner, object : MarkDot.Listener {
            override fun onDotTap() {
                val lay = layer ?: return
                if (bar?.pickerOpen == true || paused) return
                lay.setAnnotating(!lay.annotating)
            }

            override fun onDotLongPress() {
                layer?.setAnnotating(false)
                bar?.let { if (!it.isShown) { it.show(); it.update(elapsedMs(), paused) } }
            }
        }).also { it.tool = l.tool; it.tint = l.color; it.show() }
        bar = ControlBar(this, this, l)
    }

    /**
     * Clean mode: nothing is drawn. An invisible corner (or a shake, or the notification action)
     * arms the layer; the next touch is recorded as a marker with its video time and the editor
     * draws it afterwards.
     */
    private fun startClean(config: RecConfig) {
        corner = HotCorner(this, config.markCorner) { arm() }.also { it.show() } // below the layer
        val l = MarkerLayer(
            this, config,
            object : MarkerLayer.Listener {
                override fun onAnnotateChanged(on: Boolean) {}
                override fun onCountChanged(count: Int) {}
            },
            drawLive = false,
            clock = { elapsedMs() },
            onPlaced = { spec, tMs -> addMark(spec, tMs) },
        )
        l.show()
        layer = l
        if (config.armShake) shake = ShakeDetector(this) { arm() }.also { it.start() }
        if (config.watchTouches) {
            watcher = TouchWatcher(this) { eventUptimeMs -> addTouch(eventUptimeMs) }.also { it.show() }
        }
        updateNotification(0)
    }

    private fun arm() {
        val lay = layer ?: return
        if (paused || config?.clean != true || lay.annotating) return
        Haptics.tick(this, 25)
        lay.arm(ARM_TIMEOUT_MS)
    }

    /** A touch somewhere on screen: its video time is "now" minus how long ago the event happened. */
    private fun addTouch(eventUptimeMs: Long) {
        // A touch while our own app is in front is Pause / Stop on its live view, not part of what is shown.
        val ago = (android.os.SystemClock.uptimeMillis() - eventUptimeMs).coerceIn(0L, 1000L)
        val t = (elapsedMs() - ago).coerceAtLeast(0L)
        // On the lock screen the touches are a PIN or pattern being entered: never keep when they happened.
        val locked = try {
            (getSystemService(Context.KEYGUARD_SERVICE) as android.app.KeyguardManager).isKeyguardLocked
        } catch (_: Exception) {
            false
        }
        if (paused || appInFront || locked) {
            DiagLog.log("touch", "t=$t dropped paused=$paused appInFront=$appInFront locked=$locked")
            return
        }
        touches.add(mapOf("tMs" to t, "x" to -1.0, "y" to -1.0, "durMs" to 0L, "dist" to 0.0))
        DiagLog.log("touch", "t=$t n=${touches.size}")
    }

    private fun lastTouchMs(): Long = touches.maxOfOrNull { (it["tMs"] as? Long) ?: -1L } ?: -1L

    /** The Stop came from the notification (the shade was pulled down over what is recorded). */
    private var stopFromNotification = false

    /**
     * Our app came back to the front while recording (to press Stop): the touches of the last moments
     * were the way back (the notification, the app switcher), not part of what is shown. Back through
     * the notification ([fromShade]): the shade pull before it is cut too (audit experience #4).
     */
    private fun dropTrailingTouches(fromShade: Boolean) {
        val from = backInAppTailMs(elapsedMs(), lastTouchMs(), fromShade)
        touches.removeAll { ((it["tMs"] as? Long) ?: 0L) > from }
        backInAppAtMs = from
    }

    /**
     * Video time our app came back to the front (minus the way back), while it is still in front; -1 when
     * it is not. A Stop pressed in the app ends every video on the app's own "Recording 00:16" screen:
     * the automatic edit cuts the video there (see "tailMs" in the saved event).
     */
    @Volatile private var backInAppAtMs = -1L

    private fun addMark(spec: MarkerSpec, tMs: Long) {
        Haptics.tick(this, 40)
        // kind/group/sensitive/app/pauseMs/zoom are optional in the editor (null = follow its settings); a mark
        // placed by hand is a plain tap.
        marks.add(
            mapOf(
                "tMs" to tMs, "holdMs" to (config?.markerHoldMs ?: 2500L), "spec" to spec.toMap(),
                "kind" to "tap", "group" to 0, "sensitive" to false,
            ),
        )
    }

    private val tick = object : Runnable {
        override fun run() {
            if (!ticking) return
            val elapsed = elapsedMs()
            RecorderBus.elapsedMs = elapsed
            bar?.update(elapsed, paused)
            updateNotification(elapsed)
            RecorderBus.emit(RecorderBus.snapshot())
            if (freeBytes() < LOW_STORAGE_BYTES) {
                RecorderBus.error("low_storage", "Storage almost full, recording stopped")
                onStop()
                return
            }
            main.postDelayed(this, 1000)
        }
    }

    private fun elapsedMs(): Long {
        val now = if (paused) pausedAtMs else System.currentTimeMillis()
        return (now - startedAtMs - pausedTotalMs).coerceAtLeast(0)
    }

    override fun onPause() {
        val s = session ?: return
        if (paused) return
        s.pause()
        paused = true
        pausedAtMs = System.currentTimeMillis()
        RecorderBus.changePhase(RecorderBus.PAUSED)
        bar?.update(elapsedMs(), true)
        updateNotification(elapsedMs())
    }

    override fun onResume() {
        val s = session ?: return
        if (!paused) return
        s.resume()
        pausedTotalMs += System.currentTimeMillis() - pausedAtMs
        paused = false
        RecorderBus.changePhase(RecorderBus.RECORDING)
        bar?.update(elapsedMs(), false)
        updateNotification(elapsedMs())
    }

    override fun onPickerChanged(open: Boolean) {
        if (open) {
            layer?.setAnnotating(false)
            // The tray must never end up in the video: pause while it is open.
            if (!paused) { pausedByPicker = true; onPause() }
        } else if (pausedByPicker) {
            pausedByPicker = false
            onResume()
        }
    }

    override fun onBarDismissed() {
        bar?.setPicker(false)
        bar?.hide()
    }

    override fun onStop() {
        val s = session
        // A second Stop while the recording is being saved (the notification still shows the button) must not
        // tear the service down under the save: that would let a new recording delete the file being saved.
        if (s == null && RecorderBus.phase == RecorderBus.SAVING) return
        if (s == null) { // cancelled while counting down, or nothing running
            finishAndClose(); return
        }
        ticking = false
        running = null
        hideOverlays()
        RecorderBus.changePhase(RecorderBus.SAVING)
        session = null
        val cfg = config
        val savedMarks = ArrayList(marks)
        val savedTouches = ArrayList(touches)
        val backInApp = if (appInFront) backInAppAtMs else -1L
        val fromNotification = stopFromNotification
        stopFromNotification = false
        val stopAtMs = elapsedMs()
        val lastTouch = lastTouchMs()
        Thread({
            val ok = try { s.stop() } catch (_: Exception) { false }
            val file = tempFile
            val durationMs = s.durationUs / 1000
            // The video can end up to a second before the clock says (measured on an Oppo A55): cut from
            // whichever end comes first, or the start of the shade pull stays in.
            val tailMs = if (fromNotification) {
                notificationStopTailMs(minOf(stopAtMs, durationMs), lastTouch, backInApp)
            } else {
                backInApp
            }
            var saved: Map<String, Any?>? = null
            var errorCode: String? = null
            if (ok && file != null && file.length() > 0) {
                saved = MediaRepo.save(this, file, durationMs)
                if (saved == null) {
                    errorCode = "save_failed"
                    // Never throw a good recording away: the copy into Movies failed (often for lack of room
                    // for a second copy). Keep it (a rename, no extra space) and save it again later.
                    MediaRepo.keepUnsaved(this, file, durationMs)
                } else if (cfg != null) {
                    saved = saved + mapOf("width" to cfg.width, "height" to cfg.height, "marks" to savedMarks, "touches" to savedTouches, "tailMs" to tailMs)
                }
            } else {
                errorCode = "empty_recording"
            }
            if (file?.exists() == true) file.delete()
            DiagLog.log("svc", "stop ok=$ok saved=${saved?.get("uri")} error=$errorCode touches=${savedTouches.size} marks=${savedMarks.size}")
            main.post {
                // Go idle first, then announce the result: a new recording started right after
                // the notice must not be refused as "busy".
                finishAndClose()
                if (saved != null) RecorderBus.emit(saved)
                if (errorCode != null) RecorderBus.error(errorCode, "")
            }
        }, "esr-finish").start()
    }

    private fun onFatal(reason: String) {
        RecorderBus.error("capture_failed", reason)
        // The system ended the capture (or an encoder died); keep whatever was recorded.
        onStop()
    }

    private fun fail(code: String, message: String) {
        RecorderBus.error(code, message)
        finishAndClose()
    }

    private fun hideOverlays() {
        shake?.stop(); shake = null
        bar?.hide(); bar = null
        dot?.hide(); dot = null
        layer?.hide(); layer = null
        corner?.hide(); corner = null
        watcher?.hide(); watcher = null
    }

    private fun finishAndClose() {
        ticking = false
        hideOverlays()
        countdown?.cancel(); countdown = null
        try { projection?.stop() } catch (_: Exception) {}
        projection = null
        session = null
        RecorderBus.elapsedMs = 0
        RecorderBus.pendingConfig = null
        config = null
        RecorderBus.changePhase(RecorderBus.IDLE)
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    // ---- notification ---------------------------------------------------------------------

    private fun goForeground(config: RecConfig, title: String, elapsed: Long) {
        ensureChannel()
        var type = ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
        if (config.wantsAudio && Build.VERSION.SDK_INT >= 30) type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
        startForeground(NOTIF_ID, buildNotification(title, elapsed), type)
    }

    /**
     * The recording channel. A clean recording has nothing on screen, so this notification is the only
     * Stop button: at IMPORTANCE_LOW ColorOS / One UI file it under "silent notifications", collapsed,
     * and testers could not find Stop. DEFAULT keeps it in the normal list; no sound or buzz. A channel's
     * importance cannot change once created, hence the new id; the old channel is removed.
     */
    private fun ensureChannel() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.deleteNotificationChannel(OLD_CHANNEL)
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL, getString(R.string.channel_recording), NotificationManager.IMPORTANCE_DEFAULT).apply {
                setSound(null, null)
                enableVibration(false)
                setShowBadge(false)
            },
        )
    }

    private fun updateNotification(elapsed: Long) {
        val title = getString(if (paused) R.string.notif_title_paused else R.string.notif_title_recording)
        (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
            .notify(NOTIF_ID, buildNotification(title, elapsed))
    }

    private fun buildNotification(title: String, elapsed: Long): Notification {
        fun action(act: String, label: Int, req: Int): Notification.Action {
            val pi = PendingIntent.getService(
                this, req, Intent(this, RecorderService::class.java).setAction(act),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            return Notification.Action.Builder(null, getString(label), pi).build()
        }
        val open = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java)
                .setAction(ACTION_OPEN_FROM_NOTIFICATION)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val b = Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_rec)
            .setContentTitle(title)
            .setContentText(formatClock(elapsed))
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setColor(0xFFFF5A52.toInt())
        if (session != null) {
            b.addAction(if (paused) action(ACTION_RESUME, R.string.notif_action_resume, 1) else action(ACTION_PAUSE, R.string.notif_action_pause, 2))
        }
        if (session != null && config?.clean == true && config?.floatingBar == true && !paused) {
            b.addAction(action(ACTION_MARK, R.string.notif_action_mark, 4))
        }
        // Stop opens the app (see MainActivity.stopIfAsked): that closes the shade and shows the result.
        val stop = PendingIntent.getActivity(
            this, 3,
            Intent(this, MainActivity::class.java)
                .setAction(ACTION_STOP_FROM_NOTIFICATION)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        b.addAction(Notification.Action.Builder(null, getString(R.string.notif_action_stop), stop).build())
        return b.build()
    }

    private fun freeBytes(): Long = try {
        StatFs(Environment.getExternalStorageDirectory().path).availableBytes
    } catch (_: Exception) {
        Long.MAX_VALUE
    }

    private fun cleanTempFiles() {
        File(cacheDir, "rec").listFiles()?.forEach {
            if (System.currentTimeMillis() - it.lastModified() > 3600_000) it.delete()
        }
    }

    override fun onCreate() {
        super.onCreate()
        DiagLog.init(this)
        MarkerRenderer.typeface = timecodeTypeface()
    }

    override fun onDestroy() {
        ticking = false
        hideOverlays()
        countdown?.cancel()
        super.onDestroy()
    }

    companion object {
        const val ACTION_START = "esr.start"
        const val ACTION_PAUSE = "esr.pause"
        const val ACTION_RESUME = "esr.resume"
        const val ACTION_STOP = "esr.stop"
        const val ACTION_STOP_FROM_NOTIFICATION = "esr.stop_from_notification"
        const val EXTRA_FROM_NOTIFICATION = "esr.from_notification"
        const val ACTION_OPEN_FROM_NOTIFICATION = "esr.open_from_notification"
        const val ACTION_MARK = "esr.mark"
        private const val ARM_TIMEOUT_MS = 8000L
        const val EXTRA_CODE = "code"
        const val EXTRA_DATA = "data"
        private const val CHANNEL = "esr_recording_v2"
        private const val OLD_CHANNEL = "esr_recording"
        private const val NOTIF_ID = 4201
        private const val LOW_STORAGE_BYTES = 60L * 1024 * 1024

        /** Is our own app in front of the screen (set from MainActivity). */
        @Volatile var appInFront = false
            private set
        @Volatile private var running: RecorderService? = null

        fun appFront(front: Boolean) {
            if (front != appInFront) DiagLog.log("touch", "appInFront=$front running=${running != null}")
            appInFront = front
            val shade = openedFromNotification
            openedFromNotification = false
            if (front) running?.dropTrailingTouches(shade) else running?.backInAppAtMs = -1L
        }

        /** The person tapped the recording notification to come back (set before [appFront]). */
        @Volatile var openedFromNotification = false
    }
}

/** How long pulling the notification shade down and finding Stop in it takes, before the stop arrives. */
internal const val SHADE_PULL_MS = 4000L

/** The answer to the last touch heard is kept this long, even when that eats into [SHADE_PULL_MS]. */
internal const val KEEP_AFTER_TOUCH_MS = 1000L

/** The way back into our app (the app switcher, a last swipe) before it is in front. */
internal const val BACK_TO_APP_MS = 1500L

/**
 * Where the automatic edit ends a recording stopped from the notification (audit experience #4): the shade
 * lies above the touch watcher, so its pull is never heard; the last [SHADE_PULL_MS] before the stop are
 * cut instead, but not the second after the last touch heard, and never later than the way back into
 * the app ([backInAppMs], -1 when unknown).
 */
internal fun notificationStopTailMs(stopMs: Long, lastTouchMs: Long, backInAppMs: Long): Long {
    var cut = stopMs - SHADE_PULL_MS
    if (lastTouchMs >= 0) cut = maxOf(cut, lastTouchMs + KEEP_AFTER_TOUCH_MS)
    cut = cut.coerceIn(0L, stopMs)
    return if (backInAppMs >= 0) minOf(cut, backInAppMs) else cut
}

/**
 * Video time where a recording that our app came back over ends, if Stop is then pressed in the app: the
 * way back (the app switcher, a last swipe) is [BACK_TO_APP_MS]; back through the notification the shade
 * was pulled down before that, so it is cut like a Stop in the notification ([notificationStopTailMs]).
 */
internal fun backInAppTailMs(nowMs: Long, lastTouchMs: Long, fromShade: Boolean): Long =
    if (fromShade) notificationStopTailMs(nowMs, lastTouchMs, -1L) else (nowMs - BACK_TO_APP_MS).coerceAtLeast(0L)
